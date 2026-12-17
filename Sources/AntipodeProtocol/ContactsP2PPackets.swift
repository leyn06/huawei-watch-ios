// Antipode — an independent iOS client for Huawei wearables
//
// One more concrete P2P sub-service (see P2PPackets.swift for the
// shared outer envelope this rides inside of): phone -> watch contacts
// sync. Unlike CannedRepliesPackets.swift (a small, fully TLV-based
// sub-service), this one is a hybrid:
//
// - A short TLV handshake, carried in the P2P envelope's own `sendData`
//   tag (`0x07`), negotiates *when* to sync and reports whether the
//   watch accepted what it was sent. Ported below as
//   `ContactsSyncStartRequest`/`ContactsSyncMessage`/
//   `ContactsSyncStatusResponse`.
// - The actual contact records never travel inside that TLV at all —
//   they go out over a completely separate file-upload channel. The
//   channel is `FileUpload` (service `0x28`, confirmed by reading
//   `SendFileUploadInfo.java`'s own `serviceId = FileUpload.id`/
//   `commandId = FileUpload.FileInfoSend.id` -- NOT service `0x08`,
//   which is `Alarms`' id and was this file's own earlier mistake; see
//   RESEARCH.md's 2026-12-17 correction). Its handshake-level request/
//   response types are already ported in `FileUploadPackets.swift`
//   (`FileInfoSendRequest`, etc.), and the order those messages go
//   back and forth in is ported in `FileUploadSequence.swift` -- this
//   file isn't wired to call either one yet, but that's a
//   live-orchestration gap (same category as every other not-yet-driven
//   sequence in this project), not a missing port. The one piece of
//   `FileUpload` genuinely unported anywhere is the raw chunk-transfer
//   step itself (`FileNextChunkSend`), flagged in
//   `FileUploadPackets.swift`'s own header. Below,
//   `contactsFileChunks`/`contactsFileUploadContent` model the JSON
//   payload's own small length-prefixed binary framing -- the content
//   carried once `FileUpload`'s handshake has finished, not a
//   duplicate of that handshake.
//
// This project has no contacts database of its own — that's host-app
// territory — so `ContactsFileSourceContact` models exactly the three
// `Contact` accessors upstream's own `prepareContact` reads
// (`getContactId()`/`getName()`/`getNumber()`), leaving the database
// layer itself out of scope (same reasoning as `FileDownload0APackets`
// taking already-decrypted bytes rather than owning decryption).
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PContactsService.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Module/package/fingerprint identifiers `HuaweiP2PContactsService`
/// registers itself under. Unlike `CannedRepliesP2PService`, upstream
/// doesn't override `getLocalFingerprint()`/`getPingPackage()`, so both
/// take `HuaweiBaseP2PService`'s own defaults — `"UniteDeviceManagement"`
/// and `"com.huawei.health"` respectively.
public enum ContactsP2PService {
    public static let module = "hw.unitedevice.contactsapp"
    public static let package = "in.huawei.contacts"
    public static let fingerprint = "SystemApp"
}

// MARK: - The TLV handshake (phone <-> watch, inside the P2P envelope)

/// Phone -> watch: `startSync()` upstream. A single bare byte, always
/// `0x01` — upstream has no other value for this tag, so this type
/// has no parameters.
public struct ContactsSyncStartRequest: Equatable {
    public init() {}

    public func serialize() -> HuaweiTLV {
        HuaweiTLV().put(0x01, UInt8(0x01))
    }
}

