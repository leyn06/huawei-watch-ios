import XCTest
@testable import AntipodeProtocol

final class HandshakeProbeTests: XCTestCase {
    private typealias Request = HandshakeProbe.Request

    private func packet(command: UInt8, tlv: HuaweiTLV, service: UInt8 = 0x01) throws -> ReassembledHuaweiPacket {
        let frames = HuaweiPacketSerializer.serialize(serviceId: service, commandId: command, payload: tlv.serialize())
        let result = try HuaweiPacketReassembler().feed(frames[0])
        return try XCTUnwrap(result.packet)
    }

    private func linkParamsAnswer() -> HuaweiTLV {
        // Tag 0x05: one unused byte, authVersion 2, then a 16-byte nonce.
        HuaweiTLV().put(0x05, [0x00, 0x02] + [UInt8](repeating: 0xAB, count: 16)).put(0x07, UInt8(0x03))
    }

    private func sent(_ step: HandshakeProbe.Step) throws -> Request {
        guard case .send(let request) = step else {
            XCTFail("expected a request, got \(step)")
            throw CancellationError()
        }
        return request
    }

    func testRequestsAreTheTwoPortedOnes() throws {
        let linkParams = Request(kind: .linkParams, characteristic: "FE01", tagSix: false)
        XCTAssertEqual(linkParams.frames, HuaweiPacketSerializer.serialize(
            serviceId: 0x01, commandId: 0x01,
            payload: LinkParamsRequest(deviceType: .br).buildRequestTLV().serialize()))
        let status = Request(kind: .deviceStatus, characteristic: "FE01", tagSix: false)
        XCTAssertEqual(status.frames, HuaweiPacketSerializer.serialize(
            serviceId: 0x01, commandId: 0x16,
            payload: HuaweiTLV().put(0x01).serialize()))
    }

    func testSilenceTriesEveryVariantInOrderThenStops() throws {
        var probe = HandshakeProbe(writeCharacteristics: ["FE05", "FE01"])
        var requests = [try sent(probe.start())]
        for _ in 0..<3 { requests.append(try sent(probe.timeOut())) }

        XCTAssertEqual(requests.map(\.characteristic), ["FE01", "FE05", "FE01", "FE05"])
        XCTAssertEqual(requests.map(\.tagSix), [false, false, true, true])
        XCTAssertEqual(probe.timeOut(), .finished)
        XCTAssertEqual(probe.linkParamsAttempts, 4)
        XCTAssertNil(probe.linkParams)
    }

    func testAnswerIsFollowedByDeviceStatusOnTheSameChannel() throws {
        var probe = HandshakeProbe(writeCharacteristics: ["FE01", "FE05"])
        _ = probe.start()
        _ = probe.timeOut()

        let next = try sent(probe.receive(try packet(command: 0x01, tlv: linkParamsAnswer()), from: "FE06"))
        XCTAssertEqual(next.kind, .deviceStatus)
        XCTAssertEqual(next.characteristic, "FE05")
        XCTAssertEqual(probe.answeredRequest?.characteristic, "FE05")
        XCTAssertEqual(probe.answerCharacteristic, "FE06")
        XCTAssertEqual(probe.linkParams?.deviceSupportType, 0x03)
        XCTAssertEqual(probe.linkParams?.authVersion, 0x02)

        let status = try packet(command: 0x16, tlv: HuaweiTLV().put(0x01, UInt8(0x01)))
        XCTAssertEqual(probe.receive(status, from: "FE06"), .finished)
        XCTAssertEqual(probe.deviceStatus?.status, 1)
        XCTAssertEqual(probe.linkParamsAttempts, 2)
    }

    func testMissingDeviceStatusAnswerEndsTheProbe() throws {
        var probe = HandshakeProbe(writeCharacteristics: ["FE01"])
        _ = probe.start()
        _ = probe.receive(try packet(command: 0x01, tlv: linkParamsAnswer()), from: "FE02")

        XCTAssertEqual(probe.timeOut(), .finished)
        XCTAssertNotNil(probe.linkParams)
        XCTAssertNil(probe.deviceStatus)
    }

    func testUnreadableAnswerMovesToTheNextVariant() throws {
        var probe = HandshakeProbe(writeCharacteristics: ["FE01"])
        _ = probe.start()

        // A result code alone, without the fields of a LinkParams answer.
        let refusal = try packet(command: 0x01, tlv: HuaweiTLV().put(0x7F, [0x00, 0x01, 0x86, 0xA0]))
        let next = try sent(probe.receive(refusal, from: "FE02"))

        XCTAssertTrue(next.tagSix)
        XCTAssertEqual(probe.unrecognizedAnswers, 1)
        XCTAssertNil(probe.answeredRequest)
    }

    func testUnrelatedPacketsAreIgnored() throws {
        var probe = HandshakeProbe(writeCharacteristics: ["FE01"])
        _ = probe.start()

        XCTAssertEqual(probe.receive(try packet(command: 0x16, tlv: HuaweiTLV().put(0x01)), from: "FE02"), .keepWaiting)
        XCTAssertEqual(probe.receive(try packet(command: 0x01, tlv: linkParamsAnswer(), service: 0x02), from: "FE02"), .keepWaiting)
        XCTAssertNil(probe.linkParams)
    }
}
