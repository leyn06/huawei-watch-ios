// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Calls.java (upstream's own
// comment: "TODO: tests"). Test vectors below were built directly with
// HuaweiTLV.put(...), which is non-circular here since this file only
// tests the parse side, never a serializer.

import XCTest
@testable import AntipodeProtocol

final class CallsPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(CallsService.id, 0x04)
        XCTAssertEqual(AnswerCallResponse.commandId, 0x01)
    }

    func testParseReject() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x01))
        XCTAssertEqual(try AnswerCallResponse.parse(tlv), .callReject)
    }

    func testParseAccept() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x02))
        XCTAssertEqual(try AnswerCallResponse.parse(tlv), .callAccept)
    }

    func testParseUnknownForAnyOtherValue() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x99))
        XCTAssertEqual(try AnswerCallResponse.parse(tlv), .unknown)
    }

    func testParseThrowsOnMissingTag() {
        XCTAssertThrowsError(try AnswerCallResponse.parse(HuaweiTLV()))
    }
}
