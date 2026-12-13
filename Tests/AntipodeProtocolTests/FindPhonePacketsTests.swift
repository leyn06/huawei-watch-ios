// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for FindPhone.java or
// DisconnectNotification.java.

import XCTest
@testable import AntipodeProtocol

final class FindPhonePacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(FindPhoneService.id, 0x0B)
        XCTAssertEqual(FindPhoneStopRequest.commandId, 0x02)
        XCTAssertEqual(DisconnectNotificationSettingRequest.commandId, 0x03)
    }

    func testFindPhoneResponseStartTrue() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0x01])
        let response = try FindPhoneResponse.parse(tlv)
        XCTAssertTrue(response.start)
    }

    func testFindPhoneResponseStartFalse() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0x00])
        let response = try FindPhoneResponse.parse(tlv)
        XCTAssertFalse(response.start)
    }

    func testFindPhoneResponseMissingTagDefaultsToStop() throws {
        // Confirmed from source: no tag 0x01 at all means "stop", not
        // a thrown MissingTagException.
        let tlv = try HuaweiTLV().parse([0x02, 0x00])
        let response = try FindPhoneResponse.parse(tlv)
        XCTAssertFalse(response.start)
    }

    func testFindPhoneStopRequestPayload() {
        // `(byte) 2` upstream: the 1-byte put(int, byte) overload.
        XCTAssertEqual(FindPhoneStopRequest.payload(), [0x01, 0x01, 0x02])
    }

    func testDisconnectNotificationSettingRequestPayload() {
        XCTAssertEqual(DisconnectNotificationSettingRequest.payload(enable: true), [0x01, 0x01, 0x01])
        XCTAssertEqual(DisconnectNotificationSettingRequest.payload(enable: false), [0x01, 0x01, 0x00])
    }
}
