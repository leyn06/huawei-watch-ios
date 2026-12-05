// Antipode — an independent iOS client for Huawei wearables
//
// A third concrete P2P sub-service (see P2PPackets.swift for the
// shared outer envelope): phone -> watch heart-rate-zone configuration
// push. Unlike CannedRepliesPackets.swift/ContactsP2PPackets.swift,
// upstream's `HuaweiP2PTrackService` only ever sends one thing
// (`sendHeartZoneConfig`, fired once from `registered()`) and never
// meaningfully reads anything back (`handleData` just logs a length).
//
// This is also one of two mutually-exclusive paths upstream has for
// the same underlying feature: `SendHeartRateZonesConfig.java` (a
// regular `DeviceConfig`-queue request, `FitnessData`'s
// `HeartRateZoneConfigPacket`, not ported in this project) sends the
// same configuration a completely different way, gated by its own
// `requestSupported()` on `!supportsTrack()` with the explicit comment
// "In this case it uses P2P" — i.e. a device either gets its HR zones
// this way (P2P, `supportsTrack() == true`) or the other way, never
// both. Which one the Watch Fit 4 actually uses is unconfirmed; see
// RESEARCH.md.
//
// Scope note: this ports `getHRZonesData()`'s TLV-building logic and
// `sendHeartZoneConfig()`'s framing, not the `HeartRateZonesConfig`/
// `HeartRateZones`/`HuaweiHeartRateZonesSpec` domain model upstream
// reads the values from — this project has no heart-rate-zones
// configuration layer of its own (host-app territory, same reasoning
// as `ContactsFileSourceContact` leaving the contacts database out of
// scope). Concretely, upstream's `getHRZonesData()` has *two* different
// validity gates on the same underlying `HeartRateZones` objects: an
// outer `isValid()` check that makes the whole method return `null`
// (nothing sent at all) if *any* posture's zones are invalid, and an
// inner, per-block `hasValidData()` check that decides whether each
// individual TLV tag group gets emitted. By the time the per-block
// checks run, the outer check has already guaranteed every object
// involved is "valid" in the coarser sense — so this port only needs
// to model the inner, per-block gate: each nested config below being
// `nil` corresponds exactly to upstream's `hasValidData()` being false
// for that block, and whether to even attempt sending at all (the
// outer gate) is left entirely to the caller, same as elsewhere in
// this project.
//
// Every TLV tag below, its exact order, and the three real asymmetries
// it contains are transcribed directly from `getHRZonesData()`, not
// smoothed into one generic shape:
//
// 1. Upright's MHR block writes `hrThreshold` **twice** (tags `0x07`
//    and `0x0B` are both `uprightMhr.getHRThreshold()`), something no
//    other posture's MHR block does.
// 2. Upright's HRR-resting value (tag `0x0C`) is written
//    **unconditionally**, even when the rest of the Upright/HRR block
//    (zones, tags `0x0D`-`0x11`) is invalid and omitted — every other
//    posture's HRR-resting value is gated behind the same
//    `hasValidData()` check as its own zones.
// 3. Upright's LTHR block (tags `0x3F`-`0x44`, the only posture with
//    an LTHR block at all) writes its zones in **reverse** order
//    (zone5 first, zone1 last) — MHR and HRR blocks everywhere else
//    write zone1 first.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PTrackService.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Module/package/fingerprint identifiers `HuaweiP2PTrackService`
/// registers itself under. Like `ContactsP2PService`, upstream doesn't
/// override `getLocalFingerprint()`/`getPingPackage()`, so both take
/// `HuaweiBaseP2PService`'s own defaults.
public enum TrackP2PService {
    public static let module = "hw.unitedevice.track"
    public static let package = "hw.watch.health.p2p"
    public static let fingerprint = "SystemApp"
}

// MARK: - Heart-rate zone configuration (the TLV payload)

/// The five zone-boundary bytes every calculation method
/// (`HeartRateZones`) exposes, in wire order.
public struct HeartRateZoneThresholds: Equatable {
    public var zone1: UInt8
    public var zone2: UInt8
    public var zone3: UInt8
    public var zone4: UInt8
    public var zone5: UInt8

