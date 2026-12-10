// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below were computed independently
// with a small Python TLV encoder, not built from the same
// `HuaweiTLV.put(...)` calls under test. No upstream JUnit test file
// exists for Watchface.java.

import XCTest
@testable import AntipodeProtocol

final class WatchfacePacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(WatchfaceService.id, 0x27)
        XCTAssertEqual(WatchfaceParamsRequest.commandId, 0x01)
        XCTAssertEqual(DeviceWatchInfoRequest.commandId, 0x02)
        XCTAssertEqual(WatchfaceOperationRequest.commandId, 0x03)
        XCTAssertEqual(WatchfaceConfirmRequest.commandId, 0x05)
        XCTAssertEqual(WatchfaceNameInfoRequest.commandId, 0x06)
    }

    // MARK: - WatchfaceParams

    func testWatchfaceParamsRequestPayload() {
        let hex = WatchfaceParamsRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010002000300040005000e000f00")
    }

    func testWatchfaceParamsResponseFull() throws {
        let hex = "0103322e30020201d2030201d20401020501030607312e302c312e31"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let params = try WatchfaceParamsResponse.parse(tlv)
        XCTAssertEqual(params, WatchfaceDeviceParams(
            maxVersion: "2.0",
            width: 466,
            height: 466,
            supportFileType: 2,
            sort: 3,
            otherWatchfaceVersions: "1.0,1.1"
        ))
    }

    func testWatchfaceParamsResponseDefaultsOtherVersionsWhenTag06Absent() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "2.0")
            .put(0x02, [0x01, 0xD2])
            .put(0x03, [0x01, 0xD2])
            .put(0x04, UInt8(2))
            .put(0x05, UInt8(3))
        let params = try WatchfaceParamsResponse.parse(tlv)
        XCTAssertEqual(params.otherWatchfaceVersions, "")
    }

    func testWatchfaceParamsResponseThrowsOnMissingRequiredField() {
        let tlv = HuaweiTLV().put(0x01, "2.0") // no width/height/etc.
        XCTAssertThrowsError(try WatchfaceParamsResponse.parse(tlv))
    }

    // MARK: - DeviceWatchInfo

    func testDeviceWatchInfoRequestPayload() {
        let hex = DeviceWatchInfoRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100060103")
    }

    func testDeviceWatchInfoResponseEmptyWhenTag81Absent() throws {
        let apps = try DeviceWatchInfoResponse.parse(HuaweiTLV())
        XCTAssertEqual(apps, [])
    }

    func testDeviceWatchInfoResponseOneWatchface() throws {
        // tag 0x05 (`type`) = 0x83 = 0b1000_0011: bit 0 (current) +
        // bit 1 (factory) + bit 7 (kaleidoscope) set. tag 0x07
        // (`expandedType`) = 0x80, deliberately given the *same* top
        // bit so a naive read of either field would look plausible --
        // the assertions below confirm `isKaleidoscope` really does
        // track `type`, not `expandedType` (see
        // `InstalledWatchfaceInfo`'s doc comment on that upstream
        // comment/accessor mismatch), by checking `isEditable` (bit 3
        // of `type`, which is 0) stays false even though a bit-3 read
        // of `expandedType` (also 0 here) wouldn't distinguish the two.
        let hex = "8112821003036162630403312e30050183070180"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let watchfaces = try DeviceWatchInfoResponse.parse(tlv)
        XCTAssertEqual(watchfaces, [
            InstalledWatchfaceInfo(fileName: "abc", version: "1.0", type: Int8(bitPattern: 0x83), expandedType: Int8(bitPattern: 0x80)),
        ])
        let info = watchfaces[0]
        XCTAssertTrue(info.isCurrent)
        XCTAssertTrue(info.isFactory)
        XCTAssertFalse(info.isEditable)
        XCTAssertTrue(info.isKaleidoscope)
        XCTAssertEqual(info.expandedType, Int8(bitPattern: 0x80))
    }

    func testInstalledWatchfaceInfoDefaultsExpandedTypeWhenTag07Absent() throws {
        let tlv = HuaweiTLV().put(0x03, "abc").put(0x04, "1.0").put(0x05, UInt8(0))
        let info = try InstalledWatchfaceInfo(tlv: tlv)
        XCTAssertEqual(info.expandedType, 0)
    }

    func testInstalledWatchfaceInfoThrowsOnMissingRequiredField() {
        let tlv = HuaweiTLV().put(0x03, "abc") // no version/type
        XCTAssertThrowsError(try InstalledWatchfaceInfo(tlv: tlv))
    }

    // MARK: - WatchfaceOperation

    func testWatchfaceOperationRequestPayload() throws {
        let hex = try WatchfaceOperationRequest.payload(fileName: "abc_1.0", operation: .active)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01036162630203312e30030101")
    }

    func testWatchfaceOperationRequestDeleteCode() throws {
        let payload = try WatchfaceOperationRequest.payload(fileName: "abc_1.0", operation: .delete)
        XCTAssertEqual(payload.last, 2)
    }

    func testWatchfaceOperationRequestThrowsWithoutUnderscore() {
        // Mirrors upstream's own unguarded `fileName.split("_")[1]` --
        // a malformed name is a hard failure there too, just an
        // uncaught exception rather than a typed Swift error.
        XCTAssertThrowsError(try WatchfaceOperationRequest.payload(fileName: "noUnderscore", operation: .active))
    }

    // MARK: - WatchfaceConfirm

    func testWatchfaceConfirmRequestPayload() {
        let hex = WatchfaceConfirmRequest.payload(fileName: "abc_1.0")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01036162630203312e307f04000186a0")
    }

    func testWatchfaceConfirmRequestDoesNotThrowWithoutUnderscore() {
        // The confirmed asymmetry with WatchfaceOperationRequest above:
        // this sibling request defaults the version to "" instead of
        // failing, matching upstream's own ternary fallback.
        let hex = WatchfaceConfirmRequest.payload(fileName: "abc")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010361626302007f04000186a0")
    }

    func testWatchfaceConfirmResponseFull() throws {
        let hex = "01036162630203312e30030102"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let result = try WatchfaceConfirmResponse.parse(tlv)
        XCTAssertEqual(result, WatchfaceConfirmResult(fileName: "abc_1.0", reportType: 2))
    }

    func testWatchfaceConfirmResponseDefaultsReportTypeWhenTag03Absent() throws {
        let hex = "01036162630203312e30"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let result = try WatchfaceConfirmResponse.parse(tlv)
        XCTAssertEqual(result, WatchfaceConfirmResult(fileName: "abc_1.0", reportType: 0))
    }

    // MARK: - WatchfaceNameInfo

    func testWatchfaceNameInfoRequestPayload() {
        let watchfaces = [
            InstalledWatchfaceInfo(fileName: "a_1", version: "", type: 0),
            InstalledWatchfaceInfo(fileName: "b_2", version: "", type: 0),
        ]
        let hex = WatchfaceNameInfoRequest.payload(watchfaceList: watchfaces)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101820e83050403615f3183050403625f32")
    }

    func testWatchfaceNameInfoRequestEmptyList() {
        let hex = WatchfaceNameInfoRequest.payload(watchfaceList: [])
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0101018200")
    }

    func testWatchfaceNameInfoResponseEmptyWhenTag82Absent() throws {
        let names = try WatchfaceNameInfoResponse.parse(HuaweiTLV())
        XCTAssertEqual(names, [:])
    }

    func testWatchfaceNameInfoResponseTwoEntries() throws {
        let hex = "821b830c0403615f310505416c706861830b0403625f32050442657461"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let names = try WatchfaceNameInfoResponse.parse(tlv)
        XCTAssertEqual(names, ["a_1": "Alpha", "b_2": "Beta"])
    }
}

private func hexToBytes(_ hex: String) -> [UInt8] {
    var bytes: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        bytes.append(UInt8(hex[index..<next], radix: 16)!)
        index = next
    }
    return bytes
}
