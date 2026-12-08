// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the Alarms top-level service from:
//
//     Gadgetbridge — devices/huawei/packets/Alarms.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// This is the first *non-P2P* top-level service ported into this
// project (service id 0x08, sent/received directly over the Huawei
// Link Protocol's normal framing — not wrapped inside a P2P
// sub-service envelope the way Calendar/Contacts/Screenshot/Direction/
// etc. are; see P2PPackets.swift for that separate mechanism). As with
// FitnessHistory.swift, this file only builds plaintext TLV payload
// bytes; pair the result with `HuaweiEnvelope.wrap(...)`
// (EncryptedEnvelope.swift — Alarms' own upstream test exercises the
// encrypted path, see below) and
// `HuaweiPacketSerializer.serialize(serviceId: AlarmsService.id,
// commandId:, payload:)` (Framing.swift) to get a transport-ready
// frame.
//
// Alarms.java carries a rare asset: a companion JUnit test file,
// TestAlarms.java, whose `testSmartAlarmRequest` gives a byte-exact
// expected output for a full, *encrypted* SmartAlarmRequest — letting
// this port be validated against upstream all the way through TLV
// build -> AES-128-CBC/PKCS7 encryption -> three-tag envelope -> frame
// header -> CRC16, not just structural/field-shape reasoning like most
// of this project's other tests. See AlarmsPacketsTests.swift's
// `testSmartAlarmRequestMatchesUpstreamByteExactVector`.
//
// Before writing this file, the full pipeline for that test vector was
// independently cross-checked with a hand-written Python script
// against this project's *already-committed* Crypto.swift /
// EncryptedEnvelope.swift / Framing.swift (AES-128-CBC with a zero key
// and IV, since the test's stub ParamsProvider never sets
// encryptMethod/deviceSupportType to trigger GCM; the project's own
// custom CRC16 algorithm; and the `bodyLength + 1` frame length-field
// formula) — confirming all of it was already correct, not just this
// new file.

import Foundation

/// `Alarms.id` upstream.
public enum AlarmsService {
    public static let id: UInt8 = 0x08
}

/// One slot of the watch's up-to-5-slot repeating "event" alarm list —
/// `Alarms.EventAlarm` upstream.
///
/// Tag layout: 0x03=index, 0x04=status, 0x05=packed start time
/// (`(startHour << 8) | (startMinute & 0xFF)`, as a big-endian Int16),
/// 0x06=repeat, 0x07=name. `repeat` is carried through as an opaque
/// byte (`repeatByte` here, since `repeat` is a Swift keyword) —
/// `Alarms.java` itself never names or decodes individual bits of it,
/// so this port doesn't invent a meaning either; it's presumably a
/// weekday bitmask by analogy with other wearables, but that's not
/// sourced from this file.
///
/// Upstream's own test (`TestAlarms.testEventAlarmsRequest`) sets
/// `startHour`/`startMinute` to values like `0xCA`/`0xFE` — not valid
/// hours or minutes at all — confirming `Alarms.java` performs no
/// bounds-checking on these fields whatsoever; they're carried through
/// here as plain `Int8` (matching Java's signed `byte`) rather than,
/// say, a clamped `0...23`/`0...59` range, to avoid rejecting
/// otherwise-valid wire data that just happens to be semantically
/// nonsensical.
///
/// Note the write/read asymmetry upstream carries over here as-is:
/// `asTLV()` always emits all five tags from whatever the struct's
/// fields currently hold (including the `-1`/`-1` sentinel start time,
/// if neither field was ever set) — but the *parsing* initializer only
/// reads tag 0x05 back out when the alarm is enabled, or the tag is
/// present at all; otherwise `startHour`/`startMinute` stay at their
/// `-1` sentinel. Upstream's own comment on that parsing branch: "I
/// think we should refuse to set the alarm to a default time if it's
/// enabled. If it is enabled, it should have the time set."
public struct EventAlarm: Equatable {
    public var index: Int8
    public var status: Bool
    public var startHour: Int8
    public var startMinute: Int8
    public var repeatByte: Int8
    public var name: String