    public init(zone1: UInt8, zone2: UInt8, zone3: UInt8, zone4: UInt8, zone5: UInt8) {
        self.zone1 = zone1
        self.zone2 = zone2
        self.zone3 = zone3
        self.zone4 = zone4
        self.zone5 = zone5
    }
}

/// The warning/calculation-method trio every `HeartRateZonesConfig`
/// (one per posture) carries, read from `getWarningEnable()`/
/// `getWarningHRLimit()`/`getCurrentCalculationMethod()`.
public struct HeartRateZoneWarningConfig: Equatable {
    public var enabled: Bool
    public var hrLimit: UInt8
    /// Huawei's own device-side calculation-method code. This project
    /// doesn't port `HuaweiHeartRateZonesSpec.toHuaweiCalculationMethod`
    /// (the method-enum -> device-byte mapping), so callers supply the
    /// already-converted byte.
    public var huaweiCalculationMethod: UInt8

    public init(enabled: Bool, hrLimit: UInt8, huaweiCalculationMethod: UInt8) {
        self.enabled = enabled
        self.hrLimit = hrLimit
        self.huaweiCalculationMethod = huaweiCalculationMethod
    }
}

/// Upright's MHR (max-heart-rate) block. `nil` on the parent struct
/// omits tags `0x02`-`0x0B` entirely. See this file's header, point 1,
/// for why `hrThreshold` ends up on the wire twice.
public struct UprightMhrZoneConfig: Equatable {
    public var zones: HeartRateZoneThresholds
    public var hrThreshold: UInt8
    public var warning: HeartRateZoneWarningConfig

    public init(zones: HeartRateZoneThresholds, hrThreshold: UInt8, warning: HeartRateZoneWarningConfig) {
        self.zones = zones
        self.hrThreshold = hrThreshold
        self.warning = warning
    }
}

/// Sitting/Swimming/Other's shared MHR block shape — a different tag
/// *order* than Upright's (warning config first, then zones, then a
/// single `hrThreshold`), not just a renamed copy.
public struct PostureMhrZoneConfig: Equatable {
    public var warning: HeartRateZoneWarningConfig
    public var zones: HeartRateZoneThresholds
    public var hrThreshold: UInt8

    public init(warning: HeartRateZoneWarningConfig, zones: HeartRateZoneThresholds, hrThreshold: UInt8) {
        self.warning = warning
        self.zones = zones
        self.hrThreshold = hrThreshold
    }
}

/// Sitting/Swimming/Other's shared HRR (heart-rate-reserve) block:
/// a resting value plus zones, gated together as one `hasValidData()`
/// unit. Upright's own HRR block is *not* this type — see this file's
/// header, point 2, and `HeartRateZoneConfigInput.uprightHrrResting`.
public struct PostureHrrZoneConfig: Equatable {
    public var hrResting: UInt8
    public var zones: HeartRateZoneThresholds

    public init(hrResting: UInt8, zones: HeartRateZoneThresholds) {
        self.hrResting = hrResting
        self.zones = zones
    }
}

/// Upright's LTHR (lactate-threshold heart rate) block — the only
/// posture with one. See this file's header, point 3, for the
/// reversed zone order on the wire (this struct itself holds zones in
/// natural 1-5 order; `serialize()` below does the reversing).
public struct HeartRateZoneLthrConfig: Equatable {
    public var hrThreshold: UInt8
    public var zones: HeartRateZoneThresholds

    public init(hrThreshold: UInt8, zones: HeartRateZoneThresholds) {
        self.hrThreshold = hrThreshold
        self.zones = zones
    }
}

/// Everything `getHRZonesData()` can serialize — see this file's header
/// for the scope note on the two upstream validity gates this only
/// models the inner (per-block) one of.
public struct HeartRateZoneConfigInput: Equatable {
    public var uprightMhr: UprightMhrZoneConfig?
    /// Tag `0x0C`, written unconditionally — see this file's header,
    /// point 2.
    public var uprightHrrResting: UInt8
    /// Tags `0x0D`-`0x11`. `nil` omits them, independently of
    /// `uprightHrrResting` above (which is sent either way).
    public var uprightHrrZones: HeartRateZoneThresholds?
    public var uprightLthr: HeartRateZoneLthrConfig?

