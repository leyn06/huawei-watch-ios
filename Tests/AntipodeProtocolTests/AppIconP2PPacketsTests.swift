// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class AppIconP2PPacketsTests: XCTestCase {
    // MARK: - Outgoing message envelopes

    func testAnnounceRequestEnvelopeShape() throws {
        let request = AppIconAnnounceRequest(appInfoHash: "abcd1234", appPkgName: "com.example.app", appName: "Example")
        let json = try JSONSerialization.jsonObject(with: request.envelope()) as! [String: Any]

        XCTAssertEqual(json["msgType"] as? Int, 6001)
        let body = json["msgBody"] as! [String: Any]
        XCTAssertEqual(body["appInfoHash"] as? String, "abcd1234")
        XCTAssertEqual(body["appPkgName"] as? String, "com.example.app")
        XCTAssertEqual(body["appName"] as? String, "Example")
        XCTAssertEqual(body["retCode"] as? Int, 10000)
    }

    func testUploadResultEnvelopeShape() throws {
        let result = AppIconUploadResult(appPkgName: "com.example.app", retCode: 10006, appInfoHash: "abcd1234")
        let json = try JSONSerialization.jsonObject(with: result.envelope()) as! [String: Any]

        XCTAssertEqual(json["msgType"] as? Int, 6002)
        let body = json["msgBody"] as! [String: Any]
        XCTAssertEqual(body["appPkgName"] as? String, "com.example.app")
        XCTAssertEqual(body["retCode"] as? Int, 10006)
        XCTAssertEqual(body["appInfoHash"] as? String, "abcd1234")
    }

    // MARK: - Incoming: AppIconDeviceRequest (msgType 6001)

    func testDeviceRequestStopDoesNotRequireAppInfoHash() throws {
        for retCode in [10004, 10005] {
            let request = try AppIconDeviceRequest(msgBody: ["retCode": retCode, "appPkgName": "com.example.app"])
            XCTAssertEqual(request, .stop(appPkgName: "com.example.app", retCode: retCode))
        }
    }

    func testDeviceRequestIconNeededRequiresSizeFields() throws {
        for retCode in [10001, 10002, 10003] {
            let request = try AppIconDeviceRequest(msgBody: [
                "retCode": retCode,
                "appPkgName": "com.example.app",
                "appInfoHash": "hash1",
                "iconWidth": 48,
                "iconHeight": 48,
            ])
            XCTAssertEqual(request, .iconNeeded(appPkgName: "com.example.app", appInfoHash: "hash1", retCode: retCode, iconWidth: 48, iconHeight: 48))
        }
    }

    func testDeviceRequestIconNeededThrowsWithoutSizeFields() {
        XCTAssertThrowsError(try AppIconDeviceRequest(msgBody: [
            "retCode": 10001, "appPkgName": "com.example.app", "appInfoHash": "hash1",
        ]))
    }

    func testDeviceRequestUnknownRetCodeStillReadsAppInfoHash() throws {
        let request = try AppIconDeviceRequest(msgBody: [
            "retCode": 42, "appPkgName": "com.example.app", "appInfoHash": "hash1",
        ])
        XCTAssertEqual(request, .unknownRetCode(appPkgName: "com.example.app", appInfoHash: "hash1", retCode: 42))
    }

    func testDeviceRequestThrowsWhenAppPkgNameMissing() {
        XCTAssertThrowsError(try AppIconDeviceRequest(msgBody: ["retCode": 10004]))
    }

    // MARK: - Incoming: AppIconDeviceStop (msgType 6002)

    func testDeviceStopOnlyTriggersOnRetCode10011() throws {
        let stop = try AppIconDeviceStop(msgBody: ["appPkgName": "com.example.app", "retCode": 10011])
        XCTAssertTrue(stop.shouldStopCurrentUpload)

        let other = try AppIconDeviceStop(msgBody: ["appPkgName": "com.example.app", "retCode": 10006])
        XCTAssertFalse(other.shouldStopCurrentUpload)
    }

    // MARK: - parseAppIconMessage routing

    func testParseRoutesMsgTypeToTheRightShape() throws {
        let requestData = try JSONSerialization.data(withJSONObject: [
            "msgType": 6001,
            "msgBody": ["retCode": 10004, "appPkgName": "com.example.app"],
        ])
        guard case .deviceRequest(let request) = try parseAppIconMessage(requestData) else {
            return XCTFail("expected .deviceRequest")
        }
        XCTAssertEqual(request, .stop(appPkgName: "com.example.app", retCode: 10004))

        let stopData = try JSONSerialization.data(withJSONObject: [
            "msgType": 6002,
            "msgBody": ["appPkgName": "com.example.app", "retCode": 10011],
        ])
        guard case .deviceStop(let stop) = try parseAppIconMessage(stopData) else {
            return XCTFail("expected .deviceStop")
        }
        XCTAssertTrue(stop.shouldStopCurrentUpload)
    }

    func testParseReturnsNilForUnknownMsgType() throws {
        let data = try JSONSerialization.data(withJSONObject: ["msgType": 9999, "msgBody": [:] as [String: Any]])
        XCTAssertNil(try parseAppIconMessage(data))
    }

    // MARK: - Lookup tables

    func testFileNameTypeMapping() {
        XCTAssertEqual(appIconFileNameType(forDeviceRetCode: 10001), 1)
        XCTAssertEqual(appIconFileNameType(forDeviceRetCode: 10002), 2)
        XCTAssertEqual(appIconFileNameType(forDeviceRetCode: 10003), 3)
        XCTAssertEqual(appIconFileNameType(forDeviceRetCode: 99999), 2) // fallback
    }

    func testFileNameStripsDotsFromPackageName() {
        let name = appIconFileName(appPkgName: "com.example.app", appInfoHash: "deadbeef", retCode: 10002)
        XCTAssertEqual(name, "deadbeef_comexampleapp_2.bin")
    }

    func testUploadResultCodeMapping() {
        XCTAssertEqual(appIconUploadResultCode(forDeviceRetCode: 10001), 10006)
        XCTAssertEqual(appIconUploadResultCode(forDeviceRetCode: 10002), 10007)
        XCTAssertEqual(appIconUploadResultCode(forDeviceRetCode: 10003), 10008)
        XCTAssertEqual(appIconUploadResultCode(forDeviceRetCode: 99999), 10007) // fallback
    }

    // MARK: - Java String.hashCode() transcription

    func testJavaStringHashCodeMatchesKnownValues() {
        // Well-known reference values for java.lang.String#hashCode().
        XCTAssertEqual(javaStringHashCode(""), 0)
        XCTAssertEqual(javaStringHashCode("a"), 97)
        XCTAssertEqual(javaStringHashCode("hello"), 99_162_322)
    }

    func testAppIconHashInfoIsBigEndianHex() {
        // javaStringHashCode("com.example.app1.0") == -28356349
        // == 0xFE4F5103 as an unsigned 32-bit bit pattern, big-endian.
        XCTAssertEqual(appIconHashInfo(packageName: "com.example.app", versionCode: "1.0"), "fe4f5103")
        XCTAssertEqual(appIconHashInfo(packageName: "", versionCode: ""), "00000000")
    }

    // MARK: - encodeAppIconImage (RLE codec)

    private func readLE16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private func readLE32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16) | (UInt32(bytes[offset + 3]) << 24)
    }

    func testEncodeHeaderFields() {
        let bytes = encodeAppIconImage(width: 5, height: 7, argbPixels: Array(repeating: 0, count: 35))
        XCTAssertEqual(readLE16(bytes, 0), 0x2345)
        XCTAssertEqual(readLE16(bytes, 2), 0x8888)
        XCTAssertEqual(readLE16(bytes, 4), 5)
        XCTAssertEqual(readLE16(bytes, 6), 7)
    }

    func testEncodeEmptyImageIsJustTheHeader() {
        let bytes = encodeAppIconImage(width: 0, height: 0, argbPixels: [])
        XCTAssertEqual(bytes.count, 8)
    }

    func testEncodeShortRunsAreLiteral() {
        // 3 identical pixels: a run of 3 is below the RLE threshold (4),
        // so each is written literally -- 3 raw 32-bit values, no marker.
        let pixel: UInt32 = 0x000000BB
        let bytes = encodeAppIconImage(width: 3, height: 1, argbPixels: [pixel, pixel, pixel])
        let payload = Array(bytes[8...])
        XCTAssertEqual(payload.count, 12) // 3 * 4 bytes, no RLE triplet
        XCTAssertEqual(readLE32(payload, 0), pixel)
        XCTAssertEqual(readLE32(payload, 4), pixel)
        XCTAssertEqual(readLE32(payload, 8), pixel)
    }

    func testEncodeLongRunUsesRleTriplet() {
        let pixel: UInt32 = 0xAABBCCDD
        let bytes = encodeAppIconImage(width: 5, height: 1, argbPixels: Array(repeating: pixel, count: 5))
        let payload = Array(bytes[8...])
        XCTAssertEqual(payload.count, 12) // marker + value + count, 3 * 4 bytes
        XCTAssertEqual(readLE32(payload, 0), 0x23456789)
        XCTAssertEqual(readLE32(payload, 4), pixel)
        XCTAssertEqual(readLE32(payload, 8), 5)
    }

    func testEncodeMixedRunsMatchHandTracedSequence() {
        // 1,1,1,1, 2,2, 3 -> RLE(1,4), literal 2, literal 2, literal 3.
        let pixels: [UInt32] = [1, 1, 1, 1, 2, 2, 3]
        let bytes = encodeAppIconImage(width: 7, height: 1, argbPixels: pixels)
        let payload = Array(bytes[8...])

        XCTAssertEqual(payload.count, 6 * 4) // 3 (RLE triplet) + 1 + 1 + 1 ints
        XCTAssertEqual(readLE32(payload, 0), 0x23456789)
        XCTAssertEqual(readLE32(payload, 4), 1)
        XCTAssertEqual(readLE32(payload, 8), 4)
        XCTAssertEqual(readLE32(payload, 12), 2)
        XCTAssertEqual(readLE32(payload, 16), 2)
        XCTAssertEqual(readLE32(payload, 20), 3)
    }
}
