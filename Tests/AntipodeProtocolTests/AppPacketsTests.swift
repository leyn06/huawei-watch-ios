// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below were computed independently
// with a small Python TLV encoder, not built from the same
// `HuaweiTLV.put(...)` calls under test. No upstream JUnit test file
// exists for App.java.

import XCTest
@testable import AntipodeProtocol

final class AppPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(AppService.id, 0x2A)
        XCTAssertEqual(AppDeleteRequest.commandId, 0x01)
        XCTAssertEqual(AppNamesRequest.commandId, 0x03)
        XCTAssertEqual(AppInfoParamsRequest.commandId, 0x06)
    }

    // MARK: - AppDeleteRequest

    func testAppDeleteRequestPayload() {
        let hex = AppDeleteRequest.payload(packageName: "com.app")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0101010207636f6d2e617070")
    }

    // MARK: - AppNamesRequest / AppNamesResponse

    func testAppNamesRequestPayloadIsBareTag() {
        let hex = AppNamesRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    func testAppNamesResponseEmptyWhenTag81Absent() throws {
        // Not an error -- upstream guards the whole loop with
        // `contains(0x81)` and treats absence as "no apps".
        let tlv = HuaweiTLV()
        let apps = try AppNamesResponse.parse(tlv)
        XCTAssertEqual(apps, [])
    }

    func testAppNamesResponseOneApp() throws {
        let hex = "812a82280307636f6d2e6170700403312e30050400000064060341707007040000000009040000002a0d0101"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let apps = try AppNamesResponse.parse(tlv)
        XCTAssertEqual(apps, [
            InstalledAppInfo(
                packageName: "com.app",
                version: "1.0",
                size: 100,
                appName: "App",
                appTime: 0,
                versionCode: 42,
                packageType: 1
            ),
        ])
    }

    func testInstalledAppInfoThrowsOnMissingRequiredField() {
        // Every field in `InstalledAppInfo` is read unguarded upstream.
        let partial = HuaweiTLV().put(0x03, "com.app") // no 0x04, etc.
        XCTAssertThrowsError(try InstalledAppInfo(tlv: partial))
    }

    // MARK: - AppInfoParamsRequest / AppInfoParamsResponse

    func testAppInfoParamsRequestPayloadIsBareTag() {
        let hex = AppInfoParamsRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    func testAppInfoParamsResponseDefaultWhenTag81Absent() throws {
        let tlv = HuaweiTLV()
        let params = try AppInfoParamsResponse.parse(tlv)
        XCTAssertEqual(params, AppDeviceParams())
    }

    func testAppInfoParamsResponseFull() throws {
        let hex = "812a822803012604040000001e050231310605726f756e64070201d2080201d20904000000010a0475736572"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let params = try AppInfoParamsResponse.parse(tlv)
        XCTAssertEqual(params, AppDeviceParams(
            type: 38,
            osApiLevel: 30,
            osVersion: "11",
            screenShape: "round",
            width: 466,
            height: 466,
            buildLevel: 1,
            buildType: "user"
        ))
    }

    func testAppInfoParamsResponsePartialLeavesOptionalFieldsAtDefault() throws {
        // Only the three unguarded-upstream fields are present; the
        // five `contains()`-guarded ones (screenShape/width/height/
        // buildLevel/buildType) must fall back to their Java defaults.
        let hex = "810f820d03012604040000001e05023131"
        let tlv = try HuaweiTLV().parse(hexToBytes(hex))
        let params = try AppInfoParamsResponse.parse(tlv)
        XCTAssertEqual(params, AppDeviceParams(
            type: 38,
            osApiLevel: 30,
            osVersion: "11"
        ))
    }

    func testAppInfoParamsResponseThrowsOnMissingRequiredInnerField() {
        // `type`/`osApiLevel`/`osVersion` are read unguarded once 0x81
        // is confirmed present, so a response missing one of them
        // (here `osVersion`, 0x05) must throw rather than default.
        let sub = HuaweiTLV().put(0x03, UInt8(38)).put(0x04, Int32(30))
        let obj82 = HuaweiTLV().put(0x82, object: sub)
        let outer = HuaweiTLV().put(0x81, object: obj82)
        XCTAssertThrowsError(try AppInfoParamsResponse.parse(outer))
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
