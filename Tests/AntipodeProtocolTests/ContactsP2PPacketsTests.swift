// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class ContactsP2PPacketsTests: XCTestCase {
    // MARK: - TLV handshake

    func testSyncStartRequestSerializesBareByte() throws {
        let tlv = ContactsSyncStartRequest().serialize()
        XCTAssertEqual(try tlv.byte(0x01), 0x01)
    }

    func testSyncMessageParsesModeOneAsSyncRequest() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(1))
            .put(0x02, "  device-123  ")
            .put(0x03, UInt8(4))
            .put(0x04, UInt8(10))

        let message = try ContactsSyncMessage(tlv: tlv)
        XCTAssertEqual(message, .syncRequest(majorVersion: "device-123", minorVersion: 4, count: 10))
    }

    func testSyncMessageParsesModeTwoAsSyncRequestWithStatusCheck() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(2))
            .put(0x03, UInt8(1))

        let message = try ContactsSyncMessage(tlv: tlv)
        XCTAssertEqual(message, .syncRequestWithStatusCheck(majorVersion: nil, minorVersion: 1, count: nil))
    }

    func testSyncMessageParsesModeThreeAsSendResult() throws {
        let ok = try ContactsSyncMessage(tlv: HuaweiTLV().put(0x01, UInt8(3)).put(0x08, UInt8(0)))
        XCTAssertEqual(ok, .sendResult(status: 0))

        let missingStatus = try ContactsSyncMessage(tlv: HuaweiTLV().put(0x01, UInt8(3)))
        XCTAssertEqual(missingStatus, .sendResult(status: nil))
    }

    func testSyncMessageThrowsOnMissingOrUnknownOperateMode() {
        XCTAssertThrowsError(try ContactsSyncMessage(tlv: HuaweiTLV()))
        XCTAssertThrowsError(try ContactsSyncMessage(tlv: HuaweiTLV().put(0x01, UInt8(9))))
    }

    func testSyncStatusResponseSerializesModeAndStatus() throws {
        let tlv = ContactsSyncStatusResponse(status: .syncTurnedOff).serialize()
        XCTAssertEqual(try tlv.byte(0x01), 0x02)
        XCTAssertEqual(try tlv.byte(0x08), ContactsSyncStatus.syncTurnedOff.rawValue)
    }

    // MARK: - String helpers

    func testTruncateByJavaCharCountStopsAtByteBudget() {
        // All ASCII, 1 "byte" per char.
        XCTAssertEqual(truncateByJavaCharCount("abcdef", maxBytes: 3), "abc")
        XCTAssertEqual(truncateByJavaCharCount("ab", maxBytes: 10), "ab")
        XCTAssertEqual(truncateByJavaCharCount("", maxBytes: 5), "")
    }

    func testTruncateByJavaCharCountWeighsWiderCharactersMore() {
        // é (U+00E9) is in the 2-"byte" tier, so two of them cost 4,
        // leaving no room for a third within a 5-byte budget.
        XCTAssertEqual(truncateByJavaCharCount("ééé", maxBytes: 5), "éé")
    }

    func testContactSortLetterUppercasesAsciiLetters() throws {
        XCTAssertEqual(try contactSortLetter(for: "bob"), "B")
        XCTAssertEqual(try contactSortLetter(for: "Zoe"), "Z")
    }

    func testContactSortLetterFallsBackToHashForNonLetters() throws {
        XCTAssertEqual(try contactSortLetter(for: "123 Pizza"), "#")
        XCTAssertEqual(try contactSortLetter(for: "Émile"), "#")
    }

    func testContactSortLetterThrowsOnEmptyName() {
        XCTAssertThrowsError(try contactSortLetter(for: ""))
    }

    func testRemoveNonAsciiKeepsOnlyLettersAndDigits() {
        XCTAssertEqual(removeNonAscii("Jean-Paul, 2è!"), "JeanPaul2")
    }

    // MARK: - contacts.json chunking

    func testContactsFileChunksGroupsByLetterAndSortsLetters() {
        let contacts = [
            ContactsFileSourceContact(contactId: "1", name: "Bob", number: "111"),
            ContactsFileSourceContact(contactId: "2", name: "Alice", number: "222"),
            ContactsFileSourceContact(contactId: "3", name: "123 Pizza", number: "333"),
        ]

        let chunks = contactsFileChunks(contacts: contacts, majorVersion: "dev-1", minorVersion: 0)

        XCTAssertEqual(chunks.map(\.sortLetter), ["#", "A", "B"])
        XCTAssertEqual(chunks[0].contactsList.first?.name, "123 Pizza")
        XCTAssertEqual(chunks[1].contactsList.first?.name, "Alice")
        XCTAssertEqual(chunks[2].contactsList.first?.name, "Bob")
        for chunk in chunks {
            XCTAssertEqual(chunk.operation, 1)
            XCTAssertEqual(chunk.minor, 1) // minorVersion (0) + 1
            XCTAssertEqual(chunk.major, "dev-1")
        }
    }

    func testContactsFileChunksSplitsMoreThanTwentyPerLetter() {
        let contacts = (0..<25).map {
            ContactsFileSourceContact(contactId: "id\($0)", name: "Adam\($0)", number: "555")
        }

        let chunks = contactsFileChunks(contacts: contacts, majorVersion: "dev", minorVersion: 0)

        XCTAssertEqual(chunks.count, 2)
        XCTAssertEqual(chunks[0].contactsList.count, 20)
        XCTAssertEqual(chunks[1].contactsList.count, 5)
        XCTAssertTrue(chunks.allSatisfy { $0.sortLetter == "A" })
    }

    func testContactsFileEntryHasExactlyOneMobilePhone() {
        let chunks = contactsFileChunks(
            contacts: [ContactsFileSourceContact(contactId: "1", name: "Bob", number: "555-1234")],
            majorVersion: "dev",
            minorVersion: 0
        )

        let entry = chunks[0].contactsList[0]
        XCTAssertEqual(entry.phoneList, [ContactsFilePhoneEntry(label: "Mobile", number: "555-1234")])
        XCTAssertEqual(entry.uuid, "1")
        XCTAssertEqual(entry.sortKey, "Bob")
    }

    // MARK: - contacts.json binary framing

    func testUploadContentIsJustTwoZeroBytesWhenEmpty() throws {
        let bytes = try contactsFileUploadContent(chunks: [])
        XCTAssertEqual(bytes, [0x00, 0x00])
    }

    func testUploadContentLengthPrefixesEachChunk() throws {
        let chunks = contactsFileChunks(
            contacts: [ContactsFileSourceContact(contactId: "1", name: "Bob", number: "555")],
            majorVersion: "dev",
            minorVersion: 2
        )

        let bytes = try contactsFileUploadContent(chunks: chunks)

        // Leading sync-flag byte.
        XCTAssertEqual(bytes[0], 0x00)

        // Next 4 bytes: big-endian length of the JSON that follows.
        let length = (UInt32(bytes[1]) << 24) | (UInt32(bytes[2]) << 16) | (UInt32(bytes[3]) << 8) | UInt32(bytes[4])
        let jsonBytes = Array(bytes[5...])
        XCTAssertEqual(Int(length), jsonBytes.count)

        let decoded = try JSONDecoder().decode(ContactsFileChunk.self, from: Data(jsonBytes))
        XCTAssertEqual(decoded, chunks[0])
        XCTAssertEqual(decoded.minor, 3) // minorVersion (2) + 1
    }

    func testChunkJsonUsesTheExactKeyNamesUpstreamSends() throws {
        // Swift's synthesized Codable keys match the property names
        // verbatim, which were chosen to match Gson's output field for
        // field -- this guards against that silently drifting.
        let chunk = ContactsFileChunk(
            operation: 1,
            minor: 2,
            major: "dev",
            contactsList: [ContactsFileContactEntry(
                uuid: "u1", sortLetter: "A", name: "Alice",
                phoneList: [ContactsFilePhoneEntry(label: "Mobile", number: "555")],
                sortKey: "Alice"
            )],
            sortLetter: "A"
        )
        let json = String(data: try JSONEncoder().encode(chunk), encoding: .utf8)!

        for key in ["\"operation\"", "\"minor\"", "\"major\"", "\"contactsList\"", "\"sortLetter\"",
                    "\"uuid\"", "\"name\"", "\"phoneList\"", "\"sortKey\"", "\"label\"", "\"number\""] {
            XCTAssertTrue(json.contains(key), "missing JSON key \(key) in \(json)")
        }
    }

    func testUploadContentConcatenatesMultipleChunksBackToBack() throws {
        let contacts = (0..<25).map {
            ContactsFileSourceContact(contactId: "id\($0)", name: "Adam\($0)", number: "555")
        }
        let chunks = contactsFileChunks(contacts: contacts, majorVersion: "dev", minorVersion: 0)
        XCTAssertEqual(chunks.count, 2)

        let bytes = try contactsFileUploadContent(chunks: chunks)

        var offset = 1 // skip the leading sync-flag byte
        for expectedChunk in chunks {
            let length = (UInt32(bytes[offset]) << 24) | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8) | UInt32(bytes[offset + 3])
            offset += 4
            let jsonBytes = Array(bytes[offset..<(offset + Int(length))])
            offset += Int(length)
            let decoded = try JSONDecoder().decode(ContactsFileChunk.self, from: Data(jsonBytes))
            XCTAssertEqual(decoded, expectedChunk)
        }
        XCTAssertEqual(offset, bytes.count)
    }
}
