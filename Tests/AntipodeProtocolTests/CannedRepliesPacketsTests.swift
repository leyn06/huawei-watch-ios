import XCTest
@testable import AntipodeProtocol

final class CannedRepliesPacketsTests: XCTestCase {
    func testCommandRequestSerializesQueryCode() throws {
        let tlv = CannedRepliesCommandRequest(code: .query).serialize()
        XCTAssertEqual(try tlv.int32(0x01), 7001)
    }

    func testCommandRequestSerializesConnectCode() throws {
        let tlv = CannedRepliesCommandRequest(code: .connect).serialize()
        XCTAssertEqual(try tlv.int32(0x01), 7003)
    }

    func testUpdateRequestSerializesCodeAndRepliesInOrder() throws {
        let tlv = CannedRepliesUpdateRequest(replies: ["OK", "Yes", "No"]).serialize()

        XCTAssertEqual(try tlv.int32(0x01), 7002)
        let repliesObject = try tlv.object(0x82)
        let entries = repliesObject.objects(0x83)
        XCTAssertEqual(entries.count, 3)
        XCTAssertEqual(try entries[0].string(0x04), "OK")
        XCTAssertEqual(try entries[1].string(0x04), "Yes")
        XCTAssertEqual(try entries[2].string(0x04), "No")
    }

    func testUpdateRequestRoundTripsThroughCannedRepliesMessage() throws {
        let serialized = CannedRepliesUpdateRequest(replies: ["Sure", "Later"]).serialize()
        let message = try CannedRepliesMessage(tlv: serialized)

        XCTAssertEqual(message.knownCode, .update)
        XCTAssertEqual(message.replies, ["Sure", "Later"])
    }

    func testMessageParsesQueryResponseReplies() throws {
        let repliesObject = HuaweiTLV()
            .put(0x83, object: HuaweiTLV().put(0x04, "On my way"))
            .put(0x83, object: HuaweiTLV().put(0x04, "Call you back"))
        let tlv = HuaweiTLV()
            .put(0x01, CannedRepliesCommandCode.query.rawValue)
            .put(0x82, object: repliesObject)
        let message = try CannedRepliesMessage(tlv: tlv)

        XCTAssertEqual(message.knownCode, .query)
        XCTAssertEqual(message.replies, ["On my way", "Call you back"])
    }

    func testMessageWithoutRepliesObjectIsEmptyNotNil() throws {
        let tlv = HuaweiTLV().put(0x01, CannedRepliesCommandCode.connect.rawValue)
        let message = try CannedRepliesMessage(tlv: tlv)

        XCTAssertEqual(message.knownCode, .connect)
        XCTAssertEqual(message.replies, [])
    }

    func testMessageUnknownCodeIsKeptRawWithNilKnownCode() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(1))
        let message = try CannedRepliesMessage(tlv: tlv)

        XCTAssertEqual(message.code, 1)
        XCTAssertNil(message.knownCode)
    }

    func testServiceIdentifiersAreTheConfirmedStrings() {
        XCTAssertEqual(CannedRepliesP2PService.module, "hw.unitedevice.smsquick")
        XCTAssertEqual(CannedRepliesP2PService.package, "com.huawei.watch.home")
        XCTAssertEqual(
            CannedRepliesP2PService.fingerprint,
            "603AC6A57E2023E00C9C93BB539CA653DF3003EBA4E92EA1904BA4AAA5D938F0"
        )
    }
}
