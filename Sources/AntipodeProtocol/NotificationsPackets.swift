// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the remaining, non-reply half of the
// Notifications top-level service from:
//
//     Gadgetbridge — devices/huawei/packets/Notifications.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// `Notifications.java`'s own `NotificationReply` inner class (command
// 0x10 -- the watch -> phone reply path) is already ported in
// `NotificationReplyPackets.swift`; this file covers everything else
// in that source: pushing a notification for the watch to display
// (`NotificationActionRequest`), the watch's own notification-display
// constraints (`NotificationConstraints`), a global notifications
// on/off toggle (`NotificationStateRequest`), capability discovery
// (`NotificationCapabilities`), dismissing a previously-pushed
// notification (`NotificationRemoveAction`), and a misleadingly-named
// Do-Not-Disturb-while-not-worn toggle (`WearMessagePushRequest`, see
// its own doc comment and the one already on `NotificationsCommand` in
// Commands.swift).

import Foundation

/// `Notifications.id` upstream.
public enum NotificationsService {
    public static let id: UInt8 = 0x02

    /// `Notifications.defaultConstraints` upstream: a 22-byte fallback
    /// buffer in the same shape `NotificationConstraintsResponse.parse`
    /// produces, for a watch that never reports its own constraints.
    /// Transcribed verbatim; this project doesn't yet know which
    /// individual fields these bytes correspond to beyond what the
    /// byte offsets in `NotificationConstraintsOffset` say structurally
    /// -- no claim is made here about *why* upstream chose these
    /// particular values.
    public static let defaultConstraints: [UInt8] = [
        0x00, 0x02, 0x00, 0x0F,
        0x00, 0x00, 0x00, 0x02, 0x00, 0x1E,
        0x00, 0x00, 0x00, 0x02, 0x00, 0x1E,
        0x00, 0x00, 0x00, 0x02, 0x00, 0x1E,
    ]
}

// MARK: - NotificationActionRequest (command 0x01)

/// `Notifications.NotificationType` upstream -- the value of TLV tag
/// `0x02` in `NotificationActionRequest`. Declared `byte` upstream.
public enum NotificationType: UInt8 {
    case call = 0x01
    case sms = 0x02
    case weChat = 0x03
    case qq = 0x0B
    /// To stop showing a (call) notification.
    case stopNotification = 0x0C
    case startCall = 0x0D
    case missedCall = 0x0E
    case email = 0x0F
    case outgoingCall = 0x32
    case generic = 0x7F
}

/// `Notifications.TextType` upstream -- the value of TLV tag `0x0E`
/// within each text element. Declared `int` upstream (the
/// `TextElement.textType` field it's assigned to is `byte`, so the
/// wire width is one byte regardless); kept as `UInt8` here to match
/// what's actually transmitted.
public enum TextType: UInt8 {
    case text = 0x01
    case sender = 0x02
    case title = 0x03
    case yellowPage = 0x05
    case contentSign = 0x06
    case flight = 0x07
    case train = 0x08
    case warmRemind = 0x09
    case weather = 0x0A
}

/// `Notifications.NotificationActionRequest.TextElement` upstream.
public struct NotificationTextElement: Equatable {
    public var textType: TextType
    /// No named encoding enum exists upstream for this field -- kept
    /// as the raw byte it is on the wire.
    public var encoding: Int8
    public var value: String?

    public init(textType: TextType, encoding: Int8, value: String? = nil) {
        self.textType = textType
        self.encoding = encoding
        self.value = value
    }
}

/// `Notifications.NotificationActionRequest.AdditionalParams` upstream
/// -- every field defaults to its Java-side value.
public struct NotificationAdditionalParams: Equatable {
    public var supportsReply: Bool
    public var supportsRepeatedNotify: Bool
    public var supportsRemoveSingle: Bool
    public var supportsReplyActions: Bool
    public var supportsTimestamp: Bool
    public var replyKey: String
    public var notificationKey: String
    public var notificationId: Int32
    public var channelId: String
    public var subscriptionId: Int8
    public var address: String
    public var category: String
    /// Declared `int` upstream but always narrowed to a single byte
    /// at the point it's written to the wire (`(byte) addParams.voipType`)
    /// -- kept as `Int` here to match the field's own declared type,
    /// consistent with this project's usual convention, with the
    /// narrowing happening in `NotificationActionRequest.payload`
    /// instead.
    public var voipType: Int
    public var when: Int64
    public var pictureName: String

