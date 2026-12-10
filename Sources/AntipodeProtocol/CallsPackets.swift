// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Calls.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// Upstream's own comment on this file: the *initial* call notification
// (ringing, caller name/number) is not handled here at all -- that's
// the `Notifications` service (`NotificationType.call`/`.incomingCall`,
// see `NotificationsPackets.swift`). This service only covers what the
// watch reports back once the wearer has accepted or rejected a call
// using the watch itself (a button press or a gesture).

import Foundation

/// `Calls.id` upstream.
public enum CallsService {
    public static let id: UInt8 = 0x04
}

/// `Calls.AnswerCallResponse.Action` upstream.
public enum CallAnswerAction: Equatable {
    case callAccept
    case callReject
    case unknown
}

/// `Calls.AnswerCallResponse` upstream (command `0x01`): a watch ->
/// phone-only packet, so this file has no request builder -- the watch
/// sends this unprompted once the wearer has acted on an in-progress
/// call notification. Upstream explicitly sets `this.isEncrypted =
/// false` in this class's constructor -- a deviation from
/// `HuaweiPacket`'s own `protected boolean isEncrypted = true;`
/// base-class default that most other packet types just inherit
/// silently (see e.g. `GpsAndTimePackets.swift`'s file comment). Purely
/// documentary for this project, same as elsewhere: this file builds
/// plaintext TLV payloads only and leaves envelope/encryption
/// composition to the caller, but it's worth recording that this
/// particular response is confirmed to travel unencrypted.
public enum AnswerCallResponse {
    public static let commandId: UInt8 = CallsCommand.answerCallResponse.rawValue

    /// Upstream reads `this.tlv.getByte(0x01)` twice, independently,
    /// once per comparison -- both unguarded, so either read throws if
    /// tag `0x01` is missing. Reading it once here is behaviorally
    /// identical (the tag doesn't mutate between upstream's two reads)
    /// and avoids a pointless double parse. Any byte value other than
    /// `0x01`/`0x02` falls through to upstream's own default,
    /// `Action.UNKNOWN` -- upstream's own comment: "find more values,
    /// if there are any" -- not guessed at here either.
    public static func parse(_ tlv: HuaweiTLV) throws -> CallAnswerAction {
        let value = try tlv.byte(0x01)
        switch value {
        case 0x01:
            return .callReject
        case 0x02:
            return .callAccept
        default:
            return .unknown
        }
    }
}
