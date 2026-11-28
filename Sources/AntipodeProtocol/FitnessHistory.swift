// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the step/sleep HISTORY SYNC records —
// the data that actually matters for syncing to Apple Health — from:
//
//     Gadgetbridge — devices/huawei/packets/FitnessData.java
//                    (MessageCount / MessageData, and the bitmap-encoded
//                    per-minute step/calorie/distance/heart-rate/SpO2
//                    record format inside StepResponse.parseData)
//     Copyright (C) 2024 Gadgetbridge contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// Scope note: this only covers the *values and request/response shape*
// of fitness history records — it has nothing to do with the crypto
// layer (an active Antipode request) or the transport question (also
// active). A fully assembled, decrypted ReassembledHuaweiPacket (see
// Framing.swift) whose payload has been parsed into a HuaweiTLV (see
// TLV.swift) is what `FitnessStepHistoryResponse.parse`/
// `FitnessSleepHistoryResponse.parse` below expect as input.
//
// The step-record bitmap algorithm was validated against a hand-written
// Python port with constructed test vectors (all five known fields set
// at once, and a second vector covering three *unassigned* bitmap bits
// to confirm they fall through to `unknownValues` rather than being
// silently dropped or misattributed) before being typed out here — see
// FitnessHistoryTests.swift for the Swift-side equivalent.

import Foundation

/// Which Huawei Link Protocol command IDs to use for a given kind of
/// fitness history. Both kinds share the same two-step protocol: ask
/// `FitnessData` how many records are buffered (`MessageCount`), then
/// request that many records (`MessageData`).
public enum FitnessHistoryKind {
    case steps
    case sleep

    /// `FitnessData.MessageCount.{stepId,sleepId}` upstream.
    public var countCommandId: UInt8 {
        switch self {
        case .steps: return 0x0A
        case .sleep: return 0x0C
        }
    }

    /// `FitnessData.MessageData.{stepId,sleepId}` upstream.
    public var dataCommandId: UInt8 {
        switch self {
        case .steps: return 0x0B
        case .sleep: return 0x0D
        }
    }
}

/// A single data point extracted from a step-history sub-container's
/// bitmap-encoded payload, when its tag isn't one of the ones this
/// project currently assigns a name to (see `FitnessStepSample`'s
/// documented fields for the ones that are named).
///
/// Byte width isn't stored explicitly but is implied by `bitmap`/`tag`:
/// for `bitmap == 1`, tags `0x20` and `0x40` were read as a single byte
/// and everything else as two bytes; for `bitmap == 2`, every tag is a
/// single byte (see `FitnessStepSample.parse`).
public struct FitnessUnknownValue: Equatable {
    public let bitmap: Int // 1 or 2 — which feature bitmap this tag came from
    public let tag: UInt8
    public let value: Int
}

public enum FitnessHistoryParseError: Error, Equatable {
    case missingFeatureBitmap
    case missingSecondFeatureBitmap
    case truncatedValue(tag: UInt8)
}

/// One per-minute step-history sample. Named fields match the ones
/// Gadgetbridge's `StepResponse.SubContainer` assigns from the bitmap;
/// everything else lands in `unknownValues` rather than being dropped
/// silently — see `HuaweiFreebudsSupport`-style upstream TODOs for why
/// some bits (`0x01`, `0x10`, `0x20` in the first bitmap) are read but
/// not yet interpreted even by Gadgetbridge itself.
public struct FitnessStepSample: Equatable {
    /// Unix timestamp (seconds), computed as the record's base
    /// timestamp plus `60 * timestampOffset` — i.e. these samples are
    /// always on a one-minute grid.
    public let timestamp: Int
    public let steps: Int?
    public let calories: Int?
    public let distance: Int?
    public let heartRate: Int?
    public let spo2: Int?
    public let unknownValues: [FitnessUnknownValue]

