// Antipode — an independent iOS client for Huawei wearables
//
// Runs a whole pairing: it turns the pure pieces (PairingPackets,
// HiChainPackets, HiChainSequence, Crypto) into one state machine that says
// what to write next and what to make of each answer. Transport independent:
// the caller writes the frames of each `send`, passes every reassembled
// packet to `receive` and calls `timeOut` when the answer did not come.
//
// It stops at `.needsConfirmation` before the first message that pairs.
// Nothing before that point is meant to change anything on the watch; what
// comes after may replace the watch's existing pairing, so the caller has to
// ask its user first.
//
// The order and the parameters follow Gadgetbridge
// (service/devices/huawei/HuaweiSupportProvider.java, `initializeDevice*`,
// and requests/Get{LinkParams,SecurityNegotiation,Pincode,Auth,BondParams,
// Bond,HiChain}Request.java). Upstream branches on the device type, and
// declares the Watch Fit 4 a Bluetooth Classic (`br`) one, so that is the
// default here; which branch the watch expects over BLE is not known.
// It has no tests of its own yet, and has never been run against a real
// watch: CI only shows that it compiles.
//
// Copyright (C) 2024 Damien Gaignon, Martin.JM and other contributors
// https://codeberg.org/Freeyourgadget/Gadgetbridge
// Licensed, like the original, under the GNU Affero General Public License
// v3.0 or later. See /LICENSE.

import Foundation

/// What this phone calls itself. Keep it for the lifetime of a pairing.
public struct PairingIdentity: Equatable {
    /// Upstream's stand-in for the Android ID: 32 hexadecimal characters.
    public var authId: String
    /// Upstream's random address, "FF:FF:FF:xx:xx:xx" in upper case.
    public var address: String

    public init(authId: String, address: String) {
        self.authId = authId
        self.address = address
    }

    public static func random() -> PairingIdentity {
        let tail = HuaweiCrypto.generateNonce().prefix(3).map { String(format: "%02X", $0) }
        return PairingIdentity(
            authId: HuaweiCrypto.hexdump(HuaweiCrypto.generateNonce()),
            address: "FF:FF:FF:" + tail.joined(separator: ":"))
    }

    /// Upstream `getSerial()`: the address without colons, characters 6..<12.
    var serial: [UInt8] {
        Array(Array(address.replacingOccurrences(of: ":", with: "").utf8).dropFirst(6).prefix(6))
    }
}

public struct PairingSuccess: Equatable {
    public enum Mode: Equatable {
        case normal
        case hiChainLite
        case hiChain
    }

    public var mode: Mode
    /// The long-term key: keep it, and give it to the next `PairingDriver`.
    public var secretKey: [UInt8]
    /// The key of this connection, for encrypted packets. After a full
    /// HiChain it is derived anew each time and is not to be kept; in the
    /// other modes it is the long-term key itself.
    public var sessionKey: [UInt8]
}

public enum PairingFailure: Error, Equatable {
    /// No answer to the request of this stage.
    case noAnswer(PairingDriver.Stage)
    /// The answer could not be read, or failed a cryptographic check.
    case badAnswer(PairingDriver.Stage)
    case watchReportedError(PairingDriver.Stage, code: Int)
    /// `DeviceStatus` answered a value Gadgetbridge has no branch for.
    case unsupportedDeviceStatus(Int)
    /// `SecurityNegotiation` named a mode Gadgetbridge has no branch for.
    case unknownAuthType(Int)
    /// Normal mode derives the bonding key from the watch's Bluetooth
    /// address, which CoreBluetooth does not reveal.
    case watchAddressNeeded
}

public struct PairingDriver {
    public enum Stage: Equatable {
        case linkParams
        case deviceStatus
        case securityNegotiation
        case pinCode
        case hiChain(HuaweiHiChainOperation, step: Int)
        case auth
        case bondParams
        case bond