    public init(
        supportsReply: Bool = false,
        supportsRepeatedNotify: Bool = false,
        supportsRemoveSingle: Bool = false,
        supportsReplyActions: Bool = false,
        supportsTimestamp: Bool = false,
        replyKey: String = "",
        notificationKey: String = "",
        notificationId: Int32 = -1,
        channelId: String = "",
        subscriptionId: Int8 = 0,
        address: String = "",
        category: String = "",
        voipType: Int = 0,
        when: Int64 = 0,
        pictureName: String = ""
    ) {
        self.supportsReply = supportsReply
        self.supportsRepeatedNotify = supportsRepeatedNotify
        self.supportsRemoveSingle = supportsRemoveSingle
        self.supportsReplyActions = supportsReplyActions
        self.supportsTimestamp = supportsTimestamp
        self.replyKey = replyKey
        self.notificationKey = notificationKey
        self.notificationId = notificationId
        self.channelId = channelId
        self.subscriptionId = subscriptionId
        self.address = address
        self.category = category
        self.voipType = voipType
        self.when = when
        self.pictureName = pictureName
    }
}

/// `Notifications.NotificationActionRequest` upstream (command 0x01):
/// push a notification for the watch to display.
public enum NotificationActionRequest {
    public static let commandId: UInt8 = NotificationsCommand.notificationAction.rawValue

    /// - Parameters:
    ///   - currentEpochSeconds: what upstream computes inline as
    ///     `(int) (System.currentTimeMillis() / 1000)` at send time,
    ///     taken here as an explicit parameter instead (consistent
    ///     with this project's existing convention, e.g.
    ///     `DictionarySyncRequest`, of not reading the clock from
    ///     inside a pure packet-building function). Only consulted
    ///     when `additionalParams?.supportsTimestamp` is true.
    public static func payload(
        msgId: Int16,
        notificationType: NotificationType,
        content: [NotificationTextElement],
        sourceAppId: String?,
        additionalParams: NotificationAdditionalParams? = nil,
        currentEpochSeconds: Int32 = Int32(Date().timeIntervalSince1970)
    ) -> [UInt8] {
        let tlv = HuaweiTLV()
            .put(0x01, msgId)
            .put(0x02, notificationType.rawValue)
            // Upstream's own comment: "This used to be vibrate, but
            // doesn't work" -- always sent `true` regardless.
            .put(0x03, true)

        let subTlv = HuaweiTLV()
        for element in content {
            let elTlv = HuaweiTLV()
                .put(0x0E, element.textType.rawValue)
                .put(0x0F, UInt8(bitPattern: element.encoding))
            if let value = element.value, !value.isEmpty {
                // Upstream's own `// TODO: truncate text by
                // capability.` -- not acted on, transcribed as shipped.
                elTlv.put(0x10, value)
            }
            subTlv.put(0x8D, object: elTlv)
        }

        if subTlv.length != 0 {
            tlv.put(0x84, object: HuaweiTLV().put(0x8C, object: subTlv))
        } else {
            tlv.put(0x04)
        }

        if let sourceAppId {
            // Upstream: `sourceAppId.length() > 127 ?
            // sourceAppId.substring(0, 127) : sourceAppId` -- Java
            // measures and slices by UTF-16 code unit, not by
            // Unicode scalar or grapheme cluster, and (like Java
            // itself) doesn't guard against splitting a surrogate
            // pair at the cut point. Mirrored via the `utf16` view
            // for the same unit of measurement, not Swift's
            // grapheme-based `prefix`, which would cut at a
            // different point for any non-ASCII id.
            let truncated: String
            if sourceAppId.utf16.count > 127 {
                truncated = String(decoding: Array(sourceAppId.utf16.prefix(127)), as: UTF16.self)
            } else {
                truncated = sourceAppId
            }
            tlv.put(0x11, truncated)
        }

        if let p = additionalParams {
            if !p.category.isEmpty {
                // Upstream's own comment: "'imcall' also possible
                // value, not standard for android".
                tlv.put(0x12, p.category)
            }
            if p.supportsReply {
                tlv.put(0x18, p.replyKey)
            }
            if p.supportsReplyActions && notificationType == .sms {
                tlv.put(0x14, UInt8(bitPattern: p.subscriptionId))
                tlv.put(0x17, p.address)
            }
            if p.supportsTimestamp {
                tlv.put(0x15, currentEpochSeconds)
            }
            if p.supportsRepeatedNotify || p.supportsRemoveSingle {
                tlv.put(0x19, p.notificationKey)
                tlv.put(0x1A, p.notificationId)
                tlv.put(0x1B, p.channelId)
            }
            if p.voipType != 0 {
                tlv.put(0x29, UInt8(bitPattern: Int8(truncatingIfNeeded: p.voipType)))
            }
            if p.when != 0 {
                tlv.put(0x32, p.when)
            }
            if !p.pictureName.isEmpty {
                tlv.put(0x34, p.pictureName)
            }
        }

        return tlv.serialize()
    }
}