    public var sittingMhr: PostureMhrZoneConfig?
    public var sittingHrr: PostureHrrZoneConfig?

    public var swimmingMhr: PostureMhrZoneConfig?
    public var swimmingHrr: PostureHrrZoneConfig?

    public var otherMhr: PostureMhrZoneConfig?
    public var otherHrr: PostureHrrZoneConfig?

    public init(
        uprightMhr: UprightMhrZoneConfig? = nil,
        uprightHrrResting: UInt8,
        uprightHrrZones: HeartRateZoneThresholds? = nil,
        uprightLthr: HeartRateZoneLthrConfig? = nil,
        sittingMhr: PostureMhrZoneConfig? = nil,
        sittingHrr: PostureHrrZoneConfig? = nil,
        swimmingMhr: PostureMhrZoneConfig? = nil,
        swimmingHrr: PostureHrrZoneConfig? = nil,
        otherMhr: PostureMhrZoneConfig? = nil,
        otherHrr: PostureHrrZoneConfig? = nil
    ) {
        self.uprightMhr = uprightMhr
        self.uprightHrrResting = uprightHrrResting
        self.uprightHrrZones = uprightHrrZones
        self.uprightLthr = uprightLthr
        self.sittingMhr = sittingMhr
        self.sittingHrr = sittingHrr
        self.swimmingMhr = swimmingMhr
        self.swimmingHrr = swimmingHrr
        self.otherMhr = otherMhr
        self.otherHrr = otherHrr
    }

    public func serialize() -> HuaweiTLV {
        let tlv = HuaweiTLV()

        if let mhr = uprightMhr {
            tlv.put(0x02, mhr.zones.zone1)
                .put(0x03, mhr.zones.zone2)
                .put(0x04, mhr.zones.zone3)
                .put(0x05, mhr.zones.zone4)
                .put(0x06, mhr.zones.zone5)
                .put(0x07, mhr.hrThreshold)
                .put(0x08, mhr.warning.enabled)
                .put(0x09, mhr.warning.hrLimit)
                .put(0x0A, mhr.warning.huaweiCalculationMethod)
                .put(0x0B, mhr.hrThreshold)
        }

        tlv.put(0x0C, uprightHrrResting)
        if let zones = uprightHrrZones {
            tlv.put(0x0D, zones.zone1)
                .put(0x0E, zones.zone2)
                .put(0x0F, zones.zone3)
                .put(0x10, zones.zone4)
                .put(0x11, zones.zone5)
        }

        if let lthr = uprightLthr {
            tlv.put(0x3F, lthr.hrThreshold)
                .put(0x40, lthr.zones.zone5)
                .put(0x41, lthr.zones.zone4)
                .put(0x42, lthr.zones.zone3)
                .put(0x43, lthr.zones.zone2)
                .put(0x44, lthr.zones.zone1)
        }

        if let mhr = sittingMhr {
            tlv.put(0x12, mhr.warning.enabled)
                .put(0x13, mhr.warning.huaweiCalculationMethod)
                .put(0x14, mhr.warning.hrLimit)
                .put(0x15, mhr.zones.zone1)
                .put(0x16, mhr.zones.zone2)
                .put(0x17, mhr.zones.zone3)
                .put(0x18, mhr.zones.zone4)
                .put(0x19, mhr.zones.zone5)
                .put(0x1A, mhr.hrThreshold)
        }
        if let hrr = sittingHrr {
            tlv.put(0x1B, hrr.hrResting)
                .put(0x1C, hrr.zones.zone1)
                .put(0x1D, hrr.zones.zone2)
                .put(0x1E, hrr.zones.zone3)
                .put(0x1F, hrr.zones.zone4)
                .put(0x20, hrr.zones.zone5)
        }

        if let mhr = swimmingMhr {
            tlv.put(0x21, mhr.warning.enabled)
                .put(0x22, mhr.warning.huaweiCalculationMethod)
                .put(0x23, mhr.warning.hrLimit)
                .put(0x24, mhr.zones.zone1)
                .put(0x25, mhr.zones.zone2)
                .put(0x26, mhr.zones.zone3)
                .put(0x27, mhr.zones.zone4)
                .put(0x28, mhr.zones.zone5)
                .put(0x29, mhr.hrThreshold)
        }
        if let hrr = swimmingHrr {
            tlv.put(0x2A, hrr.hrResting)
                .put(0x2B, hrr.zones.zone1)
                .put(0x2C, hrr.zones.zone2)
                .put(0x2D, hrr.zones.zone3)
                .put(0x2E, hrr.zones.zone4)
                .put(0x2F, hrr.zones.zone5)
        }

        if let mhr = otherMhr {
            tlv.put(0x30, mhr.warning.enabled)
                .put(0x31, mhr.warning.huaweiCalculationMethod)
                .put(0x32, mhr.warning.hrLimit)
                .put(0x33, mhr.zones.zone1)
                .put(0x34, mhr.zones.zone2)
                .put(0x35, mhr.zones.zone3)
                .put(0x36, mhr.zones.zone4)
                .put(0x37, mhr.zones.zone5)
                .put(0x38, mhr.hrThreshold)
        }
        if let hrr = otherHrr {
            tlv.put(0x39, hrr.hrResting)
                .put(0x3A, hrr.zones.zone1)
                .put(0x3B, hrr.zones.zone2)
                .put(0x3C, hrr.zones.zone3)
                .put(0x3D, hrr.zones.zone4)
                .put(0x3E, hrr.zones.zone5)
        }

        return tlv
    }
}