    /// Parses one sub-container's raw bitmap-encoded `data` bytes
    /// (tag `0x06` inside a step sub-container TLV) into a sample.
    /// `baseTimestamp` and `timestampOffset` come from the surrounding
    /// container (tag `0x03`) and this sub-container (tag `0x05`)
    /// respectively — see `FitnessStepHistoryResponse.parse` below,
    /// which handles both and calls this for the bitmap payload only.
    public static func parse(
        data: [UInt8],
        baseTimestamp: Int,
        timestampOffset: Int8
    ) throws -> FitnessStepSample {
        guard !data.isEmpty else {
            throw FitnessHistoryParseError.missingFeatureBitmap
        }
        var i = 0
        let bitmap1 = data[i]
        i += 1

        var bitmap2: UInt8 = 0
        if bitmap1 & 0x80 != 0 {
            guard i < data.count else {
                throw FitnessHistoryParseError.missingSecondFeatureBitmap
            }
            bitmap2 = data[i]
            i += 1
        }

        var steps: Int? = nil
        var calories: Int? = nil
        var distance: Int? = nil
        var heartRate: Int? = nil
        var spo2: Int? = nil
        var unknown: [FitnessUnknownValue] = []

        // First bitmap: bits 0x01...0x40 (0x80 was the "bitmap2 follows"
        // flag, already consumed above — matches Gadgetbridge's
        // signed-byte loop bound, which stops once the sign bit would
        // be checked).
        let singleByteBitsBitmap1: Set<UInt8> = [0x20, 0x40]
        var bit: UInt8 = 1
        while bit < 0x80 {
            if bitmap1 & bit != 0 {
                let value: Int
                if singleByteBitsBitmap1.contains(bit) {
                    guard i < data.count else {
                        throw FitnessHistoryParseError.truncatedValue(tag: bit)
                    }
                    value = Int(data[i])
                    i += 1
                } else {
                    guard i + 1 < data.count else {
                        throw FitnessHistoryParseError.truncatedValue(tag: bit)
                    }
                    value = (Int(data[i]) << 8) | Int(data[i + 1])
                    i += 2
                }
                switch bit {
                case 0x02: steps = value
                case 0x04: calories = value
                case 0x08: distance = value
                case 0x40: heartRate = value
                default: unknown.append(FitnessUnknownValue(bitmap: 1, tag: bit, value: value))
                }
            }
            bit <<= 1
        }

        // Second bitmap: every tag here is single-byte upstream.
        if bitmap2 != 0 {
            var bit2: UInt16 = 1
            while bit2 < 0x100 {
                let b = UInt8(bit2)
                if bitmap2 & b != 0 {
                    guard i < data.count else {
                        throw FitnessHistoryParseError.truncatedValue(tag: b)
                    }
                    let value = Int(data[i])
                    i += 1
                    if b == 0x01 {
                        spo2 = value
                    } else {
                        unknown.append(FitnessUnknownValue(bitmap: 2, tag: b, value: value))
                    }
                }
                bit2 <<= 1
            }
        }

        let timestamp = baseTimestamp + 60 * Int(timestampOffset)
        return FitnessStepSample(
            timestamp: timestamp,
            steps: steps,
            calories: calories,
            distance: distance,
            heartRate: heartRate,
            spo2: spo2,
            unknownValues: unknown
        )
    }
}

/// Sleep-stage classification for a `FitnessSleepSample`, confirmed
/// against Gadgetbridge's own `HuaweiSampleProvider.RawTypes` /
/// `normalizeType` — **not** against the Huawei protocol's own
/// documentation (there isn't any). Only `light`/`deep` are mapped
/// anywhere in Gadgetbridge itself; any other raw byte value is
/// collapsed to `ActivityKind.UNKNOWN` on the Gadgetbridge side too, so
/// `.unknown` here isn't a gap in this port specifically — it's the
/// actual extent of what's confirmed. In particular, no REM or "awake"
/// code is known; the device likely reports more granularity than
/// Gadgetbridge currently decodes, but what those byte values are has
/// to come from real device captures, not more source-reading.
public enum HuaweiSleepStage: Equatable {
    case light
    case deep
    case unknown(UInt8)

