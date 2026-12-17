// Antipode — an independent iOS client for Huawei wearables
//
// A fifth concrete P2P sub-service (see P2PPackets.swift for the
// shared outer envelope): two-way calendar sync, phone <-> watch.
// Unlike the JSON-only AppIcon service or the TLV-only Contacts/Track
// services, Calendar mixes three distinct encodings in one sub-service:
//
// 1. Outgoing acks/commands (phone -> watch): a hand-rolled 4-byte
//    array, NOT built with `HuaweiTLV` — upstream's own comment on
//    `sendCalendarCmd` says so explicitly ("basically this is TLV with
//    one tag 0x1, but I have no reasons to create additional classes
//    for this").
// 2. Incoming requests (watch -> phone): a leading command-id byte
//    followed by a real `HuaweiTLV` body — two different shapes
//    depending on that leading byte.
// 3. The actual calendar data: JSON, wrapped in a length-prefixed
//    binary framing, sent over the same separate `FileUpload` channel
//    (service `0x28` -- not `0x08`, which is `Alarms`' id; confirmed
//    by reading `SendFileUploadInfo.java` directly, see RESEARCH.md's
//    2026-12-17 correction) that `ContactsP2PPackets.swift` uses for
//    contact records. `FileUpload`'s handshake-level request/response
//    types are already ported, in `FileUploadPackets.swift`, and the
//    order those messages go back and forth in is ported in
//    `FileUploadSequence.swift`; this file isn't wired to call either
//    one yet (a live-orchestration gap, not a missing port) -- only
//    the raw chunk-transfer step itself (`FileNextChunkSend`) remains
//    genuinely unported anywhere.
//
// Scope note, same reasoning as AppIconP2PPackets.swift and
// ContactsP2PPackets.swift: this ports the wire shapes and the pure
// data-transformation logic (the event JSON schema, the truncation
// helper, the chunking/versioning arithmetic, the file framing), not
// the Android glue upstream wraps around it. Specifically excluded:
// reading the live device calendar (`CalendarManager`/`CalendarEvent`
// — this project's nearest equivalent would be a separate EventKit
// integration, not a protocol detail), the full-vs-incremental-sync
// decision that diffs against a previous sync's event list
// (`lastCalendarEvents`, session state with nowhere to live until a
// real sync orchestrator exists — same reasoning as `BondRequest`'s
// `secretKey` discussion in RESEARCH.md), the periodic re-sync
// scheduling (`Handler`/`Looper`), the file-upload callback/busy-state
// wiring, and the `PREF_SYNC_CALENDAR` shared-preference gate (a
// device-specific app setting, not part of the wire protocol).
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PCalendarService.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// None of this is confirmed against a live capture; see RESEARCH.md.

import Foundation

// MARK: - Service identity

/// `getPackage()`/`getFingerprint()` branch on a device capability,
/// `supportsExternalCalendarService()` — confirmed unresolved for the
/// Watch Fit 4, same caveat as `supportsTrack()` in
/// `TrackP2PPackets.swift`. Modeled as functions rather than
/// constants so a caller supplies that capability bit explicitly
/// rather than this project guessing a default.
public enum CalendarP2PService {
    public static let module = "hw.unitedevice.calendarapp"

    public static func package(supportsExternalCalendarService: Bool) -> String {
        supportsExternalCalendarService ? "com.huawei.ohos.calendar" : "in.huawei.calendar"
    }

    public static func fingerprint(supportsExternalCalendarService: Bool) -> String {
        supportsExternalCalendarService
            ? "com.huawei.ohos.calendar_BCgpfcWNSKWgvxsSILxooQZyAmKYsFQnMTibnfrKQqK9M0ABtXH+GbsOscsnVvVc5qIDiFEyEOYMSF7gJ7Vb5Mc="
            : "SystemApp"
    }
}

// MARK: - Outgoing command framing (phone -> watch)

/// Upstream's `sendCalendarCmd`: NOT built with `HuaweiTLV` — a raw
/// 4-byte array `[command, 0x01, 0x01, commandData]`. Byte 0 is the
/// outer command id; bytes 1-3 are a hand-written tag-`0x01`/
/// length-`1`/value TLV field holding `commandData`, per upstream's
/// own comment calling this out. Transcribed as the literal four
/// bytes upstream actually sends, not "cleaned up" into a real
/// `HuaweiTLV.put(0x01, commandData)` call. (Upstream also gates
/// sending this behind a `sendPing`/`0xca`-ack handshake before
/// `sendCommand` — that's generic P2P session orchestration shared by
/// every sub-service, not specific to Calendar, and isn't wired up
/// anywhere in this project yet; see `P2PPackets.swift`.)
public struct CalendarCommandRequest: Equatable {
    public var command: UInt8
    public var commandData: UInt8

