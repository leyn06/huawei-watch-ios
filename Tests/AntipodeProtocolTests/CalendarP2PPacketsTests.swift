// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class CalendarP2PPacketsTests: XCTestCase {

    // MARK: - Service identity

    func testPackageAndFingerprintBranchOnExternalCalendarSupport() {
        XCTAssertEqual(CalendarP2PService.package(supportsExternalCalendarService: false), "in.huawei.calendar")
        XCTAssertEqual(CalendarP2PService.fingerprint(supportsExternalCalendarService: false), "SystemApp")
        XCTAssertEqual(CalendarP2PService.package(supportsExternalCalendarService: true), "com.huawei.ohos.calendar")
        XCTAssertTrue(CalendarP2PService.fingerprint(supportsExternalCalendarService: true).hasPrefix("com.huawei.ohos.calendar_"))
    }

    // MARK: - Outgoing command framing

    func testCommandRequestSerializesAsFourRawBytes() {
        XCTAssertEqual(CalendarCommandRequest(command: 0x01, commandData: 0x04).serialize(), [0x01, 0x01, 0x01, 0x04])
    }

    func testNamedCommandConstants() {
        XCTAssertEqual(CalendarCommand.downloadCalendarRequest.serialize(), [0x02, 0x01, 0x01, 0x01])
        XCTAssertEqual(CalendarCommand.syncUploadRequest.serialize(), [0x01, 0x01, 0x01, 0x01])
        XCTAssertEqual(CalendarCommand.syncAcknowledged.serialize(), [0x01, 0x01, 0x01, 0x03])
        XCTAssertEqual(CalendarCommand.noSyncRequired.serialize(), [0x01, 0x01, 0x01, 0x04])
        XCTAssertEqual(CalendarCommand.noPermissions.serialize(), [0x01, 0x01, 0x01, 0x06])
        XCTAssertEqual(CalendarCommand.syncDisabled.serialize(), [0x01, 0x01, 0x01, 0x07])
    }

    // MARK: - Incoming: commandId 1 (sync request)

    func testSyncRequestReadsAllPresentFields() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(2))
            .put(0x02, "device-123 ")
            .put(0x03, Int16(5))
            .put(0x04, Int16(20))
            .put(0x05, Int32(14))
        let request = try CalendarSyncRequest(tlv: tlv)
        XCTAssertEqual(request.operateMode, 2)
        XCTAssertEqual(request.majorVersion, "device-123")
        XCTAssertEqual(request.minorVersion, 5)
        XCTAssertEqual(request.scheduleCount, 20)
        XCTAssertEqual(request.days, 14)
    }

    func testSyncRequestDaysDefaultsToSevenWhenAbsent() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(1))
        let request = try CalendarSyncRequest(tlv: tlv)
        XCTAssertEqual(request.days, 7)
        XCTAssertNil(request.majorVersion)
        XCTAssertNil(request.minorVersion)
        XCTAssertNil(request.scheduleCount)
    }

    func testSyncRequestAllFieldsAbsent() throws {
        let tlv = HuaweiTLV()
        let request = try CalendarSyncRequest(tlv: tlv)
        XCTAssertNil(request.operateMode)
        XCTAssertEqual(request.days, 7)
    }

    // MARK: - Incoming: commandId 3 (alert quick-action)

    func testAlertActionReportReadsAllPresentFields() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "event-1 ")
            .put(0x02, "cal-1 ")
            .put(0x03, "acct ")
            .put(0x04, "type ")
            .put(0x05, UInt8(2))
            .put(0x06, "uuid-1 ")
        let report = try CalendarAlertActionReport(tlv: tlv)
        XCTAssertEqual(report.eventId, "event-1")
        XCTAssertEqual(report.calendarId, "cal-1")
        XCTAssertEqual(report.accountName, "acct")
        XCTAssertEqual(report.accountType, "type")
        XCTAssertEqual(report.state, 2)
        XCTAssertEqual(report.knownState, .closed)
        XCTAssertEqual(report.eventUuid, "uuid-1")
    }

    func testAlertActionKnownStateIsNilForUnrecognizedByte() throws {
        let tlv = HuaweiTLV().put(0x05, UInt8(1)) // STATE_FIRED: never sent by the watch per upstream's comment
        let report = try CalendarAlertActionReport(tlv: tlv)
        XCTAssertEqual(report.state, 1)
        XCTAssertNil(report.knownState)
    }

    func testAlertActionReportAllFieldsAbsent() throws {
        let report = try CalendarAlertActionReport(tlv: HuaweiTLV())
        XCTAssertNil(report.eventId)
        XCTAssertNil(report.state)
        XCTAssertNil(report.knownState)
    }

    // MARK: - Incoming message routing

    func testParseCalendarMessageRoutesCommandId1ToSyncRequest() throws {
        let tlvBytes = HuaweiTLV().put(0x01, UInt8(3)).serialize()
        let message = try parseCalendarMessage([1] + tlvBytes)
        guard case .syncRequest(let request) = message else {
            return XCTFail("expected .syncRequest")
        }
        XCTAssertEqual(request.operateMode, 3)
    }

    func testParseCalendarMessageRoutesCommandId3ToAlertAction() throws {
        let tlvBytes = HuaweiTLV().put(0x05, UInt8(0)).serialize()
        let message = try parseCalendarMessage([3] + tlvBytes)
        guard case .alertAction(let report) = message else {
            return XCTFail("expected .alertAction")
        }
        XCTAssertEqual(report.knownState, .snoozed)
    }

    func testParseCalendarMessageReturnsNilForUnknownCommandId() throws {
        let message = try parseCalendarMessage([99])
        XCTAssertNil(message)
    }

    func testParseCalendarMessageThrowsOnEmptyPayload() {
        XCTAssertThrowsError(try parseCalendarMessage([]))
    }

    // MARK: - truncateCalendarStringField: the off-by-half quirk

    func testShortStringIsNotTruncated() {
        XCTAssertEqual(truncateCalendarStringField("hello", maxBytes: 64), "hello")
    }

    func testNilStringBecomesEmptyString() {
        XCTAssertEqual(truncateCalendarStringField(nil, maxBytes: 64), "")
    }

    func testLongAsciiStringIsTruncatedToRoughlyHalfTheStatedBudget() {
        // 70 'a' bytes, budget 64: len = ceil(64/2)+1 = 33, keep = 33-3 = 30.
        let input = String(repeating: "a", count: 70)
        let result = truncateCalendarStringField(input, maxBytes: 64)
        XCTAssertEqual(result, String(repeating: "a", count: 30) + "...")
    }

    func testTruncationDropsAnIncompleteTrailingMultibyteCharacter() {
        // 29 ASCII bytes, then 'é' (2-byte UTF-8: 0xC3 0xA9), then enough
        // padding to push the whole string over the 64-byte budget. The
        // 30-byte truncation window (keep = ceil(64/2)+1-3 = 30) lands
        // exactly between the two bytes of 'é', so the whole character
        // must be dropped, not replaced or mangled.
        let input = String(repeating: "a", count: 29) + "é" + String(repeating: "b", count: 40)
        XCTAssertGreaterThan(Array(input.utf8).count, 64)
        let result = truncateCalendarStringField(input, maxBytes: 64)
        XCTAssertEqual(result, String(repeating: "a", count: 29) + "...")
    }

    func testDecodeDroppingIncompleteTrailingUTF8HandlesPlainAscii() {
        XCTAssertEqual(decodeDroppingIncompleteTrailingUTF8(Array("hello".utf8)), "hello")
    }

    func testDecodeDroppingIncompleteTrailingUTF8DropsTruncatedMultibyteTail() {
        let fullBytes = Array("café".utf8) // 'é' is 2 bytes: 0xC3 0xA9
        let truncated = Array(fullBytes.prefix(fullBytes.count - 1)) // cuts 'é' in half
        XCTAssertEqual(decodeDroppingIncompleteTrailingUTF8(truncated), "caf")
    }

    func testDecodeDroppingIncompleteTrailingUTF8OnEmptyInput() {
        XCTAssertEqual(decodeDroppingIncompleteTrailingUTF8([]), "")
    }

    // MARK: - calendarAllDayUTCInstantToLocal

    func testAllDayInstantRelabelsUTCWallClockFieldsAsLocal() {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC")!
        let utcMidnight = utcCalendar.date(from: DateComponents(year: 2026, month: 6, day: 15))!
        let utcMillis = Int64(utcMidnight.timeIntervalSince1970 * 1000)

        let resultMillis = calendarAllDayUTCInstantToLocal(utcMillis)

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = .current
        let resultDate = Date(timeIntervalSince1970: Double(resultMillis) / 1000.0)
        let resultComponents = localCalendar.dateComponents([.year, .month, .day], from: resultDate)
        // The same Y/M/D that the UTC instant carried, now read back as
        // local-time components — i.e. "June 15" stays "June 15" however
        // the local zone shifts the underlying instant.
        XCTAssertEqual(resultComponents.year, 2026)
        XCTAssertEqual(resultComponents.month, 6)
        XCTAssertEqual(resultComponents.day, 15)
    }

    // MARK: - CalendarSyncEvent: upsert

    func testForUpsertBuildsAddEventWithExpectedFields() {
        let event = CalendarSyncEvent.forUpsert(
            operation: .add,
            id: 42,
            begin: 1_000,
            end: 2_000,
            isAllDay: false,
            reminderAbsoluteTimestampsMs: [],
            accountName: "me@example.com",
            accountType: "com.google",
            calendarColor: 123,
            calendarDisplayName: "Work",
            calendarId: "7",
            eventDescription: "Standup",
            location: "Room 1",
            rrule: nil,
            title: "Daily sync"
        )
        XCTAssertEqual(event.operation, CalendarEventOperation.add.rawValue)
        XCTAssertEqual(event.eventId, "42")
        XCTAssertEqual(event.eventUuid, "42_1000")
        XCTAssertEqual(event.dtstart, 1_000)
        XCTAssertEqual(event.dtend, 2_000)
        XCTAssertEqual(event.allDay, 0)
        XCTAssertEqual(event.hasAlarm, 0)
        XCTAssertEqual(event.minutes, "")
        XCTAssertEqual(event.rrule, "")
        XCTAssertEqual(event.state, -1)
        XCTAssertEqual(event.calendarId, "7")
    }

    func testForUpsertCalendarIdDefaultsToZeroWhenNil() {
        let event = CalendarSyncEvent.forUpsert(
            operation: .update, id: 1, begin: 0, end: 0, isAllDay: false,
            reminderAbsoluteTimestampsMs: [], accountName: nil, accountType: nil,
            calendarColor: 0, calendarDisplayName: nil, calendarId: nil,
            eventDescription: nil, location: nil, rrule: nil, title: nil
        )
        XCTAssertEqual(event.calendarId, "0")
        XCTAssertEqual(event.accountName, "")
        XCTAssertEqual(event.operation, CalendarEventOperation.update.rawValue)
    }

    func testForUpsertMinutesHasTrailingCommaAfterEveryReminderIncludingLast() {
        // begin=3_600_000ms (1h); reminders at absolute ts 1_800_000 and
        // 600_000 -> (3_600_000-1_800_000)/60/1000=30 and
        // (3_600_000-600_000)/60/1000=50 minutes before start.
        let event = CalendarSyncEvent.forUpsert(
            operation: .add, id: 1, begin: 3_600_000, end: 3_600_000, isAllDay: false,
            reminderAbsoluteTimestampsMs: [1_800_000, 600_000],
            accountName: nil, accountType: nil, calendarColor: 0,
            calendarDisplayName: nil, calendarId: nil, eventDescription: nil,
            location: nil, rrule: nil, title: nil
        )
        XCTAssertEqual(event.minutes, "30,50,")
        XCTAssertEqual(event.hasAlarm, 1)
    }

    func testForUpsertAppliesAllDayRelabelingToDtstartDtend() {
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(identifier: "UTC")!
        let utcMidnight = utcCalendar.date(from: DateComponents(year: 2026, month: 1, day: 1))!
        let begin = Int64(utcMidnight.timeIntervalSince1970 * 1000)

        let event = CalendarSyncEvent.forUpsert(
            operation: .add, id: 1, begin: begin, end: begin, isAllDay: true,
            reminderAbsoluteTimestampsMs: [], accountName: nil, accountType: nil,
            calendarColor: 0, calendarDisplayName: nil, calendarId: nil,
            eventDescription: nil, location: nil, rrule: nil, title: nil
        )
        XCTAssertEqual(event.allDay, 1)
        XCTAssertEqual(event.dtstart, calendarAllDayUTCInstantToLocal(begin))
    }

    func testForUpsertTruncatesTitleAndDescriptionFields() {
        let longTitle = String(repeating: "t", count: 600)
        let event = CalendarSyncEvent.forUpsert(
            operation: .add, id: 1, begin: 0, end: 0, isAllDay: false,
            reminderAbsoluteTimestampsMs: [], accountName: nil, accountType: nil,
            calendarColor: 0, calendarDisplayName: nil, calendarId: nil,
            eventDescription: nil, location: nil, rrule: nil, title: longTitle
        )
        XCTAssertTrue(event.title.hasSuffix("..."))
        XCTAssertLessThan(event.title.utf8.count, longTitle.utf8.count)
    }

    // MARK: - CalendarSyncEvent: deletion

    func testForDeletionZeroesEverythingExceptIdUuidOperationAndState() {
        let event = CalendarSyncEvent.forDeletion(id: 99, begin: 123_456)
        XCTAssertEqual(event.eventId, "99")
        XCTAssertEqual(event.eventUuid, "99_123456")
        XCTAssertEqual(event.operation, CalendarEventOperation.delete.rawValue)
        XCTAssertEqual(event.state, 0)
        XCTAssertEqual(event.accountName, "")
        XCTAssertEqual(event.calendarId, "")
        XCTAssertEqual(event.dtstart, 0)
        XCTAssertEqual(event.dtend, 0)
        XCTAssertEqual(event.hasAlarm, 0)
        XCTAssertEqual(event.minutes, "")
        XCTAssertEqual(event.title, "")
    }

    // MARK: - JSON round-trip and exact key names

    func testCalendarSyncEventJsonUsesTheExactKeyNamesUpstreamSends() throws {
        let event = CalendarSyncEvent.forDeletion(id: 1, begin: 2)
        let json = try JSONEncoder().encode(event)
        let object = try JSONSerialization.jsonObject(with: json) as? [String: Any]
        let expectedKeys: Set<String> = [
            "account_name", "account_type", "all_day", "calendar_color",
            "calendar_displayName", "calendar_id", "description", "dtend",
            "dtstart", "event_id", "event_location", "event_uuid", "has_alarm",
            "minutes", "operation", "rrule", "state", "title",
        ]
        XCTAssertEqual(Set((object ?? [:]).keys), expectedKeys)
    }

    func testCalendarSyncEventRoundTripsThroughJson() throws {
        let event = CalendarSyncEvent.forUpsert(
            operation: .update, id: 5, begin: 10, end: 20, isAllDay: false,
            reminderAbsoluteTimestampsMs: [5], accountName: "a", accountType: "b",
            calendarColor: 1, calendarDisplayName: "c", calendarId: "d",
            eventDescription: "e", location: "f", rrule: "g", title: "h"
        )
        let json = try JSONEncoder().encode(event)
        let decoded = try JSONDecoder().decode(CalendarSyncEvent.self, from: json)
        XCTAssertEqual(decoded, event)
    }

    // MARK: - calendarSyncFileChunks: the minor-version arithmetic quirk

    func testEmptyEventsProducesOneChunkWithCallerSuppliedMinorVersion() {
        let chunks = calendarSyncFileChunks(events: [], majorVersion: "m", minorVersion: 7)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].minor, 7)
        XCTAssertTrue(chunks[0].scheduleList.isEmpty)
        XCTAssertEqual(chunks[0].major, "m")
    }

    func testNonEmptyEventsIgnoreCallerSuppliedMinorVersionEntirely() {
        let events = (0..<10).map { i in
            CalendarSyncEvent.forUpsert(
                operation: .add, id: Int64(i), begin: 0, end: 0, isAllDay: false,
                reminderAbsoluteTimestampsMs: [], accountName: nil, accountType: nil,
                calendarColor: 0, calendarDisplayName: nil, calendarId: nil,
                eventDescription: nil, location: nil, rrule: nil, title: nil
            )
        }
        // minorVersion: 999 is supplied but must never appear below.
        let chunks = calendarSyncFileChunks(events: events, majorVersion: "m", minorVersion: 999)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].minor, 10) // 10 events * weight 1
    }

    func testMultipleChunksUseIndexWeightedCumulativeMinor() {
        // 25 events -> chunks of 10, 10, 5. minors: 10*1=10, 10+10*2=30, 30+5*3=45.
        let events = (0..<25).map { i in
            CalendarSyncEvent.forUpsert(
                operation: .add, id: Int64(i), begin: 0, end: 0, isAllDay: false,
                reminderAbsoluteTimestampsMs: [], accountName: nil, accountType: nil,
                calendarColor: 0, calendarDisplayName: nil, calendarId: nil,
                eventDescription: nil, location: nil, rrule: nil, title: nil
            )
        }
        let chunks = calendarSyncFileChunks(events: events, majorVersion: "m", minorVersion: 0)
        XCTAssertEqual(chunks.map { $0.minor }, [10, 30, 45])
        XCTAssertEqual(chunks.map { $0.scheduleList.count }, [10, 10, 5])
    }

    // MARK: - calendarSyncFileContent: binary framing

    func testFileContentFramesSyncFlagAndLengthPrefixedChunks() throws {
        let chunk = CalendarSyncFileChunk(major: "m", minor: 1, scheduleList: [])
        let bytes = try calendarSyncFileContent(chunks: [chunk], fullSync: true)

        let flag = bytes[0..<4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(flag, 0)

        let jsonLength = bytes[4..<8].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        let jsonBytes = Array(bytes[8...])
        XCTAssertEqual(Int(jsonLength), jsonBytes.count)

        let decoded = try JSONDecoder().decode(CalendarSyncFileChunk.self, from: Data(jsonBytes))
        XCTAssertEqual(decoded, chunk)
    }

    func testFileContentIncrementalSyncFlagIsOne() throws {
        let bytes = try calendarSyncFileContent(chunks: [], fullSync: false)
        let flag = bytes[0..<4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        XCTAssertEqual(flag, 1)
        XCTAssertEqual(bytes.count, 4)
    }

    func testFileContentWithMultipleChunksConcatenatesEachLengthPrefixedBlock() throws {
        let chunks = [
            CalendarSyncFileChunk(major: "m", minor: 1, scheduleList: []),
            CalendarSyncFileChunk(major: "m", minor: 2, scheduleList: []),
        ]
        let bytes = try calendarSyncFileContent(chunks: chunks, fullSync: true)

        var offset = 4 // past the sync flag
        for chunk in chunks {
            let length = Int(bytes[offset..<offset + 4].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) })
            offset += 4
            let jsonBytes = Array(bytes[offset..<offset + length])
            let decoded = try JSONDecoder().decode(CalendarSyncFileChunk.self, from: Data(jsonBytes))
            XCTAssertEqual(decoded, chunk)
            offset += length
        }
        XCTAssertEqual(offset, bytes.count)
    }

    // MARK: - File upload metadata

    func testFileUploadFileTypeAndTimestampedFileName() {
        XCTAssertEqual(CalendarFileUpload.fileType, 7)
        XCTAssertEqual(CalendarFileUpload.fileName(uploadedAtEpochMillis: 1_700_000_000_000), "calendar_data_1700000000000.json")
    }
}