// MARK: - Framing (the 36-byte header sendHeartZoneConfig prepends)

/// Upstream's `HuaweiP2PTrackService.Sequence`: a counter that wraps
/// to `0` after `9999`. Not thread-synchronized here (upstream's own
/// `synchronized` block has no equivalent in this project) — only the
/// wrap-around arithmetic matters for wire correctness.
public struct TrackServiceSequence: Equatable {
    public private(set) var counter: Int = 0

    public init() {}

    @discardableResult
    public mutating func next() -> Int {
        counter = (counter + 1) % 10000
        return counter
    }
}

/// The fixed 36-byte little-endian header `sendHeartZoneConfig`
/// prepends to the TLV payload. Only the first 20 bytes are ever
/// written upstream (`ByteBuffer.allocate` zero-fills the rest, and
/// nothing writes past the fifth `putInt`) — the remaining 16 bytes
/// are zero padding, transcribed as such rather than guessed at.
public struct TrackServiceHeader: Equatable {
    public static let length = 36

    /// Upstream's own comment: "session id ??" — always `2` in this
    /// code path, never explained further.
    public static let sessionId: Int32 = 2
    public static let version: Int32 = 1
    /// Upstream's own comment: "unknown, sub header length??"
    public static let unknownField: Int32 = 0

    public var totalLength: Int32
    public var messageId: Int32

    public init(payloadLength: Int, messageId: Int32) {
        self.totalLength = Int32(TrackServiceHeader.length + payloadLength)
        self.messageId = messageId
    }

    public func serialize() -> [UInt8] {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(TrackServiceHeader.length)
        for value in [TrackServiceHeader.sessionId, TrackServiceHeader.version, totalLength, TrackServiceHeader.unknownField, messageId] {
            var le = value.littleEndian
            withUnsafeBytes(of: &le) { bytes.append(contentsOf: $0) }
        }
        bytes.append(contentsOf: repeatElement(UInt8(0), count: TrackServiceHeader.length - bytes.count))
        return bytes
    }
}

/// Upstream's `sendHeartZoneConfig()`: the header, followed immediately
/// by the serialized TLV payload — this is exactly what gets passed to
/// `sendCommand` (the P2P envelope's own `sendData`, tag `0x07`).
public func trackServiceHeartZoneConfigPacket(config: HeartRateZoneConfigInput, messageId: Int32) -> [UInt8] {
    let payload = config.serialize().serialize()
    let header = TrackServiceHeader(payloadLength: payload.count, messageId: messageId)
    return header.serialize() + payload
}