/// Watch -> phone: `handleData`'s three confirmed `operateMode` values
/// (tag `0x01`). Modeled as an enum, not one struct with every field
/// optional, since upstream itself branches on this byte before
/// reading anything else, and which other tags are even meaningful
/// depends on which case this is.
public enum ContactsSyncMessage: Equatable {
    /// `operateMode == 1`: the watch is asking the phone to push its
    /// contacts, unconditionally — no status round trip first.
    case syncRequest(majorVersion: String?, minorVersion: Int, count: Int?)
    /// `operateMode == 2`: the same three fields, but upstream answers
    /// with a `ContactsSyncStatusResponse` first and only pushes the
    /// file afterwards if that status came back `.ok`.
    case syncRequestWithStatusCheck(majorVersion: String?, minorVersion: Int, count: Int?)
    /// `operateMode == 3`: the watch reporting whether the contacts
    /// file it was just sent was accepted. Upstream logs an error for
    /// anything other than `0` but doesn't otherwise interpret the
    /// value, so this project doesn't either.
    case sendResult(status: Int?)

    /// Throws if tag `0x01` (operateMode) is absent, or if it holds a
    /// value other than `1`/`2`/`3`. Upstream is looser here —
    /// `getAsInteger(0x01, -1)` never throws on a missing tag, and an
    /// unrecognized value (including the `-1` default) just falls to
    /// `handleData`'s own `else { LOG.error(...) }` branch rather than
    /// aborting the parse. This initializer is stricter by design, same
    /// as this project's other TLV parsers: a missing/unknown
    /// operateMode becomes a thrown error for the caller to log,
    /// instead of silently producing a value. (An earlier draft of this
    /// doc comment described a `nil`-returning design that was never
    /// actually implemented — corrected here, 2026-12-17.)
    public init(tlv: HuaweiTLV) throws {
        guard tlv.contains(0x01) else {
            throw TLVParseError("ContactsSyncMessage: tag 0x01 (operateMode) is required")
        }
        let operateMode = try tlv.asInteger(0x01)
        switch operateMode {
        case 1, 2:
            // Upstream's own .trim() strips any char <= U+0020; this
            // uses .whitespacesAndNewlines as the closest built-in
            // approximation rather than reimplementing Java's exact
            // predicate for a field whose content is expected to be a
            // plain device-id string anyway.
            let majorVersion = tlv.contains(0x02)
                ? try tlv.string(0x02).trimmingCharacters(in: .whitespacesAndNewlines)
                : nil
            let minorVersion = tlv.contains(0x03) ? try tlv.asInteger(0x03) : 0
            let count: Int? = tlv.contains(0x04) ? try tlv.asInteger(0x04) : nil
            self = operateMode == 1
                ? .syncRequest(majorVersion: majorVersion, minorVersion: minorVersion, count: count)
                : .syncRequestWithStatusCheck(majorVersion: majorVersion, minorVersion: minorVersion, count: count)
        case 3:
            let status: Int? = tlv.contains(0x08) ? try tlv.asInteger(0x08) : nil
            self = .sendResult(status: status)
        default:
            throw TLVParseError("ContactsSyncMessage: unrecognized operateMode \(operateMode)")
        }
    }
}

/// Status codes `ContactsSyncStatusResponse` echoes back for
/// `operateMode == 2`, transcribed from upstream's own comment on the
/// `status` field: "0 - ok, 1 - no contacts, 2 - sync in progress, 3 -
/// sync turned off, 4 - no permissions, 5 - not supported". Upstream
/// itself only ever actually *sends* `.ok` or `.syncTurnedOff` (the
/// `status = 3` initializer, overwritten to `.ok` only when the phone
/// has at least one contact) — the other four values are documented
/// upstream but never produced by this particular code path.
public enum ContactsSyncStatus: UInt8, Equatable {
    case ok = 0
    case noContacts = 1
    case syncInProgress = 2
    case syncTurnedOff = 3
    case noPermissions = 4
    case notSupported = 5
}

/// Phone -> watch, answering `operateMode == 2`.
public struct ContactsSyncStatusResponse: Equatable {
    public var status: ContactsSyncStatus

    public init(status: ContactsSyncStatus) {
        self.status = status
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV().put(0x01, UInt8(0x02)).put(0x08, status.rawValue)
    }
}

// MARK: - contacts.json contents (uploaded via the FileUpload service, FileUploadPackets.swift)

