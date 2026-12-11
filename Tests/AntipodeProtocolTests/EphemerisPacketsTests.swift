// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Ephemeris.java. Payload hex
// vectors were computed independently with a small Python TLV
// encoder; parse tests build their input TLVs directly with
// HuaweiTLV.put(...), which is non-circular here since they test
// parsing, never serialization.

import XCTest
@testable import AntipodeProtocol

final class EphemerisPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(EphemerisService.id, 0x1F)
        XCTAssertEqual(OperatorResponse.commandId, 0x01)
        XCTAssertEqual(ParameterConsultRequest.commandId, 0x02)
        XCTAssertEqual(FileStatusRequest.commandId, 0x03)
    }

    // MARK: - OperatorData

    func testOperatorIncomingRequestParse() throws {
        let subTlv = HuaweiTLV().put(0x02, UInt8(0xFE)).put(0x03, Int32(123_456))
        let tlv = HuaweiTLV().put(0x81, object: subTlv)
        let result = try OperatorIncomingRequest.parse(tlv)
        XCTAssertEqual(result.operationInfo, -2) // 0xFE as signed Int8
        XCTAssertEqual(result.operationTime, 123_456)
    }

    func testOperatorIncomingRequestThrowsOnMissingContainer() {
        XCTAssertThrowsError(try OperatorIncomingRequest.parse(HuaweiTLV()))
    }

    func testOperatorResponsePayload() {
        let hex = OperatorResponse.payload(responseCode: HuaweiResultCode.success.rawValue)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0")
    }

    // MARK: - ParameterConsult

    func testParameterConsultRequestPayload() {
        let hex = ParameterConsultRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    func testParameterConsultResultParsePositiveByte() throws {
        let subTlv = HuaweiTLV().put(0x04, UInt8(0x05)).put(0x05, UInt8(0x02)).put(0x06, "abc123")
        let tlv = HuaweiTLV().put(0x81, object: subTlv)
        let result = try ParameterConsultResult.parse(tlv)
        XCTAssertEqual(result.consultDeviceTime, 5000)
        XCTAssertEqual(result.downloadVersion, 2)
        XCTAssertEqual(result.downloadTag, "abc123")
    }

    func testParameterConsultResultParseNegativeByteSignExtends() throws {
        // 0xFF as a signed Java byte is -1; upstream's int widening
        // then multiplies by 1000, giving -1000, not 255000.
        let subTlv = HuaweiTLV().put(0x04, UInt8(0xFF)).put(0x05, UInt8(0x00)).put(0x06, "")
        let tlv = HuaweiTLV().put(0x81, object: subTlv)
        let result = try ParameterConsultResult.parse(tlv)
        XCTAssertEqual(result.consultDeviceTime, -1000)
    }

    func testParameterConsultResultThrowsOnMissingContainer() {
        XCTAssertThrowsError(try ParameterConsultResult.parse(HuaweiTLV()))
    }

    // MARK: - FileStatus

    func testFileStatusRequestPayloadPositive() {
        let hex = FileStatusRequest.payload(status: 5).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010105")
    }

    func testFileStatusRequestPayloadNegative() {
        let hex = FileStatusRequest.payload(status: -5).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0101fb")
    }

    func testFileStatusResponseParse() throws {
        let tlv = HuaweiTLV().put(0x7F, HuaweiResultCode.success.rawValue)
        XCTAssertEqual(try FileStatusResponse.parse(tlv), HuaweiResultCode.success.rawValue)
    }

    func testFileStatusResponseThrowsOnMissingTag() {
        XCTAssertThrowsError(try FileStatusResponse.parse(HuaweiTLV()))
    }
}