    /// Mirrors `EventAlarm(byte, boolean, byte, byte, byte, String)`
    /// upstream; the defaults match that class's own field
    /// initializers (`status = false`, `startHour = startMinute = -1`,
    /// `repeat = 0`, `name = "Alarm"`), used when parsing a disabled
    /// alarm with no time ever set.
    public init(
        index: Int8,
        status: Bool = false,
        startHour: Int8 = -1,
        startMinute: Int8 = -1,
        repeatByte: Int8 = 0,
        name: String = "Alarm"
    ) {
        self.index = index
        self.status = status
        self.startHour = startHour
        self.startMinute = startMinute
        self.repeatByte = repeatByte
        self.name = name
    }

    /// `EventAlarm(HuaweiTLV)` upstream.
    public init(tlv: HuaweiTLV) throws {
        index = Int8(bitPattern: try tlv.byte(0x03))
        status = tlv.contains(0x04) ? try tlv.bool(0x04) : false
        if status || tlv.contains(0x05) {
            let packed = try tlv.int16(0x05)
            startHour = Int8(truncatingIfNeeded: Int32(packed) >> 8)
            startMinute = Int8(truncatingIfNeeded: packed)
        } else {
            startHour = -1
            startMinute = -1
        }
        repeatByte = tlv.contains(0x06) ? Int8(bitPattern: try tlv.byte(0x06)) : 0
        name = tlv.contains(0x07) ? try tlv.string(0x07) : "Alarm"
    }

    /// `asTlv()` upstream.
    public func asTLV() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x03, UInt8(bitPattern: index))
            .put(0x04, status)
            .put(0x05, Self.packHourMinute(startHour, startMinute))
            .put(0x06, UInt8(bitPattern: repeatByte))
            .put(0x07, name)
    }

    /// `(short) ((startHour << 8) | (startMinute & 0xFF))` upstream.
    /// Java widens each `byte` operand to `int` (sign-extending) before
    /// the shift/mask, then narrows the result to `short` — replicated
    /// here via `Int32` so the same sign-extension happens, since
    /// Swift's `Int8 << 8` isn't directly expressible (the result
    /// wouldn't fit) and wouldn't sign-extend the same way if it were.
    static func packHourMinute(_ hour: Int8, _ minute: Int8) -> Int16 {
        let hourPart = Int32(hour) << 8
        let minutePart = Int32(minute) & 0xFF
        return Int16(truncatingIfNeeded: hourPart | minutePart)
    }
}

/// The watch's single "smart" alarm slot (wakes within a window based
/// on sleep-cycle detection) — `Alarms.SmartAlarm` upstream. Unlike
/// `EventAlarm`, there is only ever one of these: the outgoing
/// constructor hardcodes `index = 1` (there's no equivalent to
/// `EventAlarm`'s up-to-5 list) — though the *parsed* index, read back
/// from the watch, is whatever tag 0x03 actually contains, and isn't
/// re-forced to 1.
///
/// Tag layout matches `EventAlarm`'s 0x03-0x06, but tag 0x07 means
/// something different here: `aheadTime` (how many minutes before the
/// window's end the watch may still wake you), not a name. The two
/// structs share a tag *numbering* scheme, but not a schema — a value
/// read from one would be nonsense fed to the other.
///
/// The parsing initializer is also more defensive than `EventAlarm`'s:
/// every field but `index` falls back to a plain default via
/// upstream's `tlv.getX(tag, default)` overloads, rather than
/// `EventAlarm`'s guarded conditional reads. `HuaweiTLV` (TLV.swift)
/// doesn't expose equivalent default-value overloads for these types
/// itself, so this is ported as the `contains(_:) ? ... : default`
/// idiom used elsewhere in this package.
public struct SmartAlarm: Equatable {
    public var index: Int8
    public var status: Bool
    public var startHour: Int8
    public var startMinute: Int8
    public var repeatByte: Int8
    public var aheadTime: Int8

    /// `SmartAlarm(boolean, byte, byte, byte, byte)` upstream — always
    /// sets `index = 1`.
    public init(status: Bool, startHour: Int8, startMinute: Int8, repeatByte: Int8, aheadTime: Int8) {
        self.index = 1
        self.status = status
        self.startHour = startHour
        self.startMinute = startMinute
        self.repeatByte = repeatByte
        self.aheadTime = aheadTime
    }