// MARK: - NotificationConstraints (command 0x02)

/// `Notifications.NotificationConstraintsType` upstream: byte offsets
/// into the 22-byte buffer `NotificationConstraintsResponse.parse`
/// produces (and that `NotificationsService.defaultConstraints`
/// already comes pre-formed as).
public enum NotificationConstraintsOffset {
    public static let contentFormat = 0x00
    public static let contentLength = 0x02
    public static let yellowPagesSupport = 0x04
    public static let yellowPagesFormat = 0x06
    public static let yellowPagesLength = 0x08
    public static let contentSignSupport = 0x0A
    public static let contentSignFormat = 0x0C
    public static let contentSignLength = 0x0E
    public static let incomingNumberSupport = 0x10
    public static let incomingNumberFormat = 0x12
    public static let incomingNumberLength = 0x14
}

/// Thrown by `NotificationConstraintsResponse.parse` when a 4-byte
/// constraint value's high 2 bytes are non-zero. Upstream's own
/// comment on the equivalent check: "This should not happen until
/// very large messages allowed" -- an assumption baked into the
/// parser, not a guess added here.
public struct NotificationConstraintsOverflowError: Error {}

/// Thrown when a constraint value is zero-length in the branch that
/// otherwise reads its first byte. Upstream's `ByteBuffer.get()` would
/// throw `BufferUnderflowException` in this case -- an unchecked
/// exception there, a typed error here.
public struct NotificationConstraintsEmptyValueError: Error {}

public enum NotificationConstraintsRequest {
    public static let commandId: UInt8 = NotificationsCommand.notificationConstraints.rawValue

    /// `Request` upstream: a single bare tag.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// Parses `Notifications.NotificationConstraints.Response` into the
/// same 22-byte shape upstream's own `ByteBuffer` ends up holding.
/// This project doesn't yet attach names to the individual constraint
/// values beyond the byte-offset layout in
/// `NotificationConstraintsOffset` -- deliberately not guessed at.
public enum NotificationConstraintsResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> [UInt8] {
        var constraints = [UInt8](repeating: 0, count: 22)
        // All three `object()` calls are unguarded upstream too
        // (`getObject(0x81).getObject(0x82).getObject(0x90)`).
        let container = try tlv.object(0x81).object(0x82).object(0x90)
        for subContainer in container.objects(0x91) {
            let kind = try subContainer.byte(0x12)
            switch kind {
            case 0x01:
                // Upstream's own comment: "Always 0x02 even if
                // gadget report 0x03" -- a hardcoded override, tag
                // 0x13 is never even read in this case.
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.contentFormat, value: [0x02])
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.contentLength, value: try subContainer.bytes(0x14))
            case 0x05:
                putConstraintSupportFlag(&constraints, at: NotificationConstraintsOffset.yellowPagesSupport)
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.yellowPagesFormat, value: try subContainer.bytes(0x13))
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.yellowPagesLength, value: try subContainer.bytes(0x14))
            case 0x06:
                putConstraintSupportFlag(&constraints, at: NotificationConstraintsOffset.contentSignSupport)
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.contentSignFormat, value: try subContainer.bytes(0x13))
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.contentSignLength, value: try subContainer.bytes(0x14))
            case 0x07:
                putConstraintSupportFlag(&constraints, at: NotificationConstraintsOffset.incomingNumberSupport)
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.incomingNumberFormat, value: try subContainer.bytes(0x13))
                try putConstraintValue(&constraints, at: NotificationConstraintsOffset.incomingNumberLength, value: try subContainer.bytes(0x14))
            default:
                // Upstream silently does nothing for any other
                // value of tag 0x12 too.
                break
            }
        }
        return constraints
    }

    /// Mirrors upstream's `putByteBuffer` helper's 3-way branch on
    /// `value`'s length exactly, including its silent fallback (for
    /// any length other than 2 or 4) of only ever reading `value`'s
    /// *first* byte and writing a `0x00` high byte ahead of it.
    private static func putConstraintValue(_ buffer: inout [UInt8], at position: Int, value: [UInt8]) throws {
        switch value.count {
        case 4:
            let highBytes = (Int(value[0]) << 8) | Int(value[1])
            guard highBytes == 0 else {
                throw NotificationConstraintsOverflowError()
            }
            buffer[position] = value[2]
            buffer[position + 1] = value[3]
        case 2:
            buffer[position] = value[0]
            buffer[position + 1] = value[1]
        default:
            guard let first = value.first else {
                throw NotificationConstraintsEmptyValueError()
            }
            buffer[position] = 0x00
            buffer[position + 1] = first
        }
    }

    /// Mirrors upstream's `constraints.putShort(position, (short)
    /// 0x01)` calls -- always big-endian `0x00 0x01`.
    private static func putConstraintSupportFlag(_ buffer: inout [UInt8], at position: Int) {
        buffer[position] = 0x00
        buffer[position + 1] = 0x01
    }
}