/// Parameters `sendContactsFile` passes to `HuaweiUploadManager`'s file
/// upload, i.e. `FileInfoSendRequest.payload(fileName:fileSize:fileType:...)`
/// in `FileUploadPackets.swift` (service `0x28`) -- this file isn't wired
/// to call that yet (a live-orchestration gap, not a missing port).
public enum ContactsFileUpload {
    public static let fileType: UInt8 = 7
    public static let fileName = "contacts.json"
}

/// A contact as this project's caller supplies it. Mirrors exactly the
/// three `Contact` accessors upstream's own `prepareContact` reads.
public struct ContactsFileSourceContact: Equatable {
    public var contactId: String
    public var name: String
    public var number: String

    public init(contactId: String, name: String, number: String) {
        self.contactId = contactId
        self.name = name
        self.number = number
    }
}

public struct ContactsFilePhoneEntry: Codable, Equatable {
    public var label: String
    public var number: String
}

/// One entry of a chunk's `contactsList`. Always exactly one
/// `phoneList` entry, labeled `"Mobile"` — matching upstream's own
/// `prepareContact` exactly (it only ever reads `Contact.getNumber()`,
/// a single field, so its own `phoneList.size() > 7` trim is dead code
/// given that model, not a real multi-number case this project needs
/// to replicate).
public struct ContactsFileContactEntry: Codable, Equatable {
    public var uuid: String
    public var sortLetter: String
    public var name: String
    public var phoneList: [ContactsFilePhoneEntry]
    public var sortKey: String
}

/// One JSON chunk of the uploaded file: up to 20 contacts sharing a
/// `sortLetter`. `operation` is always `1` here — upstream's
/// `prepareDataWithHeader` takes it as a parameter, but its only
/// caller (`prepareContactsByLetters`) always passes `1`.
public struct ContactsFileChunk: Codable, Equatable {
    public var operation: Int
    public var minor: Int
    public var major: String
    public var contactsList: [ContactsFileContactEntry]
    public var sortLetter: String
}

/// Upstream's own per-`Character` byte-length estimate, used only to
/// decide where to truncate a string for the watch — **not** an
/// accurate UTF-8 byte count for any character outside the Basic
/// Multilingual Plane. Upstream iterates Java `char`s (UTF-16 code
/// units), so a surrogate-pair character is counted as two separate
/// units (each costing up to 3 "bytes", so up to 6 total) rather than
/// the 4 actual UTF-8 bytes it really takes. Transcribed here exactly
/// as upstream wrote it, inaccuracy included — iterating `string.utf16`
/// rather than `string.unicodeScalars` specifically to preserve that
/// same surrogate-pair double-counting — rather than "fixed", since
/// whether the watch-side parser actually cares about the difference
/// is unconfirmed.
func truncateByJavaCharCount(_ string: String, maxBytes: Int) -> String {
    guard !string.isEmpty else { return string }
    var units: [UInt16] = []
    var byteCount = 0
    for unit in string.utf16 {
        let charLength: Int
        if unit <= 127 {
            charLength = 1
        } else if unit <= 2047 {
            charLength = 2
        } else {
            charLength = 3
        }
        byteCount += charLength
        if byteCount > maxBytes {
            break
        }
        units.append(unit)
    }
    return String(utf16CodeUnits: units, count: units.count)
}

/// Upstream's `getLetter`: the first character of `name`, uppercased,
/// kept only if it's `A`-`Z` (otherwise `"#"`). Upstream's own comment:
/// "currently watch is properly works only with ASCII symbols."
/// Upstream's `str.substring(0, 1)` throws on an empty string, a
/// precondition it never guards against — this throws instead of
/// trapping, which is this project's only deviation from a literal
/// port here. Note also that this takes the first Swift `Character`
/// (an extended grapheme cluster), not upstream's first UTF-16 `char`;
/// for a name actually starting with a combining mark the two could
/// disagree, but neither source nor this project has seen that case.
func contactSortLetter(for name: String) throws -> String {
    guard let first = name.first else {
        throw TLVParseError("contactSortLetter: upstream's own getLetter() assumes a non-empty name")
    }
    let upper = String(first).uppercased()
    return ("A"..."Z").contains(upper) ? upper : "#"
}