    public init(command: UInt8, commandData: UInt8) {
        self.command = command
        self.commandData = commandData
    }

    public func serialize() -> [UInt8] {
        [command, 0x01, 0x01, commandData]
    }
}

/// The `command`/`commandData` pairs upstream actually sends, as named
/// constants. These byte values share no relationship with the
/// incoming `commandId` values below (`1`/`3`) — the two directions
/// use entirely separate numbering.
public enum CalendarCommand {
    /// `sendCalendarCmd(0x02, 0x01)` — upstream's own comment: "download
    /// calendar request, but it does not work on my device". Kept
    /// verbatim rather than silently dropped, including that this path
    /// is confirmed non-functional by upstream's own author.
    public static let downloadCalendarRequest = CalendarCommandRequest(command: 0x02, commandData: 0x01)
    /// `sendCalendarCmd(0x01, 0x01)` — the periodic/initial sync-upload
    /// trigger (`startSynchronization`/`syncCallback`).
    public static let syncUploadRequest = CalendarCommandRequest(command: 0x01, commandData: 0x01)
    /// `sendCalendarCmd(0x01, 0x03)` — sent back when the watch's own
    /// sync request had `operateMode == 3`.
    public static let syncAcknowledged = CalendarCommandRequest(command: 0x01, commandData: 0x03)
    /// `sendCalendarCmd(0x01, 0x04)` — "No sync required".
    public static let noSyncRequired = CalendarCommandRequest(command: 0x01, commandData: 0x04)
    /// `sendCalendarCmd(0x01, 0x06)` — "no permissions". Upstream's own
    /// call site is commented out behind a `// TODO:`; never actually
    /// sent today. Kept here only as a documented, currently-unused
    /// constant, matching upstream's own dead code rather than
    /// omitting it.
    public static let noPermissions = CalendarCommandRequest(command: 0x01, commandData: 0x06)
    /// `sendCalendarCmd(0x01, 0x07)` — sent whenever the device-specific
    /// "sync calendar" preference is off (`PREF_SYNC_CALENDAR`, not
    /// modeled in this project — host-app settings territory).
    public static let syncDisabled = CalendarCommandRequest(command: 0x01, commandData: 0x07)
}

// MARK: - Incoming requests (watch -> phone)

/// `commandId` `1`: the watch asking the phone to (re)sync its
/// calendar. Every field upstream guards with its own `tlv.contains()`
/// check before reading, never throwing when absent — matched exactly
/// here. `days` is the one exception: upstream initializes its local
/// variable to `7` *before* the presence check, so an absent tag
/// `0x05` means "default to a week", not "unknown" — modeled as a
/// non-optional `Int` with that same default rather than `Int?`.
public struct CalendarSyncRequest: Equatable {
    public var operateMode: UInt8?
    public var majorVersion: String?
    public var minorVersion: Int16?
    public var scheduleCount: Int16?
    public var days: Int

    /// Upstream's own `.trim()` strips any char `<= U+0020`; this uses
    /// `.whitespacesAndNewlines` as the closest built-in approximation,
    /// same choice already made in `ContactsP2PPackets.swift`, rather
    /// than reimplementing Java's exact predicate for a field that's
    /// expected to just be a plain device-id string anyway.
    public init(tlv: HuaweiTLV) throws {
        operateMode = tlv.contains(0x01) ? try tlv.byte(0x01) : nil
        majorVersion = tlv.contains(0x02)
            ? try tlv.string(0x02).trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        minorVersion = tlv.contains(0x03) ? try tlv.int16(0x03) : nil
        scheduleCount = tlv.contains(0x04) ? try tlv.int16(0x04) : nil
        days = tlv.contains(0x05) ? try tlv.asInteger(0x05) : 7
    }
}

/// The two values upstream's own comment documents for tag `0x05` of
/// `CalendarAlertActionReport` — the watch's quick-action buttons on a
/// calendar-reminder notification.
public enum CalendarAlertAction: UInt8, Equatable {
    case snoozed = 0
    case closed = 2
}

