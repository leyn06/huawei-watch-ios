// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for DataSync.java. Payload hex
// vectors were computed independently with a small Python TLV
// encoder; parse tests build their input TLVs directly with
// HuaweiTLV.put(...), which is non-circular here since they test
// parsing, never serialization.

import XCTest
@testable import AntipodeProtocol

final class DataSyncPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(DataSyncService.id, 0x37)
        XCTAssertEqual(DataSyncReplyCode.ok, 100_000)
        XCTAssertEqual(ConfigCommandRequest.commandId, 0x01)
        XCTAssertEqual(EventCommandRequest.commandId, 0x02)
        XCTAssertEqual(DataCommandRequest.commandId, 0x03)
        XCTAssertEqual(DictDataCommandRequest.commandId, 0x04)
    }

    // MARK: - ConfigCommand

    func testConfigCommandRequestEmptyListOmitsTag0x83() {
        let hex = ConfigCommandRequest.payload(srcPackage: "com.a", dstPackage: "com.b", configDataList: [])
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0105636f6d2e610205636f6d2e62")
    }

    func testConfigCommandRequestOneEntryOmitsUnsetFields() {
        let entry = DataSyncConfigEntry(configId: 5, configAction: 2, configData: [0xAA, 0xBB])
        let hex = ConfigCommandRequest.payload(srcPackage: "com.a", dstPackage: "com.b", configDataList: [entry])
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0105636f6d2e610205636f6d2e62830f840d0504000000050601020702aabb")
    }

    func testConfigCommandResponseParsesEntriesOnSuccess() throws {
        let item = HuaweiTLV().put(0x05, Int32(5)).put(0x06, UInt8(2)).put(0x07, [0xAA, 0xBB])
        let container = HuaweiTLV().put(0x84, object: item)
        let tlv = HuaweiTLV()
            .put(0x01, "com.a")
            .put(0x02, "com.b")
            .put(0x83, object: container)
        let result = try ConfigCommandResponse.parse(tlv)
        XCTAssertEqual(result.srcPackage, "com.a")
        XCTAssertEqual(result.dstPackage, "com.b")
        XCTAssertEqual(result.code, DataSyncReplyCode.ok)
        XCTAssertEqual(result.configDataList.count, 1)
        XCTAssertEqual(result.configDataList[0].configId, 5)
        XCTAssertEqual(result.configDataList[0].configAction, 2)
        XCTAssertEqual(result.configDataList[0].configData, [0xAA, 0xBB])
    }

    func testConfigCommandResponseSkipsEntriesWhenErrorPresent() throws {
        let item = HuaweiTLV().put(0x05, Int32(5))
        let container = HuaweiTLV().put(0x84, object: item)
        let tlv = HuaweiTLV()
            .put(0x01, "com.a")
            .put(0x02, "com.b")
            .put(0x7F, Int32(42))
            .put(0x83, object: container)
        let result = try ConfigCommandResponse.parse(tlv)
        XCTAssertEqual(result.code, 42)
        XCTAssertTrue(result.configDataList.isEmpty)
    }

    func testConfigCommandResponseDefaultsErrorToOkWhenTagAbsent() throws {
        let tlv = HuaweiTLV().put(0x01, "com.a").put(0x02, "com.b")
        let result = try ConfigCommandResponse.parse(tlv)
        XCTAssertEqual(result.code, DataSyncReplyCode.ok)
        XCTAssertTrue(result.configDataList.isEmpty)
    }

    func testConfigCommandResponseThrowsOnMissingPackageNames() {
        XCTAssertThrowsError(try ConfigCommandResponse.parse(HuaweiTLV()))
    }

    // MARK: - EventCommand

    func testEventCommandRequestWithData() {
        let event = DataSyncEventData(eventId: 7, eventLevel: 2, data: [0x01, 0x02, 0x03])
        let hex = EventCommandRequest.payload(srcPackage: "src", dstPackage: "dst", event: event)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010373726302036473740304000000070404000000020503010203")
    }

    func testEventCommandRequestNoDataOmitsTag0x05() {
        let event = DataSyncEventData()
        let hex = EventCommandRequest.payload(srcPackage: "src", dstPackage: "dst", event: event)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01037372630203647374030400000000040400000000")
    }

    func testEventCommandResponseParsesOnSuccess() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "src")
            .put(0x02, "dst")
            .put(0x03, Int32(7))
            .put(0x04, Int32(2))
            .put(0x05, [0x01, 0x02, 0x03])
        let result = try EventCommandResponse.parse(tlv)
        XCTAssertEqual(result.code, DataSyncReplyCode.ok)
        XCTAssertEqual(result.event.eventId, 7)
        XCTAssertEqual(result.event.eventLevel, 2)
        XCTAssertEqual(result.event.data, [0x01, 0x02, 0x03])
    }

    func testEventCommandResponseSkipsFieldsWhenErrorPresent() throws {
        // Upstream returns immediately on error, never touching 0x03-0x05
        // -- so even if they're absent here, parsing must not throw.
        let tlv = HuaweiTLV().put(0x01, "src").put(0x02, "dst").put(0x7F, Int32(42))
        let result = try EventCommandResponse.parse(tlv)
        XCTAssertEqual(result.code, 42)
        XCTAssertEqual(result.event, DataSyncEventData())
    }

    func testEventCommandResponseThrowsOnMissingDataWhenSuccess() {
        let tlv = HuaweiTLV().put(0x01, "src").put(0x02, "dst").put(0x03, Int32(1)).put(0x04, Int32(1))
        XCTAssertThrowsError(try EventCommandResponse.parse(tlv))
    }

    // MARK: - DataCommand / DictDataCommand

    func testDataCommandRequestPayload() {
        let hex = DataCommandRequest.payload(srcPackage: "p", dstPackage: "q")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010170020171")
    }

    func testDictDataCommandRequestPayload() {
        let hex = DictDataCommandRequest.payload(srcPackage: "p", dstPackage: "q")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010170020171")
    }

    func testDataCommandResponseParsesCodeRegardlessOfSuccess() throws {
        let ok = try DataCommandResponse.parse(HuaweiTLV().put(0x01, "p").put(0x02, "q"))
        XCTAssertEqual(ok.code, DataSyncReplyCode.ok)

        let failed = try DataCommandResponse.parse(HuaweiTLV().put(0x01, "p").put(0x02, "q").put(0x7F, Int32(5)))
        XCTAssertEqual(failed.code, 5)
    }

    func testDictDataCommandResponseParsesCodeRegardlessOfSuccess() throws {
        let ok = try DictDataCommandResponse.parse(HuaweiTLV().put(0x01, "p").put(0x02, "q"))
        XCTAssertEqual(ok.code, DataSyncReplyCode.ok)
    }
}
