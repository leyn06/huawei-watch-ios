// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for OTA.java. Payload hex vectors
// were computed independently with a small Python TLV encoder; parse
// tests build their input TLVs directly with HuaweiTLV.put(...), which
// is non-circular here since those tests exercise parsing, never
// serialization.

import XCTest
@testable import AntipodeProtocol

final class OTAPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(OTAService.id, 0x09)
        XCTAssertEqual(OTAStartQueryRequest.commandId, 0x01)
        XCTAssertEqual(OTADataParamsRequest.commandId, 0x02)
        XCTAssertEqual(OTACommand.dataChunkRequest.rawValue, 0x03)
        XCTAssertEqual(OTACommand.nextChunkSend.rawValue, 0x04)
        XCTAssertEqual(OTAUpdateResultRequest.commandId, 0x06)
        XCTAssertEqual(OTACommand.deviceError.rawValue, 0x07)
        XCTAssertEqual(OTASetStatusRequest.commandId, 0x09)
        XCTAssertEqual(OTASetAutoUpdateRequest.commandId, 0x0C)
        XCTAssertEqual(OTANotifyNewVersionRequest.commandId, 0x0E)
        XCTAssertEqual(OTADeviceRequestRequest.commandId, 0x0F)
        XCTAssertEqual(OTAProgressRequest.commandId, 0x12)
        XCTAssertEqual(OTAGetModeRequest.commandId, 0x13)
        XCTAssertEqual(OTASetChangeLogRequest.commandId, 0x14)
        XCTAssertEqual(OTAGetChangeLogRequest.commandId, 0x15)
    }

    // MARK: - StartQuery

    func testStartQueryPayloadWithoutAdd() {
        let hex = OTAStartQueryRequest.payload(
            firmwareVersion: "1.2.3",
            fileId: 42,
            operation: 7,
            add: false
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0105312e322e330202002a030107")
    }

    func testStartQueryPayloadWithAddAppendsHardcodedFive() {
        let hex = OTAStartQueryRequest.payload(
            firmwareVersion: "1.2.3",
            fileId: 42,
            operation: 7,
            add: true
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0105312e322e330202002a030107050105")
    }

    func testStartQueryResultParseFull() throws {
        let tlv = HuaweiTLV().put(0x04, UInt8(80)).put(huaweiResultCodeTag, Int32(0))
        let result = try OTAStartQueryResult.parse(tlv)
        XCTAssertEqual(result, OTAStartQueryResult(batteryThreshold: 80, respCode: 0))
    }

    func testStartQueryResultParseDefaultsWhenMissing() throws {
        let result = try OTAStartQueryResult.parse(HuaweiTLV())
        XCTAssertEqual(result, OTAStartQueryResult(batteryThreshold: 0, respCode: 0))
    }

    // MARK: - DataParams

    func testDataParamsPayloadIsEmpty() {
        XCTAssertEqual(OTADataParamsRequest.payload(), [])
    }

    func testUploadInfoParseFull() throws {
        let tlv = HuaweiTLV()
            .put(0x01, Int32(10))
            .put(0x02, Int32(20))
            .put(0x03, Int32(512))
            .put(0x04, Int32(5))
            .put(0x05, Int32(1))
            .put(0x06, Int32(1))
        let info = try OTAUploadInfo.parse(tlv)
        XCTAssertEqual(info, OTAUploadInfo(
            waitTimeout: 10,
            restartTimeout: 20,
            maxUnitSize: 512,
            interval: 5,
            ack: true,
            offset: true
        ))
    }

    func testUploadInfoParseOnlyRequiresMaxUnitSize() throws {
        let tlv = HuaweiTLV().put(0x03, Int32(256))
        let info = try OTAUploadInfo.parse(tlv)
        XCTAssertEqual(info, OTAUploadInfo(
            waitTimeout: 0,
            restartTimeout: 0,
            maxUnitSize: 256,
            interval: 0,
            ack: false,
            offset: false
        ))
    }

    func testUploadInfoParseThrowsWhenMaxUnitSizeMissing() {
        // Unguarded upstream, unlike every other field in this struct.
        XCTAssertThrowsError(try OTAUploadInfo.parse(HuaweiTLV()))
    }

    // MARK: - DataChunkRequest

    func testDataChunkResultParsesErrorAndSkipsOtherFields() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, Int32(5))
        let result = try OTADataChunkResult.parse(tlv)
        XCTAssertEqual(result, .error(5))
    }

    func testDataChunkResultParsesChunk() throws {
        let tlv = HuaweiTLV()
            .put(0x01, Int32(1000))
            .put(0x02, Int32(256))
            .put(0x03, [0xAA, 0xBB])
            .put(0x04, Int32(1))
        let result = try OTADataChunkResult.parse(tlv)
        XCTAssertEqual(result, .chunk(fileOffset: 1000, chunkLength: 256, bitmap: [0xAA, 0xBB], wifiSend: 1))
    }

    func testDataChunkResultParsesChunkWithoutOptionalFields() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(1000)).put(0x02, Int32(256))
        let result = try OTADataChunkResult.parse(tlv)
        XCTAssertEqual(result, .chunk(fileOffset: 1000, chunkLength: 256, bitmap: nil, wifiSend: 0))
    }

    // MARK: - SizeReport

    func testSizeReportParse() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(2048)).put(0x02, Int32(1024))
        XCTAssertEqual(try OTASizeReport.parse(tlv), OTASizeReport(size: 2048, current: 1024))
    }

    func testSizeReportParseDefaultsWhenMissing() throws {
        XCTAssertEqual(try OTASizeReport.parse(HuaweiTLV()), OTASizeReport(size: 0, current: 0))
    }

    // MARK: - UpdateResult

    func testUpdateResultPayloadIsEmpty() {
        XCTAssertEqual(OTAUpdateResultRequest.payload(), [])
    }

    func testUpdateResultResponseParsesSuccess() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(1))
        XCTAssertEqual(try OTAUpdateResultResponse.parse(tlv), 1)
    }

    func testUpdateResultResponseDefaultsToFailWhenMissing() throws {
        XCTAssertEqual(try OTAUpdateResultResponse.parse(HuaweiTLV()), 0)
    }

    // MARK: - DeviceError

    func testDeviceErrorResponseParse() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, Int32(42))
        XCTAssertEqual(try OTADeviceErrorResponse.parse(tlv), 42)
    }

    func testDeviceErrorResponseDefaultsWhenMissing() throws {
        XCTAssertEqual(try OTADeviceErrorResponse.parse(HuaweiTLV()), 0)
    }

    // MARK: - SetStatus

    func testSetStatusPayloadWithoutWifi() {
        let hex = OTASetStatusRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testSetStatusPayloadWithWifi() {
        let hex = OTASetStatusRequest.payload(useWifi: 1).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101020101")
    }

    // MARK: - SetAutoUpdate

    func testSetAutoUpdatePayloadTrue() {
        let hex = OTASetAutoUpdateRequest.payload(state: true).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testSetAutoUpdatePayloadFalse() {
        let hex = OTASetAutoUpdateRequest.payload(state: false).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010100")
    }

    func testSetAutoUpdateResponseDefaultsWhenMissing() throws {
        XCTAssertEqual(try OTASetAutoUpdateResponse.parse(HuaweiTLV()), 0)
    }

    // MARK: - NotifyNewVersion

    func testNotifyNewVersionPayload() {
        let hex = OTANotifyNewVersionRequest.payload(
            newSoftwareVersion: "2.0.0",
            fileSize: 12345,
            unkn1: 1,
            unkn2: 2,
            timestampSeconds: 1_700_000_000
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0105322e302e30020800000000000030390308000000006553f100040101050102")
    }

    func testNotifyNewVersionResponseDefaultsWhenMissing() throws {
        XCTAssertEqual(try OTANotifyNewVersionResponse.parse(HuaweiTLV()), 0)
    }

    // MARK: - DeviceRequest

    func testDeviceRequestPayload() {
        let hex = OTADeviceRequestRequest.payload(code: 100)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f0400000064")
    }

    func testDeviceRequestResponseDefaultsWhenMissing() throws {
        XCTAssertEqual(try OTADeviceRequestResponse.parse(HuaweiTLV()), 0)
    }

    // MARK: - Progress

    func testProgressPayload() {
        let hex = OTAProgressRequest.payload(percent: 50, state: 1, mode: 2)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010132020101030102")
    }

    // MARK: - GetMode

    func testGetModePayloadIsHardcodedLiteral() {
        XCTAssertEqual(OTAGetModeRequest.payload(), [0x01, 0x01])
    }

    func testGetModeResponseParsesPresentMode() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(2))
        XCTAssertEqual(try OTAGetModeResponse.parse(tlv), 2)
    }

    func testGetModeResponseDefaultsToSentinelWhenMissing() throws {
        XCTAssertEqual(try OTAGetModeResponse.parse(HuaweiTLV()), 0xFF)
    }

    // MARK: - SetChangeLog

    func testSetChangeLogPayload() {
        let hex = OTASetChangeLogRequest.payload(version: "1.0", result: 0)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0103312e30020100")
    }

    func testSetChangeLogResponseDefaultsWhenMissing() throws {
        XCTAssertEqual(try OTASetChangeLogResponse.parse(HuaweiTLV()), 0)
    }

    // MARK: - GetChangeLog

    func testGetChangeLogPayload() {
        let hex = OTAGetChangeLogRequest.payload(version: "1.0", language: "en")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0103312e300202656e")
    }

    func testChangeLogParseFull() throws {
        let tlv = HuaweiTLV().put(0x03, UInt8(1)).put(0x04, "https://example.com/changelog")
        let log = try OTAChangeLog.parse(tlv)
        XCTAssertEqual(log, OTAChangeLog(result: 1, uri: "https://example.com/changelog"))
    }

    func testChangeLogParseDefaultsWhenMissing() throws {
        let log = try OTAChangeLog.parse(HuaweiTLV())
        XCTAssertEqual(log, OTAChangeLog(result: 0, uri: ""))
    }
}