/// `commandId` `3`: the watch reporting that one of the quick-action
/// buttons on a calendar-reminder notification was pressed. Upstream
/// never actually acts on this today (its own comment: no
/// `CALENDAR_WRITE` permission handling exists yet) — it's only ever
/// logged. Ported here as a plain parsed shape with nowhere (yet) to
/// deliver it to, same as upstream.
public struct CalendarAlertActionReport: Equatable {
    public var eventId: String?
    public var calendarId: String?
    public var accountName: String?
    public var accountType: String?
    /// The raw byte, kept even when it doesn't match either known
    /// `CalendarAlertAction` case — upstream just logs whatever byte it
    /// gets without validating it, so this doesn't drop an unrecognized
    /// value, unlike silently mapping it to `nil`. Use `knownState` for
    /// the decoded case.
    public var state: UInt8?
    public var eventUuid: String?

    /// Android's own `CalendarContract.CalendarAlerts` has a third
    /// state, `STATE_FIRED = 1`, between `snoozed`/`closed` — upstream's
    /// comment confirms the watch's quick actions only ever send those
    /// two, never `STATE_FIRED`, which is why `CalendarAlertAction`
    /// above has no case for it.
    public var knownState: CalendarAlertAction? {
        state.flatMap(CalendarAlertAction.init(rawValue:))
    }

    public init(tlv: HuaweiTLV) throws {
        eventId = tlv.contains(0x01) ? try tlv.string(0x01).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        calendarId = tlv.contains(0x02) ? try tlv.string(0x02).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        accountName = tlv.contains(0x03) ? try tlv.string(0x03).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        accountType = tlv.contains(0x04) ? try tlv.string(0x04).trimmingCharacters(in: .whitespacesAndNewlines) : nil
        state = tlv.contains(0x05) ? try tlv.byte(0x05) : nil
        eventUuid = tlv.contains(0x06) ? try tlv.string(0x06).trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }
}

/// Upstream's `handleData`: byte 0 of the sub-service payload is a
/// command id (`1` or `3` — unrelated to the outbound `CalendarCommand`
/// byte values above, the two directions use separate numbering), and
/// bytes `1...` are a `HuaweiTLV` body.
public enum CalendarIncomingMessage: Equatable {
    case syncRequest(CalendarSyncRequest)
    case alertAction(CalendarAlertActionReport)
}

/// Returns `nil` for any command id other than `1`/`3`, matching
/// upstream's "Unknown command" log-and-ignore rather than throwing.
/// Throws only on a genuinely empty payload — upstream's own
/// `data[0]` would crash with an unguarded array-index exception in
/// that case; this throws instead of trapping, the same deliberate
/// deviation this project already made for `ContactsP2PPackets.swift`'s
/// `contactSortLetter(for:)`.
public func parseCalendarMessage(_ data: [UInt8]) throws -> CalendarIncomingMessage? {
    guard let commandId = data.first else {
        throw TLVParseError("parseCalendarMessage: empty payload")
    }
    let tlv = try HuaweiTLV().parse(Array(data.dropFirst()))
    switch commandId {
    case 1:
        return .syncRequest(try CalendarSyncRequest(tlv: tlv))
    case 3:
        return .alertAction(try CalendarAlertActionReport(tlv: tlv))
    default:
        return nil
    }
}

// MARK: - The calendar-event JSON schema

/// Upstream's `OPERATION_ADD`/`OPERATION_DELETE`/`OPERATION_UPDATE`.
public enum CalendarEventOperation: Int, Equatable {
    case add = 1
    case delete = 2
    case update = 3
}

/// Upstream's `truncateToHexBytes`. Despite the name, this has nothing
/// to do with hex encoding — a misleading upstream name kept only in
/// this doc comment, not reused for the Swift function below. The real
/// behavior also looks like a genuine upstream bug: given a byte
/// budget `maxBytes`, it does **not** keep the first `maxBytes` UTF-8
/// bytes of the string. It instead computes
/// `len = ceil(maxBytes / 2.0) + 1` and decodes only the **first
/// `len - 3` bytes** of the already-UTF-8-encoded string — e.g. for
/// `maxBytes == 64` (the most common call site below), it keeps only
/// the first 30 bytes, well under half the stated budget. `"..."` is
/// always appended whenever truncation happens at all. Transcribed
/// exactly — including the apparent off-by-half bug — rather than
/// "fixed" to actually honor `maxBytes`; this project doesn't invent
/// corrected upstream behavior, see this file's header.
///
/// The byte window can end mid-way through a multi-byte UTF-8
/// character; Java's `CodingErrorAction.IGNORE` silently drops that
/// incomplete trailing sequence rather than producing replacement
/// characters. Since every string reaching this function already began
/// life as a valid Swift `String` (never arbitrary malformed bytes),
/// the only way this ever drops anything in practice is exactly that
/// boundary case — which `decodeDroppingIncompleteTrailingUTF8` below
/// reproduces.
public func truncateCalendarStringField(_ string: String?, maxBytes: Int) -> String {
    guard let string = string else { return "" }
    let bytes = Array(string.utf8)
    guard bytes.count > maxBytes else { return string }
    let len = Int((Double(maxBytes) / 2.0).rounded(.up)) + 1
    let keep = max(0, len - 3)
    return decodeDroppingIncompleteTrailingUTF8(Array(bytes.prefix(keep))) + "..."
}

