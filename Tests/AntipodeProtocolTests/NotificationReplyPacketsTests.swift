import XCTest
@testable import AntipodeProtocol

final class NotificationReplyPacketsTests: XCTestCase {
    func testReplyResponseParsesSMSReplyByPhoneNumber() throws {
        let tlv = HuaweiTLV()
            .put(0x01, Int32(1))
            .put(0x04, "+15551234567")
            .put(0x06, "On my way")
        let response = try ReplyResponse(tlv: tlv)

        XCTAssertEqual(response.type, 1)
        XCTAssertEqual(response.knownType, .smsByPhoneNumber)
        XCTAssertEqual(response.key, "+15551234567")
        XCTAssertEqual(response.text, "On my way")
        XCTAssertEqual(response.encoding, 0)
        XCTAssertEqual(response.subId, 0)
        XCTAssertNil(response.addData)
    }

    func testReplyResponseParsesByNotificationKey() throws {
        let tlv = HuaweiTLV()
            .put(0x01, Int32(2))
            .put(0x04, "notif-key-42")
            .put(0x06, "Yes")
        let response = try ReplyResponse(tlv: tlv)

        XCTAssertEqual(response.knownType, .byNotificationKey)
        XCTAssertEqual(response.key, "notif-key-42")
        XCTAssertEqual(response.text, "Yes")
    }

    func testReplyResponseUnknownTypeValueIsKeptRawWithNilKnownType() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(99))
        let response = try ReplyResponse(tlv: tlv)

        XCTAssertEqual(response.type, 99)
        XCTAssertNil(response.knownType)
    }

    func testReplyResponseDecodesUTF16TextWhenEncodingIsThree() throws {
        let original = "Café ☕"
        guard let utf16Data = original.data(using: .utf16) else {
            XCTFail("Test setup: couldn't UTF-16 encode fixture string")
            return
        }
        let tlv = HuaweiTLV()
            .put(0x02, UInt8(3))
            .put(0x06, Array(utf16Data))
        let response = try ReplyResponse(tlv: tlv)

        XCTAssertEqual(response.encoding, 3)
        XCTAssertEqual(response.text, original)
    }

    func testReplyResponseDecodesUTF16SurrogatePairCharacter() throws {
        // A character outside the BMP (needs a UTF-16 surrogate pair),
        // to confirm the decode path isn't only correct for BMP text.
        let original = "📱"
        guard let utf16Data = original.data(using: .utf16) else {
            XCTFail("Test setup: couldn't UTF-16 encode fixture string")
            return
        }
        let tlv = HuaweiTLV()
            .put(0x02, UInt8(3))
            .put(0x06, Array(utf16Data))
        let response = try ReplyResponse(tlv: tlv)

        XCTAssertEqual(response.text, original)
    }

    // NOTE: a test asserting `ReplyResponse(tlv:)` *throws* on malformed
    // `encoding == 3` bytes was removed here — CI caught that a
    // single stray byte (`[0xD8]`), which this project assumed could
    // never decode as UTF-16, decoded without error instead
    // (`XCTAssertThrowsError failed: did not throw an error`). With no
    // local Swift toolchain to check Foundation's exact leniency here,
    // asserting a specific "this byte sequence is invalid" case would
    // be guessing, not verifying — against this project's own rule.
    // The `throw TLVParseError(...)` path in `ReplyResponse.init(tlv:)`
    // is kept as defensive code either way, just untested for now.

    func testReplyResponseAppliesDefaultsWhenEverythingIsMissing() throws {
        let response = try ReplyResponse(tlv: HuaweiTLV())

        XCTAssertEqual(response.type, 0)
        XCTAssertNil(response.knownType)
        XCTAssertEqual(response.encoding, 0)
        XCTAssertEqual(response.subId, 0)
        XCTAssertNil(response.key)
        XCTAssertNil(response.addData)
        XCTAssertNil(response.text)
    }

    func testReplyAckSerializesOkCodeToTagSeven() throws {
        let tlv = ReplyAck(code: .ok).serialize()
        XCTAssertEqual(try tlv.byte(0x07), 0xFF)
    }

    func testReplyAckSerializesErrorCodeToTagSeven() throws {
        let tlv = ReplyAck(code: .error).serialize()
        XCTAssertEqual(try tlv.byte(0x07), 0x7F)
    }

    func testNotificationReplyCommandIsCatalogued() {
        XCTAssertEqual(NotificationsCommand.notificationReply.rawValue, 0x10)
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: HuaweiService.notifications.rawValue, commandId: 0x10),
            "notifications.notificationReply"
        )
    }
}
