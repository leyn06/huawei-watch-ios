// Antipode — an independent iOS client for Huawei wearables
//
// This project's stated goal includes letting the *watch* send a
// message, not just display one. `Commands.swift` previously carried a
// note claiming Gadgetbridge has no watch -> phone message/reply path
// for Huawei devices at all — that note was wrong. Re-reading the
// Notifications service (0x02) against a fresher Gadgetbridge mirror
// turned up `NotificationReply` (command `0x10`), a real two-way
// exchange: the watch sends `ReplyResponse` with the reply text the
// user typed or picked (e.g. a canned reply) in response to a mirrored
// notification, and for SMS specifically the phone sends back
// `ReplyAck` to confirm it was handled.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/Notifications.java
//                    (NotificationReply.ReplyResponse/ReplyAck nested
//                    classes)
//                    service/devices/huawei/HuaweiNotificationsManager.java
//                    (onReplyResponse — how the response fields are
//                    actually used, confirming what each tag means)
//                    service/devices/huawei/AsynchronousResponse.java
//                    (dispatch: serviceId == Notifications.id &&
//                    commandId == NotificationReply.id routes here)
//                    service/devices/huawei/requests/SendSMSReplyAck.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM (Notifications.java);
//     Copyright (C) 2025 Me7c7 (SendSMSReplyAck.java)
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - NotificationReply (service 0x02 / command 0x10)

/// Watch -> phone: the user replied to a mirrored notification. Upstream
/// (`HuaweiNotificationsManager.onReplyResponse`) only recognizes two
/// values of `type`, each with a different way of matching the reply
/// back to the notification it's for — anything else is logged and
/// dropped. Both are sourced, not guessed: `type == 1` is a generic SMS
/// reply, matched by `key` holding the sender's phone number; `type == 2`
/// is any other notification, matched by `key` holding that
/// notification's own key. Only the `type == 1` (SMS) case gets a
/// `ReplyAck` sent back.
public enum NotificationReplyType: Int, Equatable {
    case smsByPhoneNumber = 1
    case byNotificationKey = 2
}

public struct ReplyResponse: Equatable {
    /// Raw value of TLV tag `0x01`. Kept as the raw `Int` (not just
    /// `NotificationReplyType?`) because upstream explicitly handles
    /// — and logs — values outside the two known cases rather than
    /// treating them as unreachable.
    public var type: Int
    public var knownType: NotificationReplyType? { NotificationReplyType(rawValue: type) }
    /// TLV tag `0x02`. Upstream: `3` means `text` was UTF-16-encoded;
    /// any other value (including absent, defaulting to `0`) means it
    /// wasn't.
    public var encoding: Int
    /// TLV tag `0x03`. Read but not used anywhere upstream's
    /// `onReplyResponse` was found to reach — kept for completeness.
    public var subId: Int
    /// TLV tag `0x04`. A phone number when `type == .smsByPhoneNumber`,
    /// or a notification key when `type == .byNotificationKey`.
    public var key: String?
    /// TLV tag `0x05`. Present in the wire format; not read anywhere
    /// upstream's `onReplyResponse` was found to reach.
    public var addData: String?
    /// TLV tag `0x06`. The reply text itself — already decoded per
    /// `encoding` below, matching upstream (which stores the decoded
    /// `String`, not the raw bytes).
    public var text: String?

    public init(tlv: HuaweiTLV) throws {
        type = tlv.contains(0x01) ? try tlv.asInteger(0x01) : 0
        encoding = tlv.contains(0x02) ? try tlv.asInteger(0x02) : 0
        subId = tlv.contains(0x03) ? try tlv.asInteger(0x03) : 0
        key = tlv.contains(0x04) ? try tlv.string(0x04) : nil
        addData = tlv.contains(0x05) ? try tlv.string(0x05) : nil
        if tlv.contains(0x06) {
            if encoding == 3 {
                // Upstream: `new String(tlv.getBytes(0x06),
                // StandardCharsets.UTF_16)` — Java's UTF_16 decodes a
                // leading byte-order mark if present and defaults to
                // big-endian otherwise. Not yet checked against a real
                // captured reply (every live capture so far is
                // phone -> watch), so this assumes the same default;
                // revisit if a real `encoding == 3` capture disagrees.
                let bytes = try tlv.bytes(0x06)
                guard let decoded = String(bytes: bytes, encoding: .utf16) else {
                    throw TLVParseError("tag 0x06: could not decode as UTF-16")
                }
                text = decoded
            } else {
                text = try tlv.string(0x06)
            }
        } else {
            text = nil
        }
    }
}

/// Phone -> watch: acknowledges a `ReplyResponse`. Upstream only ever
/// sends this for `type == .smsByPhoneNumber` replies, always with a
/// hardcoded "OK" — `HuaweiNotificationsManager.onReplyResponse` has a
/// `// TODO: get response from SMSManager` noting the real result code
/// isn't wired up yet upstream either, so `.ok` is likely all that's
/// ever actually observable on the wire today.
public enum NotificationReplyAckCode: UInt8, Equatable {
    case ok = 0xFF
    case error = 0x7F
}

public struct ReplyAck: Equatable {
    public var code: NotificationReplyAckCode

    public init(code: NotificationReplyAckCode) {
        self.code = code
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV().put(0x07, code.rawValue)
    }
}