    /// `SmartAlarm(HuaweiTLV)` upstream.
    public init(tlv: HuaweiTLV) throws {
        index = Int8(bitPattern: try tlv.byte(0x03))
        status = tlv.contains(0x04) ? try tlv.bool(0x04) : false
        let packed: Int16 = tlv.contains(0x05) ? try tlv.int16(0x05) : 0
        startHour = Int8(truncatingIfNeeded: Int32(packed) >> 8)
        startMinute = Int8(truncatingIfNeeded: packed)
        repeatByte = tlv.contains(0x06) ? Int8(bitPattern: try tlv.byte(0x06)) : 0
        aheadTime = tlv.contains(0x07) ? Int8(bitPattern: try tlv.byte(0x07)) : 0
    }

    /// `asTlv()` upstream.
    public func asTLV() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x03, UInt8(bitPattern: index))
            .put(0x04, status)
            .put(0x05, EventAlarm.packHourMinute(startHour, startMinute))
            .put(0x06, UInt8(bitPattern: repeatByte))
            .put(0x07, UInt8(bitPattern: aheadTime))
    }
}

/// Builds the plaintext payload for `Alarms.EventAlarmsRequest`
/// (`AlarmsCommand.eventAlarmsRequest`, 0x01): replaces the watch's
/// whole event-alarm list in one request.
public enum EventAlarmsRequest {
    public static let commandId: UInt8 = AlarmsCommand.eventAlarmsRequest.rawValue

    /// `serialize()` upstream. An empty `alarms` list isn't a no-op —
    /// it's upstream's own special case for disabling every event
    /// alarm, encoded as a single 0x82 entry holding only `index = 1`
    /// and nothing else (no status/time/repeat/name tags at all,
    /// unlike a normal `EventAlarm.asTLV()` output, which always
    /// includes all five).
    public static func payload(alarms: [EventAlarm]) -> [UInt8] {
        let alarmsTLV = HuaweiTLV()
        if alarms.isEmpty {
            alarmsTLV.put(0x82, object: HuaweiTLV().put(0x03, UInt8(1)))
        } else {
            for alarm in alarms {
                alarmsTLV.put(0x82, object: alarm.asTLV())
            }
        }
        return HuaweiTLV().put(0x81, object: alarmsTLV).serialize()
    }
}

/// Builds the plaintext payload for `Alarms.SmartAlarmRequest`
/// (`AlarmsCommand.smartAlarmRequest`, 0x02): sets the watch's single
/// smart alarm.
public enum SmartAlarmRequest {
    public static let commandId: UInt8 = AlarmsCommand.smartAlarmRequest.rawValue

    public static func payload(_ smartAlarm: SmartAlarm) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV().put(0x82, object: smartAlarm.asTLV()))
            .serialize()
    }
}

/// `Alarms.EventAlarmsList` upstream
/// (`AlarmsCommand.eventAlarmsListRequest`, 0x03): asks the watch for
/// its current event-alarm list.
public enum EventAlarmsListRequest {
    public static let commandId: UInt8 = AlarmsCommand.eventAlarmsListRequest.rawValue

    /// `Request` upstream: an empty tag-only TLV, matching
    /// `new HuaweiTLV().put(0x01)`.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// Parses `Alarms.EventAlarmsList.Response`.
public enum EventAlarmsListResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> [EventAlarm] {
        try tlv.object(0x81).objects(0x82).map { try EventAlarm(tlv: $0) }
    }
}

/// `Alarms.SmartAlarmList` upstream
/// (`AlarmsCommand.smartAlarmListRequest`, 0x04): asks the watch for
/// its current smart alarm.
public enum SmartAlarmListRequest {
    public static let commandId: UInt8 = AlarmsCommand.smartAlarmListRequest.rawValue

    /// `Request` upstream: an empty tag-only TLV, matching
    /// `new HuaweiTLV().put(0x01)`.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// Parses `Alarms.SmartAlarmList.Response`. Upstream returns `nil` when
/// the watch has no smart alarm configured at all (tag 0x82 absent
/// from the 0x81 wrapper) — distinct from a `SmartAlarm` that merely
/// has `status == false`.
public enum SmartAlarmListResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> SmartAlarm? {
        let inner = try tlv.object(0x81)
        guard inner.contains(0x82) else { return nil }
        return try SmartAlarm(tlv: inner.object(0x82))
    }
}