        var commandId: UInt8 {
            switch self {
            case .linkParams: return DeviceConfigCommand.linkParams.rawValue
            case .deviceStatus: return DeviceConfigCommand.deviceStatus.rawValue
            case .securityNegotiation: return DeviceConfigCommand.securityNegotiation.rawValue
            case .pinCode: return 0x2C
            case .hiChain: return 0x28
            case .auth: return 0x13
            case .bondParams: return 0x0F
            case .bond: return 0x0E
            }
        }

        /// Upstream waits 30 seconds where the user has to confirm on the watch.
        var timeout: Double {
            switch self {
            case .pinCode, .hiChain(.auth, step: 1): return 30
            default: return 5
            }
        }
    }

    public enum Action: Equatable {
        /// Write these frames, then wait at most `timeout` seconds.
        case send(frames: [[UInt8]], timeout: Double)
        /// The packet was not the awaited answer: leave the timer running.
        case keepWaiting
        /// Ask the user, then call `confirmPairing()`.
        case needsConfirmation(PairingSuccess.Mode)
        case finished(PairingSuccess)
        case failed(PairingFailure)
    }

    private struct Cycle {
        var context: HiChainContext
        var randSelf: [UInt8]
        var seed: [UInt8]
        var randPeer: [UInt8] = []
        var psk: [UInt8] = []
        var sessionKey: [UInt8] = []
        var challenge: [UInt8] = []
    }

    static let serviceId: UInt8 = 0x01
    /// Upstream `HuaweiConstants.GROUP_ID`.
    static let groupId = "7B0BC0CBCE474F6C238D9661C63400B797B166EA7849B3A370FC73A9A236E989"

    private let identity: PairingIdentity
    private let deviceType: HuaweiDeviceType
    private let phoneModel: String
    private let watchAddress: String?
    private let maximumFrameLength: Int
    private let random: (Int) -> [UInt8]
    private let now: () -> Int64

    /// The stage whose answer is awaited; nil before `start` and after the end.
    public private(set) var stage: Stage?
    private var mode: PairingSuccess.Mode?
    private var link: LinkParamsResponse?
    /// The long-term key, as soon as there is one. In a full HiChain it
    /// appears before the pairing is over: upstream stores it right away.
    public private(set) var secretKey: [UInt8]?
    private var pinCode: [UInt8]?
    private var cycle: Cycle?
    private var clientNonce: [UInt8] = []
    private var firstKey: [UInt8] = []

