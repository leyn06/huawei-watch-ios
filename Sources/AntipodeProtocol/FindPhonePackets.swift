// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/FindPhone.java
//     Gadgetbridge — devices/huawei/packets/DisconnectNotification.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// Both upstream classes declare `id = 0x0b` — the same service byte —
// and are kept together in this one file for that reason, rather than
// split across two files that would each only cover half a service.
// Confirmed from reading both directly: they're told apart by command
// id, not guessed. `FindPhone` owns `0x01` (its own watch -> phone
// `Response`, reporting whether "find phone" is currently ringing) and
// `0x02` (`StopRequest`, phone -> watch); `DisconnectNotification` owns
// `0x03` (`DisconnectNotificationSetting.Request`, phone -> watch, a
// single on/off flag for whether the watch should notify the user when
// it loses its Bluetooth connection to the phone). No overlap between
// the two classes' own command ids — this corrects the "needs
// confirming" note that previously sat on `HuaweiService
// .disconnectNotificationOrFindPhone` in `Commands.swift`.
//
// `DisconnectNotification.java` itself carries a `// TODO:` from
// upstream wondering whether this class should handle more at this
// point — recorded here rather than silently dropped, though nothing
// else in the source backs it up yet.

/// `FindPhone.id` / `DisconnectNotification.id` upstream — the one
/// shared service byte both classes in this file declare.
public enum FindPhoneService {
    public static let id: UInt8 = 0x0B
}

// MARK: - FindPhone (commands 0x01, 0x02)

/// `FindPhone.Response` upstream: watch -> phone, reports whether
/// "find phone" is currently ringing. Upstream's own comment on the
/// guarded read ("No missing tag exception so it will stop by default")
/// is preserved here: a response lacking tag `0x01` entirely is treated
/// the same as an explicit "stop", not an error.
public struct FindPhoneResponse: Equatable {
    public let start: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> FindPhoneResponse {
        FindPhoneResponse(start: tlv.contains(0x01) ? try tlv.bool(0x01) : false)
    }
}

/// `FindPhone.StopRequest` upstream: phone -> watch. Tag `0x01`'s value
/// is written upstream as `(byte) 2` — an explicit cast to the 1-byte
/// `put(int, byte)` overload, unlike `NotifyHeartRateRequest`'s
/// similarly bare-looking but uncast `0x03` elsewhere in this project,
/// which resolves to the 4-byte `put(int, int)` overload instead.
public enum FindPhoneStopRequest {
    public static let commandId: UInt8 = DisconnectNotificationOrFindPhoneCommand.findPhoneStop.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, UInt8(2)).serialize()
    }
}

// MARK: - DisconnectNotification (command 0x03)

/// `DisconnectNotification.DisconnectNotificationSetting.Request`
/// upstream: phone -> watch, no Response class exists for it upstream.
public enum DisconnectNotificationSettingRequest {
    public static let commandId: UInt8 = DisconnectNotificationOrFindPhoneCommand.disconnectNotificationSetting.rawValue

    public static func payload(enable: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, enable).serialize()
    }
}
