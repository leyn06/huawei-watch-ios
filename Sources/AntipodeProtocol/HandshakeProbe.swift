// Antipode — an independent iOS client for Huawei wearables
//
// The first exchanges with a watch that has never talked to this code,
// automated: try `LinkParams` on each write characteristic, without and then
// with tag 0x06, and once one of them is answered, ask for the device status
// on the same channel. It stops there. Nothing here starts a pairing or
// changes anything on the watch.
//
// Transport independent: the caller writes the frames of each `Request`,
// passes every reassembled packet to `receive`, and calls `timeOut` when no
// answer came in time.
//
// Original work for this project; the two requests themselves are the ports
// in PairingPackets.swift. Licensed under the GNU Affero General Public
// License v3.0 or later. See /LICENSE.

public struct HandshakeProbe {
    public struct Request: Equatable {
        public enum Kind: Equatable {
            case linkParams
            case deviceStatus
        }

        public let kind: Kind
        /// Identifier of the characteristic to write to, e.g. "FE01".
        public let characteristic: String
        public let tagSix: Bool

        public var commandId: UInt8 {
            switch kind {
            case .linkParams: return DeviceConfigCommand.linkParams.rawValue
            case .deviceStatus: return DeviceConfigCommand.deviceStatus.rawValue
            }
        }

        public var frames: [[UInt8]] {
            let tlv: HuaweiTLV
            switch kind {
            case .linkParams:
                tlv = LinkParamsRequest(deviceType: tagSix ? .aw : .br).buildRequestTLV()
            case .deviceStatus:
                tlv = DeviceStatusRequest(askStatus: true).buildRequestTLV()
            }
            return HuaweiPacketSerializer.serialize(
                serviceId: HandshakeProbe.serviceId,
                commandId: commandId,
                payload: tlv.serialize()
            )
        }
    }

    public enum Step: Equatable {
        /// Write this request, then start a timer.
        case send(Request)
        /// The packet was not the awaited answer: leave the timer running.
        case keepWaiting
        case finished
    }

    static let serviceId: UInt8 = 0x01

    private var queue: [Request]
    private var current: Request?

    public private(set) var linkParamsAttempts = 0
    /// Answers to our commands that could not be parsed.
    public private(set) var unrecognizedAnswers = 0
    /// The `LinkParams` request that got a usable answer, and the
    /// characteristic the answer arrived on.
    public private(set) var answeredRequest: Request?
    public private(set) var answerCharacteristic: String?
    public private(set) var linkParams: LinkParamsResponse?
    public private(set) var deviceStatus: DeviceStatusResponse?

    public init(writeCharacteristics: [String]) {
        let characteristics = writeCharacteristics.sorted()
        queue = [false, true].flatMap { tagSix in
            characteristics.map { Request(kind: .linkParams, characteristic: $0, tagSix: tagSix) }
        }
    }

    public mutating func start() -> Step { advance() }

    public mutating func receive(_ packet: ReassembledHuaweiPacket, from characteristic: String) -> Step {
        guard let request = current,
              packet.serviceId == HandshakeProbe.serviceId,
              packet.commandId == request.commandId else { return .keepWaiting }
        let tlv = try? HuaweiTLV().parse(packet.payload)

        switch request.kind {
        case .linkParams:
            guard let tlv, let answer = try? LinkParamsResponse(tlv: tlv) else {
                unrecognizedAnswers += 1
                return advance()
            }
            linkParams = answer
            answeredRequest = request
            answerCharacteristic = characteristic
            queue = [Request(kind: .deviceStatus, characteristic: request.characteristic, tagSix: request.tagSix)]
        case .deviceStatus:
            if let tlv, let answer = try? DeviceStatusResponse(tlv: tlv) {
                deviceStatus = answer
            } else {
                unrecognizedAnswers += 1
            }
        }
        return advance()
    }

    public mutating func timeOut() -> Step { advance() }

    private mutating func advance() -> Step {
        guard !queue.isEmpty else {
            current = nil
            return .finished
        }
        let next = queue.removeFirst()
        current = next
        if next.kind == .linkParams { linkParamsAttempts += 1 }
        return .send(next)
    }
}