// MARK: - NotificationStateRequest (command 0x04)

/// `Notifications.NotificationStateRequest` upstream (command 0x04):
/// a global notifications on/off toggle.
public enum NotificationStateRequest {
    public static let commandId: UInt8 = NotificationsCommand.notificationState.rawValue

    public static func payload(status: Bool) -> [UInt8] {
        let inner = HuaweiTLV().put(0x02, status).put(0x03, status)
        return HuaweiTLV().put(0x81, object: inner).serialize()
    }
}

// MARK: - NotificationCapabilities (command 0x05)

public enum NotificationCapabilitiesRequest {
    public static let commandId: UInt8 = NotificationsCommand.notificationCapabilities.rawValue

    /// `Request` upstream: a single bare tag.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// Parses `Notifications.NotificationCapabilities.Response`.
public enum NotificationCapabilitiesResponse {
    /// Note: upstream's own `Response` constructor sets `this.serviceId
    /// = DeviceConfig.id` instead of `Notifications.id` -- confirmed
    /// directly from source, almost certainly a copy-paste leftover.
    /// It has no behavioral effect (a `Response`'s own `serviceId`
    /// field isn't consulted again once the incoming packet has
    /// already been routed here by its *real* service/command id) and
    /// nothing in this port even has an equivalent field to carry the
    /// same mistake forward into.
    public static func parse(_ tlv: HuaweiTLV) throws -> Int8 {
        tlv.contains(0x01) ? Int8(bitPattern: try tlv.byte(0x01)) : 0
    }
}

// MARK: - NotificationRemoveAction (command 0x06)

/// `Notifications.NotificationRemoveAction` upstream (command 0x06):
/// dismisses a previously-pushed notification.
public enum NotificationRemoveActionRequest {
    public static let commandId: UInt8 = NotificationsCommand.notificationRemoveAction.rawValue

    public static func payload(
        msgType: Int8,
        sourceAppId: String,
        notificationKey: String,
        notificationId: Int32,
        notificationChannelId: String,
        notificationCategory: String? = nil
    ) -> [UInt8] {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(bitPattern: msgType))
            .put(0x02, sourceAppId)
            .put(0x03, notificationKey)
            .put(0x04, notificationId)
            .put(0x05, notificationChannelId)
        if let category = notificationCategory, !category.isEmpty {
            tlv.put(0x06, category)
        }
        return tlv.serialize()
    }
}

// MARK: - WearMessagePushRequest (command 0x08)

/// `Notifications.WearMessagePushRequest` upstream (command 0x08).
/// See `NotificationsCommand.wearMessagePush`'s own doc comment in
/// Commands.swift for why this isn't a messaging toggle despite its
/// name.
public enum WearMessagePushRequest {
    public static let commandId: UInt8 = NotificationsCommand.wearMessagePush.rawValue

    /// Upstream's own comment: "Value sent is the opposite of the
    /// switch status".
    public static func payload(status: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, !status).serialize()
    }
}
