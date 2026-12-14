// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/HrRriTest.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x19): a continuous heart-
// rate/RRI (R-R interval) capture session, used for research-grade
// measurements rather than everyday heart-rate tracking.

import Foundation

/// `HrRriTest.id` upstream.
public enum HrRriTestService {
    public static let id: UInt8 = 0x19
}

/// `HrRriTest.OpenOrClose.Request` upstream (phone -> watch): starts
/// or stops an RRI capture session. Upstream gives its one parameter
/// the bare name `type` with no further documentation — kept as an
/// opaque `UInt8` here rather than guessing at an open/closed enum.
///
/// Upstream explicitly sets `this.isEncrypted = true` here too — a
/// reaffirmation of `HuaweiPacket`'s own base-class default, not a
/// deviation from it (see `BreathPackets.swift`'s file comment for
/// the fuller explanation of this recurring, purely documentary
/// note).
///
/// `OpenOrClose.Response` has no ported Swift counterpart: upstream's
/// own `parseTlv()` override for it is a completely empty method body
/// (not even a comment) — the same "nothing confirmed" situation
/// already resolved for `ActivityType.Response` and `Menstrual
/// .ModifyTime.Response` (see `Commands.swift`'s doc comments on
/// `HuaweiService.activityType` and `MenstrualCommand.modifyTime`),
/// so no type is invented here either.
public enum HrRriTestOpenOrCloseRequest {
    public static let commandId: UInt8 = HrRriTestCommand.openOrClose.rawValue

    public static func payload(type: UInt8) -> [UInt8] {
        HuaweiTLV().put(0x01, type).serialize()
    }
}

/// `HrRriTest.RriData.Response.rriSqiData` upstream — one RRI
/// (R-R interval, in milliseconds upstream's field name implies but
/// never states) reading paired with its SQI (signal-quality index).
public struct HrRriTestRriDataSample: Equatable {
    public let rri: Int16
    public let sqi: UInt8

    public init(rri: Int16, sqi: UInt8) {
        self.rri = rri
        self.sqi = sqi
    }

    /// Mirrors the per-sample reads inside `RriData.Response
    /// .parseTlv()`: both tags are read unguarded upstream, so both
    /// throw here on a missing tag rather than defaulting silently.
    public init(tlv: HuaweiTLV) throws {
        self.rri = try tlv.int16(0x04)
        self.sqi = try tlv.byte(0x05)
    }
}

/// `HrRriTest.RriData.Response` upstream (watch -> phone only; no
/// matching request class exists in the source — this data is
/// presumably pushed once a capture opened by `OpenOrClose` produces
/// results). Reads a single container at tag `0x82`, holding zero or
/// more repeated sample sub-containers at tag `0x83`.
public struct HrRriTestRriDataResponse: Equatable {
    public let samples: [HrRriTestRriDataSample]

    public static func parse(_ tlv: HuaweiTLV) throws -> HrRriTestRriDataResponse {
        let container = try tlv.object(0x82)
        let samples = try container.objects(0x83).map { try HrRriTestRriDataSample(tlv: $0) }
        return HrRriTestRriDataResponse(samples: samples)
    }
}