/// Upstream's `removeNonAscii`: strips everything except ASCII letters
/// and digits (`[^a-zA-Z0-9]`).
func removeNonAscii(_ string: String) -> String {
    String(string.unicodeScalars.filter { scalar in
        (scalar.value >= 0x30 && scalar.value <= 0x39) ||
        (scalar.value >= 0x41 && scalar.value <= 0x5A) ||
        (scalar.value >= 0x61 && scalar.value <= 0x7A)
    })
}

private func chunked<T>(_ array: [T], size: Int) -> [[T]] {
    guard !array.isEmpty else { return [] }
    return stride(from: 0, to: array.count, by: size).map {
        Array(array[$0..<Swift.min($0 + size, array.count)])
    }
}

/// Upstream's `prepareContact`.
private func contactsFileEntry(for contact: ContactsFileSourceContact, sortLetter: String) -> ContactsFileContactEntry {
    ContactsFileContactEntry(
        uuid: truncateByJavaCharCount(contact.contactId, maxBytes: 32),
        sortLetter: sortLetter,
        name: truncateByJavaCharCount(contact.name, maxBytes: 28),
        phoneList: [ContactsFilePhoneEntry(label: "Mobile", number: contact.number)],
        sortKey: truncateByJavaCharCount(removeNonAscii(contact.name), maxBytes: 56)
    )
}

/// Upstream's `prepareContactsByLetters` + `prepareDataWithHeader`
/// combined: groups contacts by `contactSortLetter`, then splits each
/// letter's group into chunks of (at most) 20, matching upstream's
/// `TreeMap` iteration order (sorted by letter — `"#"` sorts before any
/// uppercase letter, matching plain codepoint comparison either way,
/// so no special-casing is needed here).
///
/// A contact whose name is empty (where upstream's own `getLetter`
/// would throw/crash) is bucketed under `"#"` instead of propagating
/// the error — this project's one behavioral addition, documented on
/// `contactSortLetter` above.
public func contactsFileChunks(
    contacts: [ContactsFileSourceContact],
    majorVersion: String,
    minorVersion: Int
) -> [ContactsFileChunk] {
    var byLetter: [String: [ContactsFileContactEntry]] = [:]
    for contact in contacts {
        let letter = (try? contactSortLetter(for: contact.name)) ?? "#"
        byLetter[letter, default: []].append(contactsFileEntry(for: contact, sortLetter: letter))
    }
    let truncatedMajor = truncateByJavaCharCount(majorVersion, maxBytes: 32)
    var chunks: [ContactsFileChunk] = []
    for letter in byLetter.keys.sorted() {
        for group in chunked(byLetter[letter] ?? [], size: 20) {
            chunks.append(ContactsFileChunk(
                operation: 1,
                minor: minorVersion + 1,
                major: truncatedMajor,
                contactsList: group,
                sortLetter: letter
            ))
        }
    }
    return chunks
}

/// Upstream's `getContactsFileContent`: the exact byte layout of the
/// uploaded `contacts.json` file's content. A leading sync-flag byte
/// (upstream's own comment: "sync flag ??" — never explained further,
/// always `0x00` in this code path), then either a single `0x00` ("no
/// data") when there are no chunks at all, or each chunk as a 4-byte
/// big-endian UTF-8 byte length followed by the UTF-8 JSON bytes
/// themselves.
public func contactsFileUploadContent(chunks: [ContactsFileChunk]) throws -> [UInt8] {
    var bytes: [UInt8] = [0x00]
    guard !chunks.isEmpty else {
        bytes.append(0x00)
        return bytes
    }
    let encoder = JSONEncoder()
    for chunk in chunks {
        let json = try encoder.encode(chunk)
        var length = UInt32(json.count).bigEndian
        withUnsafeBytes(of: &length) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: json)
    }
    return bytes
}
