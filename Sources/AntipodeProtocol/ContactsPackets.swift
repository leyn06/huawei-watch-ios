// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the top-level Contacts service from:
//
//     Gadgetbridge — devices/huawei/packets/Contacts.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A third non-P2P top-level service (service id 0x03), ported in the
// same plain-payload-building style as
// AlarmsPackets.swift/GpsAndTimePackets.swift. It's also a genuinely
// distinct mechanism from this project's existing
// ContactsP2PPackets.swift (`HuaweiP2PContactsService`, over the P2P
// envelope): that P2P service negotiates a *file upload* of the full
// contacts list (`ContactsFileUpload`/`contacts.json`), while this
// top-level service sends a fixed-size array of contact slots
// directly as plain TLV — no file transfer involved. Nothing in
// either source file ties the two together or says which watch
// firmware/generation uses which, so that's left unstated here rather
// than guessed at.
//
// Reuses `ContactsFileSourceContact` (ContactsP2PPackets.swift) as the
// caller-supplied contact shape, since it already mirrors exactly the
// two `Contact` interface accessors (`getName()`/`getNumber()`) this
// service's own `ContactsSet.Request` reads — `contactId` is simply
// unused here.

import Foundation

/// `Contacts.id` upstream.
public enum ContactsService {
    public static let id: UInt8 = 0x03
}

/// Builds the plaintext payload for `Contacts.ContactsSet.Request`
/// (`ContactsCommand.contactsSet`, 0x01): overwrites the watch's whole
/// fixed-size contact-slot array in one request.
public enum ContactsSetRequest {
    public static let commandId: UInt8 = ContactsCommand.contactsSet.rawValue

    /// `maxCount` is the watch's total slot capacity (from
    /// `ContactsCountResponse`) — every slot past `contacts.count` is
    /// sent as an empty placeholder (just its 1-based index, tag
    /// `0x03`, and nothing else), matching upstream's own loop exactly
    /// rather than only sending as many slots as there are contacts.
    /// Each phone number is hardcoded under a `"Mobile"` label (tag
    /// `0x07`) — upstream's own `Contact` model only exposes a single
    /// phone number, so there's no real per-number type to carry
    /// through.
    public static func payload(contacts: [ContactsFileSourceContact], maxCount: Int) -> [UInt8] {
        let contactsTLV = HuaweiTLV()
        for i in 0..<maxCount {
            let slot = HuaweiTLV().put(0x03, UInt8(i + 1))
            if i < contacts.count {
                let contact = contacts[i]
                let phoneEntry = HuaweiTLV().put(0x86, object: HuaweiTLV()
                    .put(0x07, "Mobile")
                    .put(0x08, contact.number))
                slot.put(0x04, contact.name)
                slot.put(0x85, object: phoneEntry)
            }
            contactsTLV.put(0x82, object: slot)
        }
        return HuaweiTLV().put(0x81, object: contactsTLV).serialize()
    }
}

/// Parses `Contacts.ContactsSet.Response`. Upstream reads tag `0x7F`
/// (the generic result code — `ResultCode.swift`) unguarded
/// (`getInteger`, no `contains()` check), so a response missing that
/// tag throws here too, matching the convention already followed for
/// `GpsDataResponse`/`FileDownload0ARequestBlockResponse`'s own `0x7f`
/// reads.
public enum ContactsSetResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Bool {
        try tlv.int32(huaweiResultCodeTag) == HuaweiResultCode.success.rawValue
    }
}

/// `Contacts.ContactsCount` upstream (`ContactsCommand.contactsCount`,
/// 0x02): asks the watch how many contact slots it has room for.
public enum ContactsCountRequest {
    public static let commandId: UInt8 = ContactsCommand.contactsCount.rawValue

    /// `Request` upstream: two tag-only, value-less entries (`0x01`,
    /// `0x02`) — transcribed as-is; upstream gives no name or
    /// explanation for either, so no meaning is invented for them
    /// here.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).put(0x02).serialize()
    }
}

/// Parses `Contacts.ContactsCount.Response`. Upstream's field is a
/// Java `int` (widened from a wire byte) — mirrored here as `Int`.
public enum ContactsCountResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int {
        Int(try tlv.byte(0x01))
    }
}