/// Decodes `bytes` as UTF-8, silently dropping a multi-byte sequence
/// left incomplete at the end: backs off one byte at a time from the
/// end until the remaining prefix is valid UTF-8 (strict — no
/// replacement characters inserted, matching Java's `IGNORE` dropping
/// the bad tail rather than substituting for it). This function is
/// only ever handed a prefix of an already-valid UTF-8 string here, so
/// the only possible invalidity is a multi-byte sequence truncated at
/// the very end by the `keep` cut above; backing off from the end
/// finds exactly that boundary.
func decodeDroppingIncompleteTrailingUTF8(_ bytes: [UInt8]) -> String {
    var candidate = bytes
    while !candidate.isEmpty {
        if let decoded = String(bytes: candidate, encoding: .utf8) {
            return decoded
        }
        candidate.removeLast()
    }
    return ""
}

/// Upstream's `DateTimeUtils.utcDateTimeToLocal`, used only for
/// all-day events. Android stores an all-day event's `begin`/`end` as
/// a UTC-midnight instant; the watch instead wants that same
/// wall-clock date (year/month/day, always midnight for an all-day
/// event) *relabeled* as if it were already in the device's local time
/// zone — this is a calendar-field transplant, not a real UTC-to-local
/// conversion, and it produces a different instant whenever the local
/// zone isn't UTC. Non-all-day events skip this entirely and send
/// their real timestamps as-is. Millisecond precision isn't carried
/// through here (unlike upstream's own `Calendar`-field copy) since an
/// all-day instant is always exact-midnight in practice.
public func calendarAllDayUTCInstantToLocal(_ utcTimestampMillis: Int64) -> Int64 {
    let utcDate = Date(timeIntervalSince1970: Double(utcTimestampMillis) / 1000.0)
    var utcCalendar = Calendar(identifier: .gregorian)
    utcCalendar.timeZone = TimeZone(identifier: "UTC") ?? .current
    let components = utcCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: utcDate)

    var localCalendar = Calendar(identifier: .gregorian)
    localCalendar.timeZone = .current
    guard let localDate = localCalendar.date(from: components) else {
        return utcTimestampMillis
    }
    return Int64((localDate.timeIntervalSince1970 * 1000).rounded())
}

/// Upstream's `calendarEventToJson`/`calendarDeletedEventToJson`
/// combined into one JSON-shaped type. Field order matches upstream's
/// `Gson` object exactly, including the oddly-cased
/// `calendar_displayName` key (not `calendar_display_name`).
public struct CalendarSyncEvent: Codable, Equatable {
    public var accountName: String
    public var accountType: String
    public var allDay: Int
    public var calendarColor: Int
    public var calendarDisplayName: String
    public var calendarId: String
    public var eventDescription: String
    public var dtend: Int64
    public var dtstart: Int64
    public var eventId: String
    public var eventLocation: String
    public var eventUuid: String
    public var hasAlarm: Int
    public var minutes: String
    public var operation: Int
    public var rrule: String
    public var state: Int
    public var title: String

    enum CodingKeys: String, CodingKey {
        case accountName = "account_name"
        case accountType = "account_type"
        case allDay = "all_day"
        case calendarColor = "calendar_color"
        case calendarDisplayName = "calendar_displayName"
        case calendarId = "calendar_id"
        case eventDescription = "description"
        case dtend
        case dtstart
        case eventId = "event_id"
        case eventLocation = "event_location"
        case eventUuid = "event_uuid"
        case hasAlarm = "has_alarm"
        case minutes
        case operation
        case rrule
        case state
        case title
    }

    /// Upstream's `prepareEventUUID`: `"\(id)_\(begin)"`.
    public static func eventUUID(id: Int64, begin: Int64) -> String {
        "\(id)_\(begin)"
    }