    public init(rawValue: UInt8) {
        switch rawValue {
        case 0x06: self = .light
        case 0x07: self = .deep
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: UInt8 {
        switch self {
        case .light: return 0x06
        case .deep: return 0x07
        case .unknown(let v): return v
        }
    }
}

/// One sleep-history sub-container. `startTimestamp`/`durationSeconds`
/// are decoded from the 6 raw timestamp bytes at tag `0x05`, confirmed
/// against `GetSleepDataRequest.processResponse` upstream (not just
/// `SleepResponse.SubContainer`, which only stores them raw): bytes
/// 0-3 are a big-endian Unix timestamp, bytes 4-5 are a big-endian
/// duration *in minutes* (converted to seconds here to match this
/// project's other timestamp fields, which are all in seconds).
/// Earlier versions of this port left these bytes undecoded because
/// the only file read at the time (`FitnessData.java`) doesn't show
/// the decoding — it lives one layer up, in the request class that
/// consumes the parsed packet.
public struct FitnessSleepSample: Equatable {
    public let stage: HuaweiSleepStage
    public let startTimestamp: Int
    public let durationSeconds: Int

    /// Decodes the 6-byte raw timestamp field (tag `0x05`) plus the
    /// `type` byte (tag `0x04`) into a sample. Each byte is treated as
    /// unsigned here, matching upstream's `(b >= 0) ? b : (b & 0xFF)`
    /// (Java bytes are signed; Swift's `UInt8` already isn't, so no
    /// equivalent guard is needed on this side).
    public static func parse(type: UInt8, rawTimestamp: [UInt8]) throws -> FitnessSleepSample {
        guard rawTimestamp.count == 6 else {
            throw FitnessHistoryParseError.truncatedValue(tag: 0x05)
        }
        let start = (Int(rawTimestamp[0]) << 24) | (Int(rawTimestamp[1]) << 16)
            | (Int(rawTimestamp[2]) << 8) | Int(rawTimestamp[3])
        let durationMinutes = (Int(rawTimestamp[4]) << 8) | Int(rawTimestamp[5])
        return FitnessSleepSample(
            stage: HuaweiSleepStage(rawValue: type),
            startTimestamp: start,
            durationSeconds: durationMinutes * 60
        )
    }
}

/// Note: this TLV-based sleep summary is a *different* feature from
/// "TruSleep" (raw accelerometer + PPG sensor file download and
/// analysis, `HuaweiTruSleepParser.java` upstream) — that one is its
/// own file-transfer mechanism, and Gadgetbridge's own sleep-stage
/// analysis for it is an explicit `FIXME`/not-yet-implemented stub
/// upstream, not something this project has a reference to port from
/// either. Both are open areas, not just the Notifications/messaging
/// gap noted in RESEARCH.md open question #4.

/// Builds request payloads for the `FitnessData.MessageCount` /
/// `FitnessData.MessageData` commands. Pair with
/// `HuaweiPacketSerializer.serialize(serviceId: 0x07, commandId:
/// kind.countCommandId / kind.dataCommandId, payload: ...)` from
/// Framing.swift to get a transport-ready frame.
public enum FitnessHistoryRequest {
    /// `FitnessData.MessageCount.Request` upstream: asks how many
    /// history records exist in the half-open Unix-timestamp range
    /// `[start, end)`.
    public static func countRequestPayload(start: Int32, end: Int32) -> [UInt8] {
        HuaweiTLV()
            .put(0x81)
            .put(0x03, start)
            .put(0x04, end)
            .serialize()
    }

    /// `FitnessData.MessageData.Request` upstream: asks for `count`
    /// buffered records (steps or sleep, depending on which command ID
    /// this payload is sent with).
    public static func dataRequestPayload(count: Int16) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV().put(0x02, count))
            .serialize()
    }
}

