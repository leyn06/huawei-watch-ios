import XCTest
@testable import AntipodeProtocol

final class P2PPacketsTests: XCTestCase {
    func testPingRequestOmitsFingerprintsDataAndCode() {
        let tlv = P2PRequest(
            cmdId: .ping,
            sequenceId: 7,
            srcPackage: "com.huawei.health",
            dstPackage: "hw.unitedevice.smsquick"
        ).serialize()

        XCTAssertEqual(try tlv.byte(0x01), P2PCommandId.ping.rawValue)
        XCTAssertEqual(try tlv.int16(0x02), 7)
        XCTAssertEqual(try tlv.string(0x03), "com.huawei.health")
        XCTAssertEqual(try tlv.string(0x04), "hw.unitedevice.smsquick")
        XCTAssertFalse(tlv.contains(0x05))
        XCTAssertFalse(tlv.contains(0x06))
        XCTAssertFalse(tlv.contains(0x07))
        XCTAssertFalse(tlv.contains(0x08))
    }

    func testDataRequestIncludesFingerprintsAndSendData() throws {
        let tlv = P2PRequest(
            cmdId: .data,
            sequenceId: 8,
            srcPackage: "hw.unitedevice.smsquick",
            dstPackage: "com.huawei.watch.home",
            srcFingerprint: "UniteDeviceManagement",
            dstFingerprint: "603AC6A5",
            sendData: [0x01, 0x02, 0x03]
        ).serialize()

        XCTAssertEqual(try tlv.string(0x05), "UniteDeviceManagement")
        XCTAssertEqual(try tlv.string(0x06), "603AC6A5")
        XCTAssertEqual(try tlv.bytes(0x07), [0x01, 0x02, 0x03])
        XCTAssertFalse(tlv.contains(0x08))
    }

    func testDataRequestOmitsSendDataTagWhenEmpty() {
        let tlv = P2PRequest(
            cmdId: .data,
            sequenceId: 1,
            srcPackage: "a",
            dstPackage: "b",
            sendData: []
        ).serialize()

        XCTAssertFalse(tlv.contains(0x07))
    }

    func testAckRequestIncludesSendCodeButNotFingerprints() {
        let tlv = P2PRequest(
            cmdId: .ack,
            sequenceId: 9,
            srcPackage: "a",
            dstPackage: "b",
            sendCode: 0xCF
        ).serialize()

        XCTAssertEqual(try? tlv.int32(0x08), 0xCF)
        XCTAssertFalse(tlv.contains(0x05))
        XCTAssertFalse(tlv.contains(0x06))
    }

    func testResponseParsesRequiredFields() throws {
        let tlv = HuaweiTLV()
            .put(0x01, P2PCommandId.data.rawValue)
            .put(0x02, Int16(42))
            .put(0x03, "com.huawei.watch.home")
            .put(0x04, "hw.unitedevice.smsquick")
            .put(0x07, [0x7B, 0x01]) // arbitrary opaque sub-service payload
            .put(0x08, Int32(0xFF))
        let response = try P2PResponse(tlv: tlv)

        XCTAssertEqual(response.cmdId, P2PCommandId.data.rawValue)
        XCTAssertEqual(response.knownCmdId, .data)
        XCTAssertEqual(response.sequenceId, 42)
        XCTAssertEqual(response.srcPackage, "com.huawei.watch.home")
        XCTAssertEqual(response.dstPackage, "hw.unitedevice.smsquick")
        XCTAssertEqual(response.respData, [0x7B, 0x01])
        XCTAssertEqual(response.respCode, 0xFF)
    }

    func testUnsolicitedAckSwapsSrcAndDstPackages() throws {
        let tlv = HuaweiTLV()
            .put(0x01, P2PCommandId.ping.rawValue)
            .put(0x02, Int16(42))
            .put(0x03, "com.huawei.watch.home")
            .put(0x04, "hw.unitedevice.smsquick")
        let response = try P2PResponse(tlv: tlv)

        let ack = unsolicitedAck(replyingTo: response, code: 0xcd)

        XCTAssertEqual(ack.cmdId, .ack)
        XCTAssertEqual(ack.sequenceId, 42)
        XCTAssertEqual(ack.srcPackage, "hw.unitedevice.smsquick", "the incoming packet's dstPackage")
        XCTAssertEqual(ack.dstPackage, "com.huawei.watch.home", "the incoming packet's srcPackage")
        XCTAssertEqual(ack.sendCode, 0xcd)
        XCTAssertNil(ack.sendData)
    }

    func testResponseUnknownCmdIdIsKeptRawWithNilKnownCmdId() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(0x99))
            .put(0x02, Int16(1))
            .put(0x03, "a")
            .put(0x04, "b")
        let response = try P2PResponse(tlv: tlv)

        XCTAssertEqual(response.cmdId, 0x99)
        XCTAssertNil(response.knownCmdId)
    }

    func testResponseAppliesDefaultsWhenOptionalTagsMissing() throws {
        let tlv = HuaweiTLV()
            .put(0x01, P2PCommandId.ping.rawValue)
            .put(0x02, Int16(1))
            .put(0x03, "a")
            .put(0x04, "b")
        let response = try P2PResponse(tlv: tlv)

        XCTAssertNil(response.srcFingerprint)
        XCTAssertNil(response.dstFingerprint)
        XCTAssertNil(response.respData)
        XCTAssertEqual(response.respCode, 0)
    }

    func testResponseThrowsWhenARequiredFieldIsMissing() {
        // No tag 0x04 (dstPackage).
        let tlv = HuaweiTLV()
            .put(0x01, P2PCommandId.ping.rawValue)
            .put(0x02, Int16(1))
            .put(0x03, "a")
        XCTAssertThrowsError(try P2PResponse(tlv: tlv))
    }
}