    /// Upstream's `calendarEventToJson`. `operation` is `.add` for a
    /// full-sync event and `.update` for a changed one on an
    /// incremental sync (the caller's own diff decides which) —
    /// `.delete` isn't valid here, use `forDeletion(id:begin:)` instead,
    /// matching upstream's separate `calendarDeletedEventToJson`.
    ///
    /// `state` is hardcoded to `-1` regardless of `operation`, exactly
    /// as upstream does: its own `// TODO: Retrieve from
    /// CalendarContract.CalendarAlerts` comment confirms this field is
    /// never actually populated with the real alert state from
    /// `CalendarAlertActionReport` above, despite that data existing.
    /// This project reports that gap rather than quietly closing it by
    /// wiring the two together — upstream itself doesn't.
    public static func forUpsert(
        operation: CalendarEventOperation,
        id: Int64,
        begin: Int64,
        end: Int64,
        isAllDay: Bool,
        reminderAbsoluteTimestampsMs: [Int64],
        accountName: String?,
        accountType: String?,
        calendarColor: Int,
        calendarDisplayName: String?,
        calendarId: String?,
        eventDescription: String?,
        location: String?,
        rrule: String?,
        title: String?
    ) -> CalendarSyncEvent {
        let (startDate, endDate): (Int64, Int64)
        if isAllDay {
            startDate = calendarAllDayUTCInstantToLocal(begin)
            endDate = calendarAllDayUTCInstantToLocal(end)
        } else {
            startDate = begin
            endDate = end
        }

        // Upstream's StringBuilder loop appends a trailing comma after
        // *every* reminder, including the last one — "15,30," not
        // "15,30" for two reminders. Transcribed exactly: this is not
        // cleaned up to drop the final comma.
        var minutes = ""
        for reminderTs in reminderAbsoluteTimestampsMs {
            minutes += "\((begin - reminderTs) / 60 / 1000),"
        }

        return CalendarSyncEvent(
            accountName: truncateCalendarStringField(accountName, maxBytes: 64),
            accountType: truncateCalendarStringField(accountType, maxBytes: 64),
            allDay: isAllDay ? 1 : 0,
            calendarColor: calendarColor,
            calendarDisplayName: truncateCalendarStringField(calendarDisplayName, maxBytes: 64),
            calendarId: calendarId ?? "0",
            eventDescription: truncateCalendarStringField(eventDescription, maxBytes: 512),
            dtend: endDate,
            dtstart: startDate,
            eventId: String(id),
            eventLocation: truncateCalendarStringField(location, maxBytes: 256),
            eventUuid: eventUUID(id: id, begin: begin),
            hasAlarm: minutes.isEmpty ? 0 : 1,
            minutes: minutes,
            operation: operation.rawValue,
            rrule: rrule ?? "",
            state: -1,
            title: truncateCalendarStringField(title, maxBytes: 500)
        )
    }

    /// Upstream's `calendarDeletedEventToJson`: every field other than
    /// `event_id`/`event_uuid`/`operation` is zeroed or emptied, and
    /// `state` is `0` here — not the `-1` `forUpsert` always sends.
    public static func forDeletion(id: Int64, begin: Int64) -> CalendarSyncEvent {
        CalendarSyncEvent(
            accountName: "",
            accountType: "",
            allDay: 0,
            calendarColor: 0,
            calendarDisplayName: "",
            calendarId: "",
            eventDescription: "",
            dtend: 0,
            dtstart: 0,
            eventId: String(id),
            eventLocation: "",
            eventUuid: eventUUID(id: id, begin: begin),
            hasAlarm: 0,
            minutes: "",
            operation: CalendarEventOperation.delete.rawValue,
            rrule: "",
            state: 0,
            title: ""
        )
    }
}

// MARK: - File content: chunking, versioning, and binary framing

/// One JSON object sent as part of the calendar sync file's content —
/// upstream builds one of these per chunk of up to 10 events, or
/// exactly one (carrying an empty `scheduleList`) when there's nothing
/// to sync at all. Field order matches upstream's `Gson` object
/// exactly (`major`, `minor`, `scheduleList`).
public struct CalendarSyncFileChunk: Codable, Equatable {
    public var major: String
    public var minor: Int
    public var scheduleList: [CalendarSyncEvent]

    public init(major: String, minor: Int, scheduleList: [CalendarSyncEvent]) {
        self.major = major
        self.minor = minor
        self.scheduleList = scheduleList
    }
}