    /// - Parameters:
    ///   - secretKey: the key of an earlier pairing with this watch, if any.
    ///   - deviceType: the branch of upstream's sequence to follow.
    ///   - watchAddress: the watch's Bluetooth address, only used to bond in
    ///     Normal mode (`ble` and `aw` devices).
    ///   - maximumFrameLength: the longest write the transport accepts.
    public init(
        identity: PairingIdentity,
        secretKey: [UInt8]? = nil,
        watchAddress: String? = nil,
        deviceType: HuaweiDeviceType = .br,
        phoneModel: String = "iPhone",
        maximumFrameLength: Int = 0xF4,
        random: @escaping (Int) -> [UInt8] = PairingDriver.systemRandom,
        now: @escaping () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }
    ) {
        self.identity = identity
        self.secretKey = secretKey
        self.watchAddress = watchAddress
        self.deviceType = deviceType
        self.phoneModel = phoneModel
        self.maximumFrameLength = maximumFrameLength
        self.random = random
        self.now = now
    }

    public static func systemRandom(_ count: Int) -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        return (0..<count).map { _ in UInt8.random(in: 0...255, using: &generator) }
    }

    public mutating func start() -> Action {
        send(.linkParams, LinkParamsRequest(deviceType: deviceType).buildRequestTLV())
    }

    public mutating func timeOut() -> Action {
        guard let stage else { return .keepWaiting }
        return fail(.noAnswer(stage))
    }

    /// Goes on after `.needsConfirmation`. Does nothing at any other time.
    public mutating func confirmPairing() -> Action {
        guard stage == nil, let mode else { return .keepWaiting }
        do {
            switch mode {
            case .hiChain:
                return secretKey == nil
                    ? send(.pinCode, PinCodeRequest().buildRequestTLV())
                    : try startCycle(.bind)
            case .hiChainLite:
                if secretKey == nil { secretKey = random(16) }
                return link?.authVersion != 0x02
                    ? send(.pinCode, PinCodeRequest().buildRequestTLV())
                    : try sendAuth()
            case .normal:
                if secretKey == nil { secretKey = random(16) }
                return try sendAuth()
            }
        } catch {
            return fail(.badAnswer(.securityNegotiation))
        }
    }

    public mutating func receive(_ packet: ReassembledHuaweiPacket) -> Action {
        guard let stage,
              packet.serviceId == PairingDriver.serviceId,
              packet.commandId == stage.commandId else { return .keepWaiting }
        do {
            let tlv = try HuaweiTLV().parse(packet.payload)
            switch stage {
            case .linkParams: return try receiveLinkParams(tlv)
            case .deviceStatus: return try receiveDeviceStatus(tlv)
            case .securityNegotiation: return try receiveSecurityNegotiation(tlv)
            case .pinCode: return try receivePinCode(tlv)
            case .hiChain(let operation, let step): return try receiveHiChain(tlv, operation, step)
            case .auth: return try receiveAuth(tlv)
            case .bondParams: return try receiveBondParams(tlv)
            case .bond: return succeed()
            }
        } catch let failure as PairingFailure {
            return fail(failure)
        } catch {
            // An answer that cannot be read may be a bare result code.
            // (In SecurityNegotiation, tag 0x7F is the auth type instead.)
            if stage != .securityNegotiation,
               let code = try? HuaweiTLV().parse(packet.payload).int32(huaweiResultCodeTag) {
                return fail(.watchReportedError(stage, code: Int(code)))
            }
            return fail(.badAnswer(stage))
        }
    }

    // MARK: - Sending and ending

    private mutating func send(_ next: Stage, _ tlv: HuaweiTLV) -> Action {
        stage = next
        let negotiated = link.map { Int($0.sliceSize) } ?? 0xF4
        // Below 20 bytes the framing has no room for data.
        let sliceSize = max(20, min(negotiated, maximumFrameLength))
        let frames = HuaweiPacketSerializer.serialize(
            serviceId: PairingDriver.serviceId,
            commandId: next.commandId,
            payload: tlv.serialize(),
            sliceSize: sliceSize)
        return .send(frames: frames, timeout: next.timeout)
    }

    private mutating func succeed(sessionKey: [UInt8]? = nil) -> Action {
        guard let mode, let secretKey else { return fail(.badAnswer(stage ?? .bond)) }
        stage = nil
        self.mode = nil
        return .finished(PairingSuccess(mode: mode, secretKey: secretKey, sessionKey: sessionKey ?? secretKey))
    }

    private mutating func fail(_ failure: PairingFailure) -> Action {
        stage = nil
        mode = nil
        return .failed(failure)
    }

    // MARK: - Negotiation

    private var deviceSupportType: UInt8 { link?.deviceSupportType ?? 0 }

    /// Upstream sets 4 for HiChain3 devices and 2 for every other HiChain one,
    /// and leaves 0 in Normal mode.
    private var authMode: UInt8 {
        guard HuaweiAuthModeResolver.isHiChain(authMode: Int(deviceSupportType)) else { return 0 }
        return deviceSupportType == 4 ? 4 : 2
    }

    private var crypto: HuaweiCrypto {
        HuaweiCrypto(authVersion: Int(link?.authVersion ?? 0), authAlgo: link?.authAlgo ?? 0, authMode: authMode)
    }

    private mutating func receiveLinkParams(_ tlv: HuaweiTLV) throws -> Action {
        link = try LinkParamsResponse(tlv: tlv)
        // Upstream skips this question for BLE devices only.
        guard deviceType == .ble else {
            return send(.deviceStatus, DeviceStatusRequest(askStatus: true).buildRequestTLV())
        }
        return negotiate()
    }

    private mutating func receiveDeviceStatus(_ tlv: HuaweiTLV) throws -> Action {
        // An absent status counts as -1, as upstream does for the AW70.
        let status = Int(try DeviceStatusResponse(tlv: tlv).status ?? -1)
        guard (-1...1).contains(status) else {
            throw PairingFailure.unsupportedDeviceStatus(status)
        }
        return negotiate()
    }

    private mutating func negotiate() -> Action {
        if authMode == 0 {
            mode = .normal
            stage = nil
            return .needsConfirmation(.normal)
        }
        let request = SecurityNegotiationRequest(
            authMode: authMode,
            deviceUUID: Array(identity.authId.utf8),
            phoneModel: phoneModel,
            encryptMethod: link?.encryptMethod ?? 0)
        return send(.securityNegotiation, request.buildRequestTLV())
    }

    private mutating func receiveSecurityNegotiation(_ tlv: HuaweiTLV) throws -> Action {
        let authType = try SecurityNegotiationResponse(tlv: tlv).authType
        guard let variant = HuaweiAuthModeResolver.resolveHiChainVariant(authType: authType) else {
            throw PairingFailure.unknownAuthType(authType)
        }
        let resolved: PairingSuccess.Mode = variant == .hiChain ? .hiChain : .hiChainLite
        mode = resolved
        stage = nil
        return .needsConfirmation(resolved)
    }

    private mutating func receivePinCode(_ tlv: HuaweiTLV) throws -> Action {
        pinCode = try PinCodeResponse(tlv: tlv, crypto: crypto, encryptMethod: link?.encryptMethod ?? 0).pinCode
        return mode == .hiChain ? try startCycle(.auth) : try sendAuth()
    }

    // MARK: - HiChain

    private mutating func startCycle(_ operation: HuaweiHiChainOperation) throws -> Action {
        let context = HiChainContext(
            operation: operation,
            requestId: now(),
            selfAuthId: Array(identity.authId.utf8),
            groupId: PairingDriver.groupId)
        let new = Cycle(context: context, randSelf: random(16), seed: random(32))
        cycle = new
        let request = HiChainStepOneRequest(context: context, randSelf: new.randSelf, seed: new.seed)
        return send(.hiChain(operation, step: 1), try request.buildRequestTLV())
    }

    private mutating func receiveHiChain(
        _ tlv: HuaweiTLV, _ operation: HuaweiHiChainOperation, _ step: Int
    ) throws -> Action {
        let current = Stage.hiChain(operation, step: step)
        let response = try HiChainResponse(tlv: tlv)
        guard response.errorCode == 0 else {
            throw PairingFailure.watchReportedError(current, code: response.errorCode)
        }
        guard var state = cycle else { throw PairingFailure.badAnswer(current) }
        let context = state.context

        switch (step, response.data) {
        case (1, .step1(let data)):
            state.randPeer = data.isoSalt
            state.psk = try hiChainDerivePSK(
                operation: operation, pinCode: pinCode, storedSecretKey: secretKey, seed: state.seed)
            try hiChainVerifyPeerToken(
                psk: state.psk, randSelf: state.randSelf, randPeer: state.randPeer,
                authIdSelf: context.selfAuthId, authIdPeer: data.peerAuthId, peerToken: data.token)
            let token = try hiChainSelfToken(
                psk: state.psk, randSelf: state.randSelf, randPeer: state.randPeer,
                authIdSelf: context.selfAuthId, authIdPeer: data.peerAuthId)
            cycle = state
            let request = HiChainStepTwoRequest(context: context, selfToken: token)
            return send(.hiChain(operation, step: 2), try request.buildRequestTLV())

        case (2, .step2(let data)):
            try hiChainVerifyReturnCodeMac(psk: state.psk, returnCodeMac: data.returnCodeMac)
            state.sessionKey = try hiChainDeriveSessionKey(
                psk: state.psk, randSelf: state.randSelf, randPeer: state.randPeer)
            // The bind cycle has no step 3 on the wire.
            guard operation == .auth else {
                cycle = state
                return try sendResult(state, operation)
            }
            state.challenge = random(16)
            let nonce = random(12)
            let request = HiChainStepThreeRequest(
                context: context, nonce: nonce,
                encData: try hiChainEncryptChallenge(
                    sessionKey: state.sessionKey, nonce: nonce, challenge: state.challenge))
            cycle = state
            return send(.hiChain(operation, step: 3), try request.buildRequestTLV())

        case (3, .step3(let data)):
            secretKey = try hiChainDecryptAuthToken(
                sessionKey: state.sessionKey, nonce: data.nonce,
                encAuthToken: data.encAuthToken, challenge: state.challenge)
            return try sendResult(state, operation)

        case (4, .step4):
            if operation == .auth { return try startCycle(.bind) }
            // Upstream keeps this one in memory only (`paramsProvider`), while
            // step 3's token is what it stores for the next connection.
            let sessionKey = try hiChainDeriveFinalKey(
                sessionKey: state.sessionKey, randSelf: state.randSelf, randPeer: state.randPeer)
            cycle = nil
            return succeed(sessionKey: sessionKey)

        default:
            throw PairingFailure.badAnswer(current)
        }
    }

    private mutating func sendResult(_ state: Cycle, _ operation: HuaweiHiChainOperation) throws -> Action {
        let nonce = random(12)
        let request = HiChainStepFourRequest(
            context: state.context, nonce: nonce,
            encResult: try hiChainEncryptResult(sessionKey: state.sessionKey, nonce: nonce))
        return send(.hiChain(operation, step: 4), try request.buildRequestTLV())
    }

    // MARK: - HiChain-Lite and Normal mode

    private var authKey: [UInt8]? {
        guard authMode == 0x02 else { return nil }
        return link?.authVersion == 0x02 ? secretKey : pinCode
    }

    private var doubleNonce: [UInt8] { (link?.serverNonce ?? []) + clientNonce }

    private mutating func sendAuth() throws -> Action {
        clientNonce = random(16)
        guard let digest = try crypto.digestChallenge(secretKey: authKey, nonce: doubleNonce),
              digest.count >= 48 else {
            throw PairingFailure.badAnswer(.auth)
        }
        firstKey = Array(digest[32..<48])
        let version = link?.authVersion ?? 0
        let request = AuthRequest(
            challenge: Array(digest[0..<32]),
            nonce: [0x00, version] + clientNonce,
            authAlgo: authMode == 0x02 ? link?.authAlgo : nil)
        return send(.auth, request.buildRequestTLV())
    }

    private mutating func receiveAuth(_ tlv: HuaweiTLV) throws -> Action {
        let answer = try AuthResponse(tlv: tlv).challengeResponse
        guard let digest = try crypto.digestResponse(secretKey: authKey, nonce: doubleNonce),
              digest.count >= 32, Array(digest[0..<32]) == answer else {
            throw PairingFailure.badAnswer(.auth)
        }
        // In Normal mode only BLE and AW devices go on to bond.
        if mode == .normal, deviceType != .ble, deviceType != .aw { return succeed() }
        let request = BondParamsRequest(clientSerial: identity.serial, mac: Array(identity.address.utf8))
        return send(.bondParams, request.buildRequestTLV())
    }

    private mutating func receiveBondParams(_ tlv: HuaweiTLV) throws -> Action {
        let params = try BondParamsResponse(tlv: tlv)
        if params.shouldSkipBond(authMode: authMode) { return succeed() }

        let encryptionKey: [UInt8]
        if authMode == 0x02 {
            encryptionKey = firstKey
        } else {
            guard let watchAddress else { throw PairingFailure.watchAddressNeeded }
            encryptionKey = try crypto.createSecretKey(macAddress: watchAddress)
        }
        let iv = deviceSupportType == 0x04
            ? random(16)
            : HuaweiCrypto.initializationVector(
                counter: params.encryptionCounter, randomPrefix: random(12)).iv
        guard let secretKey else { throw PairingFailure.badAnswer(.bondParams) }
        let request = BondRequest(
            clientSerial: identity.serial,
            key: try crypto.encryptBondingKey(
                encryptMethod: link?.encryptMethod ?? 0, data: secretKey, key: encryptionKey, iv: iv),
            iv: iv)
        return send(.bond, request.buildRequestTLV())
    }
}
