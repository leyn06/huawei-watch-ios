// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below were computed independently
// with a small Python TLV encoder, not built from the same
// `HuaweiTLV.put(...)` calls under test. No upstream JUnit test file
// exists for AccountRelated.java.

import XCTest
@testable import AntipodeProtocol

final class AccountRelatedPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(AccountRelatedService.id, 0x1A)
        XCTAssertEqual(SendAccountToDeviceRequest.commandId, 0x01)
        XCTAssertEqual(SendExtendedAccountToDeviceRequest.commandId, 0x05)
        XCTAssertEqual(SendCountryCodeToDeviceRequest.commandId, 0x0A)
    }

    // MARK: - SendAccountToDeviceRequest

    func testSendAccountToDeviceNonEmptyAccount() {
        let hex = SendAccountToDeviceRequest.payload(account: "abc").map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0103616263")
    }

    func testSendAccountToDeviceEmptyAccountIsBareTag() {
        // Not an empty-string value, not a zero byte -- a bare tag
        // with zero-length value.
        let hex = SendAccountToDeviceRequest.payload(account: "").map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    // MARK: - SendExtendedAccountToDeviceRequest

    func testSendExtendedAccountToDeviceNonEmptyAccountWithOptimization() {
        let hex = SendExtendedAccountToDeviceRequest
            .payload(accountPairingOptimization: true, account: "abc")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0103616263030101")
    }

    func testSendExtendedAccountToDeviceEmptyAccountIsExplicitZeroByte() {
        // Contrast SendAccountToDeviceRequest's bare-tag empty case --
        // this is a genuine, confirmed asymmetry, not unified here.
        let hex = SendExtendedAccountToDeviceRequest
            .payload(accountPairingOptimization: false, account: "")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010100")
    }

    func testSendExtendedAccountToDeviceOmitsTag03WhenOptimizationFalse() throws {
        let tlv = try HuaweiTLV().parse(
            SendExtendedAccountToDeviceRequest.payload(accountPairingOptimization: false, account: "x")
        )
        XCTAssertFalse(tlv.contains(0x03))
    }

    // MARK: - SendCountryCodeToDeviceRequest

    func testSendCountryCodeToDeviceWithSiteId() {
        let hex = SendCountryCodeToDeviceRequest.payload(countryCode: "FR", siteId: 5)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01024652020105")
    }

    func testSendCountryCodeToDeviceWithoutSiteId() {
        let hex = SendCountryCodeToDeviceRequest.payload(countryCode: "FR")
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01024652")
    }
}