/// Parses a `FitnessData.MessageCount.Response`.
public enum FitnessHistoryCountResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int16 {
        try tlv.object(0x81).int16(0x02)
    }
}

/// Parses a `FitnessData.MessageData.StepResponse`: container tag
/// `0x81` holds the record count (`0x02`) and a base timestamp (`0x03`),
/// wrapping a list of per-minute sub-containers (`0x84`, each holding a
/// timestamp offset at `0x05` and the bitmap-encoded payload at `0x06`
/// that `FitnessStepSample.parse` decodes).
public enum FitnessStepHistoryResponse {
    public struct Parsed: Equatable {
        public let number: Int16
        public let samples: [FitnessStepSample]
    }

    public static func parse(_ tlv: HuaweiTLV) throws -> Parsed {
        let container = try tlv.object(0x81)
        let number = try container.int16(0x02)
        let baseTimestamp = try container.int32(0x03)
        let subContainers = container.objects(0x84)

        let samples = try subContainers.map { sub -> FitnessStepSample in
            let offsetByte = try sub.byte(0x05)
            let data = try sub.bytes(0x06)
            return try FitnessStepSample.parse(
                data: data,
                baseTimestamp: Int(baseTimestamp),
                timestampOffset: Int8(bitPattern: offsetByte)
            )
        }
        return Parsed(number: number, samples: samples)
    }
}

/// Parses a `FitnessData.MessageData.SleepResponse`: container tag
/// `0x81` holds the record count (`0x02`), wrapping a list of
/// sub-containers (`0x83`, each holding a `type` byte at `0x04` and the
/// 6-byte timestamp/duration field at `0x05` that
/// `FitnessSleepSample.parse` decodes).
public enum FitnessSleepHistoryResponse {
    public struct Parsed: Equatable {
        public let number: Int16
        public let samples: [FitnessSleepSample]
    }

    public static func parse(_ tlv: HuaweiTLV) throws -> Parsed {
        let container = try tlv.object(0x81)
        let number = try container.int16(0x02)
        let subContainers = container.objects(0x83)

        let samples = try subContainers.map { sub -> FitnessSleepSample in
            let type = try sub.byte(0x04)
            let rawTimestamp = try sub.bytes(0x05)
            return try FitnessSleepSample.parse(type: type, rawTimestamp: rawTimestamp)
        }
        return Parsed(number: number, samples: samples)
    }
}

/// `FitnessData.FitnessTotals` (`0x07`/`0x03`) — running totals (steps,
/// calories, distance), summed across however many sub-containers the
/// device reports (Gadgetbridge sums rather than assumes exactly one —
/// presumably one per activity type or per day bucket; the upstream
/// source doesn't say which, so this port doesn't claim more than it
/// confirms either). Lighter-weight than the per-minute history in
/// `FitnessStepHistoryResponse` when only a current total is needed.
public enum FitnessTotalsResponse {
    public struct Parsed: Equatable {
        public let totalSteps: Int
        public let totalCalories: Int
        public let totalDistance: Int
    }

    /// `FitnessData.FitnessTotals.Request` upstream: an empty marker
    /// TLV (tag `0x01`, no value) — the whole request is just "which
    /// service/command", nothing else to configure.
    public static let requestPayload: [UInt8] = HuaweiTLV().put(0x01).serialize()

    public static func parse(_ tlv: HuaweiTLV) throws -> Parsed {
        let container = try tlv.object(0x81)
        let subContainers = container.objects(0x83)

        var totalSteps = 0
        var totalCalories = 0
        var totalDistance = 0
        for sub in subContainers {
            if sub.contains(0x05) {
                totalSteps += Int(try sub.int32(0x05))
            }
            if sub.contains(0x06) {
                totalCalories += Int(try sub.int16(0x06))
            }
            if sub.contains(0x07) {
                totalDistance += Int(try sub.int32(0x07))
            }
        }
        return Parsed(totalSteps: totalSteps, totalCalories: totalCalories, totalDistance: totalDistance)
    }
}
