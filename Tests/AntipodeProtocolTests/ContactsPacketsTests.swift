// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below were computed independently
// with a small Python TLV encoder, not built from the same
// `HuaweiTLV.put(...)` calls under test — genuine byte-exact checks,
// not the implementation checking itself. No upstream JUnit test file
// exists for Contacts.java.

import XCTest
@testable import AntipodeProtocol

final class ContactsPacketsTests: XCTestCase {

    // MARK: - Service / command ids

    func testServiceAndCommandIds() {
        XCTAssertEqual(ContactsService.id, 0x03)
        XCTAssertEqual(ContactsSetRequest.commandId, 0x01)
        XCTAssertEqual(ContactsCountRequest.commandId, 0x02)
    }

    // MARK: - ContactsSetRequest

    func testContactsSetRequestEmptyContactsAndZeroMaxCount() {
        let hex = ContactsSetRequest.payload(contacts: [], maxCount: 0).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    func testContactsSetRequestOneContactPlusEmptySlotMatchesIndependentVector() {
        let contact = ContactsFileSourceContact(contactId: "ignored", name: "Ann", number: "123")
        let hex = ContactsSetRequest.payload(contacts: [contact], maxCount: 2)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "812082190301010403416e6e850f860d07064d6f62696c6508033132338203030102")
    }

    func testContactsSetRequestEmptySlotHasOnlyIndexTag() throws {
        let hex = ContactsSetRequest.payload(contacts: [], maxCount: 1).map { String(format: "%02x", $0) }.joined()
        // 81 03 82 01 03 -- outer(0x81) wraps one slot(0x82) whose only
        // content is tag 0x03 (index) = 0x01.
        XCTAssertEqual(hex, "81058203030101")
    }

    func testContactsSetRequestIndexesSlotsOneBased() throws {
        let tlv = try HuaweiTLV().parse(ContactsSetRequest.payload(contacts: [], maxCount: 3))
        let slots = try tlv.object(0x81).objects(0x82)
        XCTAssertEqual(slots.count, 3)
        XCTAssertEqual(try slots[0].byte(0x03), 1)
        XCTAssertEqual(try slots[1].byte(0x03), 2)
        XCTAssertEqual(try slots[2].byte(0x03), 3)
    }

    func testContactsSetRequestHardcodesMobileLabel() throws {
        let contact = ContactsFileSourceContact(contactId: "x", name: "Bo", number: "555")
        let tlv = try HuaweiTLV().parse(ContactsSetRequest.payload(contacts: [contact], maxCount: 1))
        let slot = try tlv.object(0x81).objects(0x82)[0]
        let phone = try slot.object(0x85).object(0x86)
        XCTAssertEqual(try phone.string(0x07), "Mobile")
        XCTAssertEqual(try phone.string(0x08), "555")
    }

    // MARK: - ContactsSetResponse

    func testContactsSetResponseTrueOnSuccess() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue)
        XCTAssertTrue(try ContactsSetResponse.parse(tlv))
    }

    func testContactsSetResponseFalseOnOtherCode() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, Int32(0x01))
        XCTAssertFalse(try ContactsSetResponse.parse(tlv))
    }

    func testContactsSetResponseMissingResultCodeThrows() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try ContactsSetResponse.parse(tlv))
    }

    // MARK: - ContactsCountRequest / ContactsCountResponse

    func testContactsCountRequestPayloadIsTwoTagOnlyEntries() {
        let hex = ContactsCountRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01000200")
    }

    func testContactsCountResponseParsesMaxCount() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(42))
        XCTAssertEqual(try ContactsCountResponse.parse(tlv), 42)
    }

    func testContactsCountResponseMissingTagThrows() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try ContactsCountResponse.parse(tlv))
    }
}