private func chunked<T>(_ array: [T], size: Int) -> [[T]] {
    guard size > 0, !array.isEmpty else { return [] }
    return stride(from: 0, to: array.count, by: size).map {
        Array(array[$0..<Swift.min($0 + size, array.count)])
    }
}

/// Upstream's `getCalendarFileContent`/`getEmptyCalendarFileContent`
/// combined: splits `events` into chunks of 10 and computes each
/// chunk's `minor` value.
///
/// A real, confirmed asymmetry worth flagging rather than smoothing
/// over: when `events` is non-empty, the `minorVersion` this function
/// is given is **not used at all** for the per-chunk `minor` field —
/// upstream's own `getCalendarFileContent` never reads its own
/// `minorVersion` parameter in that branch. Instead each chunk's
/// `minor` is a running, index-weighted count:
/// `minor_i = minor_(i-1) + (chunk_i.count * (i + 1))` — a 1-based
/// weight, not a simple cumulative event count. For example, three
/// 10-event chunks produce minors 10, 30 (10 + 10*2), and 60
/// (30 + 10*3), not 10/20/30. Only when `events` is empty does the
/// caller-supplied `minorVersion` get sent verbatim, as the lone
/// chunk's `minor` value. Transcribed exactly: this looks like an
/// upstream bug (the two branches disagree about what "minor" even
/// means), not a deliberate versioning scheme, but this project
/// doesn't invent a corrected version.
public func calendarSyncFileChunks(
    events: [CalendarSyncEvent],
    majorVersion: String,
    minorVersion: Int
) -> [CalendarSyncFileChunk] {
    guard !events.isEmpty else {
        return [CalendarSyncFileChunk(major: majorVersion, minor: minorVersion, scheduleList: [])]
    }
    var minor = 0
    var chunks: [CalendarSyncFileChunk] = []
    for (index, group) in chunked(events, size: 10).enumerated() {
        minor += group.count * (index + 1)
        chunks.append(CalendarSyncFileChunk(major: majorVersion, minor: minor, scheduleList: group))
    }
    return chunks
}

/// Upstream's final byte layout, shared by both the chunked and
/// single-empty-chunk cases: a 4-byte big-endian sync flag (`0` = full
/// sync, `1` = incremental — upstream's own comment, these two states
/// are never named constants), then for each chunk, its UTF-8 JSON
/// byte length (4-byte big-endian) followed by the JSON bytes
/// themselves. The same length-prefixed-chunk shape
/// `ContactsP2PPackets.swift`'s file-upload framing uses, but with a
/// leading 4-byte flag here instead of that file's single leading
/// sync-flag byte.
public func calendarSyncFileContent(chunks: [CalendarSyncFileChunk], fullSync: Bool) throws -> [UInt8] {
    var bytes: [UInt8] = []
    var flag = UInt32(fullSync ? 0 : 1).bigEndian
    withUnsafeBytes(of: &flag) { bytes.append(contentsOf: $0) }
    let encoder = JSONEncoder()
    for chunk in chunks {
        let json = try encoder.encode(chunk)
        var length = UInt32(json.count).bigEndian
        withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: json)
    }
    return bytes
}

/// Upstream's `FileUpload` metadata for the calendar sync file itself
/// (service `0x28`, not `0x08` -- see this file's header comment and
/// RESEARCH.md's 2026-12-17 correction; its handshake-level request/
/// response types are ported in `FileUploadPackets.swift`, same as
/// `ContactsP2PPackets.swift`'s file upload). Shares
/// the same `fileType = 7` value Contacts' file upload uses — apparently
/// a generic JSON-blob file type shared across P2P sub-services, not
/// unique to either. Unlike Contacts' fixed `"contacts.json"`, the
/// calendar file name is timestamped per upload
/// (`calendar_data_<epoch-millis>.json`); `fileName(uploadedAtEpochMillis:)`
/// takes the timestamp as a parameter rather than reading the wall
/// clock itself, so it stays a pure function. Upstream also falls back
/// to the device's Android ID (as a UTF-8 string) for `majorVersion`
/// when the caller passes none — a host-specific identifier this
/// project doesn't generate; callers here must always supply one.
public enum CalendarFileUpload {
    public static let fileType: UInt8 = 7

    public static func fileName(uploadedAtEpochMillis: Int64) -> String {
        "calendar_data_\(uploadedAtEpochMillis).json"
    }
}
