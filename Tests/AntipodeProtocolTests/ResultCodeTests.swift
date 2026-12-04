// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class ResultCodeTests: XCTestCase {
    func testSuccessIsKnownSuccess() {
        XCTAssertTrue(HuaweiResultCode.success.isKnownSuccess)
    }

    func testWeatherAlternateSuccessIsKnownSuccess() {
        XCTAssertTrue(HuaweiResultCode.weatherAlternateSuccess.isKnownSuccess)
    }

    func testUnconfirmedCodeIsNotKnownSuccess() {
        // 0x186A4 -- observed live 2026-12-04 from a DeviceConfig/
        // batteryLevel response, but never confirmed as either success
        // or a specific error by any upstream source.
        let code = HuaweiResultCode(rawValue: 0x000186A4)
        XCTAssertFalse(code.isKnownSuccess)
    }

    func testReadReturnsNilWhenTagMissing() {
        let tlv = HuaweiTLV()
        XCTAssertNil(HuaweiResultCode.read(from: tlv))
    }

    func testReadParsesFourByteBigEndianValue() {
        let tlv = HuaweiTLV().put(0x7F, Int32(0x000186A0))
        let code = HuaweiResultCode.read(from: tlv)
        XCTAssertEqual(code, .success)
    }

    func testReadParsesRealCapturedBatteryLevelErrorCode() {
        // Live capture, 2026-12-04: `5A00090001087F04000186A47CDB`.
        let tlv = HuaweiTLV().put(0x7F, [0x00, 0x01, 0x86, 0xA4])
        let code = HuaweiResultCode.read(from: tlv)
        XCTAssertEqual(code?.rawValue, 0x000186A4)
        XCTAssertEqual(code?.isKnownSuccess, false)
    }
}
