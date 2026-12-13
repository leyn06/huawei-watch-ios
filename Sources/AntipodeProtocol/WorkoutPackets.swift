// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Workout.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x17): the actual workout
// history — summary counts, per-workout totals, per-second/per-sample
// sensor data, running/swimming pace blocks, SpO2 blocks, interval
// "sections", a capability flag, and a watch-initiated heart-rate push.
//
// `Commands.swift`'s `WorkoutCommand` enum previously carried only
// `workoutCount`/`workoutTotals` with a comment claiming the other
// packet families "don't carry their own distinct id constants
// upstream beyond the service id". Having now read `Workout.java`
// directly, that comment was wrong: `WorkoutData` (0x0A), `WorkoutPace`
// (0x0C), `WorkoutSwimSegments` (0x0E), `WorkoutSpO2` (0x14),
// `WorkoutCapability` (0x15), `WorkoutSections` (0x16) and
// `NotifyHeartRate` (0x17) each declare their own `id` constant exactly
// like `WorkoutCount`/`WorkoutTotals` do. This file's companion edit to
// `Commands.swift` corrects that in place (see the `Resolved` note
// there) rather than silently dropping the old comment.
//
// Two of those ids — `WorkoutCapability.id` and `NotifyHeartRate.id` —
// are declared `int` upstream rather than `byte` like every sibling in
// this file (the same `int`-vs-`byte` id-type quirk already flagged for
// `MusicControl.UploadMusicFileInfo.id`). Both values still fit in a
// byte, so this is cosmetic for the port, but worth recording as the
// *third* instance of that pattern.
//
// `NotifyHeartRate.id == 0x17` is numerically identical to `Workout.id`
// itself. Confirmed from source to be a coincidence of two separate,
// unrelated numbering spaces (the service-id byte and this service's
// own command-id byte), the same conclusion already reached for
// `OTA.SetStatus`'s earlier id collision — not a copy-paste bug, and
// not treated as one here.
//
// `WorkoutData.Response`'s inner-data bitmap defaulting
// (`innerBitmap`/`innerDataLength` default to `0x01FF`/`13` when tags
// `0x09`/`0x08` are both absent) is gated upstream by
// `paramsProvider.isAW()` — a connection-layer device-type check this
// project has no equivalent of (Antipode's protocol layer has no
// session/connection-state object at all, by design: see the project's
// scope notes elsewhere). Rather than silently guessing one answer,
// `WorkoutDataResponse.parse` below takes `isAWDevice` as an explicit
// caller-supplied parameter, so the caller — which *does* know what
// kind of device it's talking to — makes the call upstream makes
// implicitly.
//
// `WorkoutData.Response` is the first binary, non-TLV-tag-addressed
// payload in this project: a fixed 14-byte header followed by
// `dataCount` fixed-width samples, each sample's shape chosen by a
// shared 10-bit outer bitmap (with one bit, index 6, itself expanding
// into a second, 23-bit inner bitmap of finer-grained fields). This
// mirrors the per-minute step-history bitmap in `FitnessHistory.swift`
// in spirit (manual cursor over a plain `[UInt8]`, big-endian,
// validated-length-first) but is laid out with fixed per-field byte
// widths rather than FitnessHistory's "1 byte if small, 2 if not"
// shape, so it gets its own small cursor type below rather than
// reusing that file's bit-walking helpers.

import Foundation

/// `Workout.id` upstream.
public enum WorkoutService {
    public static let id: UInt8 = 0x17
}

// MARK: - WorkoutCount (command 0x07)

/// `Workout.WorkoutCount.Request` upstream.
public enum WorkoutCountRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutCount.rawValue

    public static func payload(start: Int32, end: Int32) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV()
                .put(0x03, start)
                .put(0x04, end)
            )
            .serialize()
    }
}

/// `Workout.WorkoutCount.Response.WorkoutNumbers` upstream — one
/// recorded workout's record counts, as listed by `WorkoutCount`.
/// `trajectoriesData`/`divingData` are upstream's own byte fields, kept
/// as `Int8` for type fidelity even though upstream's own comment says
/// only 0/1 are ever observed (1 meaning "data is present": for
/// `trajectoriesData`, a `_gps.bin`/`_pdr.bin` file exists; `divingData`
/// is diving-related but upstream itself says it doesn't yet know how
/// to use it).
public struct WorkoutNumbersEntry: Equatable {
    /// `subContainerTlv.serialize()` upstream — this one workout-number
    /// entry's own sub-container, re-serialized.
    public let rawData: [UInt8]
    public let workoutNumber: Int16
    public let dataCount: Int16
    public let paceCount: Int16
    public let segmentsCount: Int16
    public let spO2Count: Int16
    public let sectionsCount: Int16
    public let trajectoriesData: Int8
    public let divingData: Int8
}

/// `Workout.WorkoutCount.Response` upstream.
public struct WorkoutCountResponse: Equatable {
    public let error: Int?
    public let count: Int16
    public let workoutNumbers: [WorkoutNumbersEntry]

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutCountResponse {
        if tlv.contains(0x7F) {
            return WorkoutCountResponse(
                error: try tlv.asInteger(0x7F),
                count: 0,
                workoutNumbers: []
            )
        }

        let container = try tlv.object(0x81)
        let count = try container.int16(0x02)
        if count == 0 {
            return WorkoutCountResponse(error: nil, count: count, workoutNumbers: [])
        }

        var entries: [WorkoutNumbersEntry] = []
        for subContainer in container.objects(0x85) {
            entries.append(WorkoutNumbersEntry(
                rawData: subContainer.serialize(),
                workoutNumber: try subContainer.int16(0x06),
                dataCount: try subContainer.int16(0x07),
                paceCount: try subContainer.int16(0x08),
                segmentsCount: subContainer.contains(0x09) ? try subContainer.int16(0x09) : 0,
                spO2Count: subContainer.contains(0x0C) ? try subContainer.int16(0x0C) : 0,
                sectionsCount: subContainer.contains(0x0D) ? try subContainer.int16(0x0D) : 0,
                trajectoriesData: subContainer.contains(0x0E) ? Int8(bitPattern: try subContainer.byte(0x0E)) : 0,
                divingData: subContainer.contains(0x0F) ? Int8(bitPattern: try subContainer.byte(0x0F)) : 0
            ))
        }
        return WorkoutCountResponse(error: nil, count: count, workoutNumbers: entries)
    }
}

// MARK: - WorkoutTotals (command 0x08)

/// `Workout.huaweiIdToKey` upstream: the small set of numeric ids the
/// watch sends inside `WorkoutTotals.Response`'s repeated `0xE7`
/// sub-objects that Gadgetbridge actually recognizes. Any other numeric
/// id encountered there is silently dropped, matching upstream's own
/// `if (key != null)` guard.
let workoutHuaweiIdToKey: [Int: String] = [
    300_010_027: "waterType",
    300_010_024: "avgDepth",
    300_010_037: "postureType",
]

/// `Workout.WorkoutTotals.Request` upstream.
public enum WorkoutTotalsRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutTotals.rawValue

    public static func payload(number: Int16) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV().put(0x02, number))
            .serialize()
    }
}

/// `Workout.WorkoutTotals.Response` upstream: the large flat per-workout
/// summary. Every field beyond `number` is independently guarded
/// upstream (`container.contains(tag)`) and keeps its own
/// upstream-declared default when absent — including three genuinely
/// nullable fields (`elevationGain`/`elevationLoss`/`maxAltitude`/
/// `minAltitude` are `Integer`, not `int`, upstream) modeled here as
/// `Int32?` rather than defaulting to a sentinel.
///
/// Tag gaps confirmed present in the source (not omissions in this
/// port): `0x0A`, `0x0F`, `0x13`, `0x1E`-`0x1F`, `0x21`-`0x23`, and the
/// long `0x25`-`0x4F` run before the run-pace-zone block.
public struct WorkoutTotalsResponse: Equatable {
    public let error: Int?
    /// `container.serialize()` upstream — the whole `0x81` container,
    /// re-serialized, kept alongside the parsed fields below.
    public let rawData: [UInt8]

    public let number: Int16
    public let status: Int8
    public let startTime: Int32
    public let endTime: Int32
    public let calories: Int32
    public let distance: Int32
    public let stepCount: Int32
    public let totalTime: Int32
    public let elevationGain: Int32?
    /// Declared `byte` upstream — signed, range -128...127 — despite
    /// representing a heart-rate peak in bpm, a quantity that
    /// routinely exceeds 127 during real exercise. Confirmed from
    /// source: `minHeartRatePeak`/`maxHeartRatePeak` are assigned
    /// directly from `hrData[0]`/`hrData[1]` with no `& 0xFF` masking,
    /// so a genuine peak above 127 would silently wrap negative on the
    /// wire, not just in this port. Kept as `Int8` to match exactly;
    /// not widened to hide what upstream itself would do.
    public let minHeartRatePeak: Int8
    public let maxHeartRatePeak: Int8
    public let workoutLoad: Int32
    public let workoutAerobicEffect: Int32
    public let maxMET: Int32
    public let recoveryTime: Int16
    public let duration: Int32
    public let type: Int8
    public let swimType: Int8
    public let strokes: Int16
    public let avgStrokeRate: Int16
    public let poolLength: Int16
    public let laps: Int16
    public let avgSwolf: Int16
    public let elevationLoss: Int32?
    public let maxAltitude: Int32?
    public let minAltitude: Int32?
    public let workoutAnaerobicEffect: Int8
    public let hrZoneType: Int8
    public let runPaceZone1Min: Int16
    public let runPaceZone2Min: Int16
    public let runPaceZone3Min: Int16
    public let runPaceZone4Min: Int16
    public let runPaceZone5Min: Int16
    public let runPaceZone5Max: Int16
    public let runPaceZone1Time: Int16
    public let runPaceZone2Time: Int16
    public let runPaceZone3Time: Int16
    public let runPaceZone4Time: Int16
    public let runPaceZone5Time: Int16
    public let longestStreak: Int
    public let tripped: Int
    public let algType: Int8
    /// Declared `int` upstream despite only ever being populated from
    /// the 2-byte `0x63` tag (`getShort`, Java-widened on assignment) —
    /// kept here as the widened `Int`, not `Int16`, to match the
    /// upstream field's own declared width.
    public let trainingPoints: Int
    public let recoveryHeartRates: [UInt8]?
    public let additionalValues: [String: String]

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutTotalsResponse {
        if tlv.contains(0x7F) {
            return WorkoutTotalsResponse(
                error: try tlv.asInteger(0x7F), rawData: [], number: 0, status: -1,
                startTime: 0, endTime: 0, calories: -1, distance: -1, stepCount: -1,
                totalTime: -1, elevationGain: nil, minHeartRatePeak: 0, maxHeartRatePeak: 0,
                workoutLoad: 0, workoutAerobicEffect: 0, maxMET: 0, recoveryTime: 0,
                duration: -1, type: -1, swimType: -1, strokes: -1, avgStrokeRate: -1,
                poolLength: -1, laps: -1, avgSwolf: -1, elevationLoss: nil, maxAltitude: nil,
                minAltitude: nil, workoutAnaerobicEffect: -1, hrZoneType: -1,
                runPaceZone1Min: -1, runPaceZone2Min: -1, runPaceZone3Min: -1,
                runPaceZone4Min: -1, runPaceZone5Min: -1, runPaceZone5Max: -1,
                runPaceZone1Time: -1, runPaceZone2Time: -1, runPaceZone3Time: -1,
                runPaceZone4Time: -1, runPaceZone5Time: -1, longestStreak: -1, tripped: -1,
                algType: 0, trainingPoints: -1, recoveryHeartRates: nil, additionalValues: [:]
            )
        }

        let container = try tlv.object(0x81)

        var minHeartRatePeak: Int8 = 0
        var maxHeartRatePeak: Int8 = 0
        if container.contains(0x0C) {
            let hrData = try container.bytes(0x0C)
            minHeartRatePeak = Int8(bitPattern: hrData[0])
            maxHeartRatePeak = Int8(bitPattern: hrData[1])
        }

        var additionalValues: [String: String] = [:]
        for subTlv in container.objects(0xE7) {
            if subTlv.contains(0x68) && subTlv.contains(0x69) {
                let tag = try subTlv.asInteger(0x68)
                let value = try subTlv.string(0x69) // The watch returns this value always as string.
                if let key = workoutHuaweiIdToKey[tag] {
                    additionalValues[key] = value
                }
            }
        }

        return WorkoutTotalsResponse(
            error: nil,
            rawData: container.serialize(),
            number: try container.int16(0x02),
            status: container.contains(0x03) ? Int8(bitPattern: try container.byte(0x03)) : -1,
            startTime: try container.int32(0x04),
            endTime: try container.int32(0x05),
            calories: container.contains(0x06) ? try container.int32(0x06) : -1,
            distance: container.contains(0x07) ? try container.int32(0x07) : -1,
            stepCount: container.contains(0x08) ? try container.int32(0x08) : -1,
            totalTime: container.contains(0x09) ? try container.int32(0x09) : -1,
            elevationGain: container.contains(0x0B) ? try container.int32(0x0B) : nil,
            minHeartRatePeak: minHeartRatePeak,
            maxHeartRatePeak: maxHeartRatePeak,
            workoutLoad: container.contains(0x0D) ? try container.int32(0x0D) : 0,
            workoutAerobicEffect: container.contains(0x0E) ? try container.int32(0x0E) : 0,
            maxMET: container.contains(0x10) ? try container.int32(0x10) : 0,
            recoveryTime: container.contains(0x11) ? try container.int16(0x11) : 0,
            duration: container.contains(0x12) ? try container.int32(0x12) : -1,
            type: container.contains(0x14) ? Int8(bitPattern: try container.byte(0x14)) : -1,
            swimType: container.contains(0x15) ? Int8(bitPattern: try container.byte(0x15)) : -1,
            strokes: container.contains(0x16) ? try container.int16(0x16) : -1,
            avgStrokeRate: container.contains(0x17) ? try container.int16(0x17) : -1,
            poolLength: container.contains(0x18) ? try container.int16(0x18) : -1,
            laps: container.contains(0x19) ? try container.int16(0x19) : -1,
            avgSwolf: container.contains(0x1A) ? try container.int16(0x1A) : -1,
            elevationLoss: container.contains(0x1B) ? try container.int32(0x1B) : nil,
            maxAltitude: container.contains(0x1C) ? try container.int32(0x1C) : nil,
            minAltitude: container.contains(0x1D) ? try container.int32(0x1D) : nil,
            workoutAnaerobicEffect: container.contains(0x20) ? Int8(bitPattern: try container.byte(0x20)) : -1,
            hrZoneType: container.contains(0x24) ? Int8(bitPattern: try container.byte(0x24)) : -1,
            runPaceZone1Min: container.contains(0x50) ? try container.int16(0x50) : -1,
            runPaceZone2Min: container.contains(0x51) ? try container.int16(0x51) : -1,
            runPaceZone3Min: container.contains(0x52) ? try container.int16(0x52) : -1,
            runPaceZone4Min: container.contains(0x53) ? try container.int16(0x53) : -1,
            runPaceZone5Min: container.contains(0x54) ? try container.int16(0x54) : -1,
            runPaceZone5Max: container.contains(0x55) ? try container.int16(0x55) : -1,
            runPaceZone1Time: container.contains(0x56) ? try container.int16(0x56) : -1,
            runPaceZone2Time: container.contains(0x57) ? try container.int16(0x57) : -1,
            runPaceZone3Time: container.contains(0x58) ? try container.int16(0x58) : -1,
            runPaceZone4Time: container.contains(0x59) ? try container.int16(0x59) : -1,
            runPaceZone5Time: container.contains(0x5A) ? try container.int16(0x5A) : -1,
            longestStreak: container.contains(0x5B) ? try container.asInteger(0x5B) : -1,
            tripped: container.contains(0x5C) ? try container.asInteger(0x5C) : -1,
            algType: container.contains(0x5D) ? Int8(bitPattern: try container.byte(0x5D)) : 0,
            trainingPoints: container.contains(0x63) ? Int(try container.int16(0x63)) : -1,
            recoveryHeartRates: container.contains(0x66) ? try container.bytes(0x66) : nil,
            additionalValues: additionalValues
        )
    }
}

// MARK: - WorkoutData (command 0x0A)

/// Thrown by `WorkoutDataResponse.parse` wherever upstream's
/// `LengthMismatchException` is thrown — always with upstream's own
/// message text, kept verbatim for anyone cross-referencing logs
/// against Gadgetbridge's.
public struct WorkoutLengthMismatchError: Error, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// `Workout.WorkoutData.Request` upstream.
public enum WorkoutDataRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutData.rawValue

    public static func payload(workoutNumber: Int16, dataNumber: Int16, newSteps: Bool) -> [UInt8] {
        let data = HuaweiTLV()
            .put(0x02, workoutNumber)
            .put(0x03, dataNumber)
        if newSteps {
            data.put(0x06, UInt8(1))
        }
        data.put(0x07) // Bare marker tag, sent unconditionally.
        return HuaweiTLV().put(0x81, object: data).serialize()
    }
}

/// `Workout.WorkoutData.Response.Header` upstream: the fixed 14-byte
/// header preceding the per-sample data. Not TLV-tagged at all — read
/// as a flat big-endian binary record from the `0x04`-tagged bytes.
public struct WorkoutDataHeader: Equatable {
    public let workoutNumber: Int16
    public let dataNumber: Int16
    public let timestamp: Int32
    public let interval: Int8
    public let dataCount: Int16
    public let dataLength: Int8
    /// Bit-tested, not arithmetic — see `WorkoutDataResponse.parse`,
    /// which converts this to its raw bit pattern before testing bits.
    public let bitmap: Int16
}

/// `Workout.WorkoutData.Response.Data` upstream — one sample's worth of
/// sensor fields, selected by `WorkoutDataHeader.bitmap`'s 10 bits
/// (bit 6 expands into the finer-grained inner-bitmap fields below).
/// Every field keeps upstream's own sentinel default (`-1`, or `0.0`
/// for the four float fields) rather than becoming `nil`, matching
/// upstream's own non-nullable primitive fields exactly; only
/// `altitude` is upstream's own nullable `Integer` and `unknownData`
/// its own nullable `byte[]`.
public struct WorkoutDataSample: Equatable {
    /// **Not** the unconsumed remainder of this sample, and **not**
    /// scoped to the inner-data sub-parse either: confirmed from source
    /// that both assignment sites (`parseTlv`'s outer per-sample loop
    /// default, and `parseInnerData`'s own trailing check) write
    /// `this.tlv.serialize()` — `this` being the `Response` instance in
    /// both cases — i.e. the *entire top-level response TLV*,
    /// re-serialized, dumped here apparently for later offline
    /// debugging. Preserved exactly; this is very likely not what a
    /// caller would guess from the field's name.
    public var unknownData: [UInt8]? = nil

    public var heartRate: Int8 = -1
    public var speed: Int16 = -1
    public var stepRate: Int8 = -1

    public var cadence: Int16 = -1
    public var stepLength: Int16 = -1
    public var groundContactTime: Int16 = -1
    public var impact: Int8 = -1
    public var swingAngle: Int16 = -1
    public var foreFootLanding: Int8 = -1
    public var midFootLanding: Int8 = -1
    public var backFootLanding: Int8 = -1
    public var eversionAngle: Int8 = -1
    public var hangTime: Int16 = -1
    public var impactHangRate: Int16 = -1
    public var rideCadence: Int8 = -1
    public var ap: Float = 0.0
    public var vo: Float = 0.0
    public var gtb: Float = 0.0
    public var vr: Float = 0.0
    public var ceiling: Int8 = -1
    public var temp: Int8 = -1
    public var spo2: Int8 = -1
    public var cns: Int16 = -1

    public var swolf: Int16 = -1
    public var strokeRate: Int16 = -1

    public var calories: Int16 = -1
    public var cyclingPower: Int16 = -1
    public var frequency: Int16 = -1
    public var altitude: Int32? = nil

    /// Computed as `header.timestamp + header.interval * sampleIndex`.
    public var timestamp: Int = -1
}

/// `Workout.WorkoutData.Response` upstream.
public struct WorkoutDataResponse: Equatable {
    public let error: Int?
    public let workoutNumber: Int16
    public let dataNumber: Int16
    public let rawHeader: [UInt8]
    public let rawData: [UInt8]
    public let innerBitmap: Int
    public let innerDataLength: Int
    public let header: WorkoutDataHeader?
    public let dataList: [WorkoutDataSample]

    /// `Workout.WorkoutData.Response.bitmapLengths` upstream: per-bit
    /// byte widths for the 10 outer bitmap fields. Index 6's own entry
    /// (`-1`) is a placeholder never actually read — the parse loop
    /// special-cases index 6 to add `innerDataLength` instead, exactly
    /// as upstream does — kept here only so the array's shape matches
    /// upstream's literal source line for anyone cross-referencing it.
    static let bitmapLengths: [Int8] = [1, 2, 1, 2, 2, 4, -1, 2, 2, 2]

    /// `Workout.WorkoutData.Response.innerBitmapLengths` upstream:
    /// per-bit byte widths for the 23 inner-data fields. Bits 20-22
    /// have real widths here (2, 1, 2) but **no corresponding case** in
    /// `parseInnerData` below — see that function's doc comment for why
    /// that's a latent upstream bug, transcribed as-is.
    static let innerBitmapLengths: [Int8] = [
        2, 2, 2, 1, 2, 1, 1, 1, 1, 2, 2, 1, 2, 2, 2, 2, 1, 1, 1, 2, 2, 1, 2,
    ]

    /// Re-parses a standalone `WorkoutData.Response` from raw TLV bytes
    /// — `Workout.WorkoutData.Response(byte[] rawData)` upstream, a
    /// convenience constructor for re-parsing previously-saved raw
    /// packet bytes rather than a freshly-received `HuaweiTLV`.
    public static func parse(rawTLVBytes: [UInt8], isAWDevice: Bool) throws -> WorkoutDataResponse {
        try parse(HuaweiTLV().parse(rawTLVBytes), isAWDevice: isAWDevice)
    }

    /// - Parameter isAWDevice: Upstream's `paramsProvider.isAW()`. Only
    ///   consulted when both tags `0x08` (`innerDataLength`) and `0x09`
    ///   (`innerBitmap`) are absent from the response; in that case an
    ///   AW device is assumed to use bitmap `0x01FF`/length `13`
    ///   ("this seems to be the default", per upstream's own comment),
    ///   and any other device is assumed to have no inner data at all
    ///   (matching the `0`/`0` field defaults both this port and
    ///   upstream fall back to otherwise).
    public static func parse(_ tlv: HuaweiTLV, isAWDevice: Bool) throws -> WorkoutDataResponse {
        if tlv.contains(0x7F) {
            return WorkoutDataResponse(
                error: try tlv.asInteger(0x7F), workoutNumber: 0, dataNumber: 0,
                rawHeader: [], rawData: [], innerBitmap: 0, innerDataLength: 0,
                header: nil, dataList: []
            )
        }

        let container = try tlv.object(0x81)
        let workoutNumber = try container.int16(0x02)
        let dataNumber = try container.int16(0x03)
        let rawHeader = try container.bytes(0x04)
        let rawData = try container.bytes(0x05) // TODO upstream: not sure if 5 can also be omitted.

        var innerDataLength = 0
        if container.contains(0x08) {
            innerDataLength = try container.asInteger(0x08)
        } else if isAWDevice {
            // NOTE upstream: bitmap 0x01FF and length 13 only true for AW devices.
            innerDataLength = 13
        }

        var innerBitmap = 0
        if container.contains(0x09) {
            innerBitmap = try container.asInteger(0x09)
        } else if isAWDevice {
            innerBitmap = 0x01FF // This seems to be the default.
        }

        guard rawHeader.count == 14 else {
            throw WorkoutLengthMismatchError("Workout data header length mismatch.")
        }

        var headerCursor = WorkoutDataCursor(bytes: rawHeader)
        let header = WorkoutDataHeader(
            workoutNumber: headerCursor.readInt16BE(),
            dataNumber: headerCursor.readInt16BE(),
            timestamp: headerCursor.readInt32BE(),
            interval: headerCursor.readInt8(),
            dataCount: headerCursor.readInt16BE(),
            dataLength: headerCursor.readInt8(),
            bitmap: headerCursor.readInt16BE()
        )

        // Check data lengths from header.
        guard Int(header.dataCount) * Int(header.dataLength) == rawData.count else {
            throw WorkoutLengthMismatchError("Workout data length mismatch with header.")
        }

        // Calculate inner data length.
        var calcInnerDataLength = 0
        for i in 0..<innerBitmapLengths.count {
            if (innerBitmap & (1 << i)) != 0 {
                calcInnerDataLength += Int(innerBitmapLengths[i])
            }
        }
        guard calcInnerDataLength <= innerDataLength else {
            throw WorkoutLengthMismatchError("Workout data innerDataLength incorrect")
        }

        // Check data lengths from bitmap.
        let bitmapBits = UInt16(bitPattern: header.bitmap)
        var sampleLength = 0
        for i in 0..<bitmapLengths.count {
            if (bitmapBits & (1 << i)) != 0 {
                if i == 6 {
                    sampleLength += innerDataLength
                } else {
                    sampleLength += Int(bitmapLengths[i])
                }
            }
        }
        sampleLength *= Int(header.dataCount)
        guard sampleLength == rawData.count else {
            throw WorkoutLengthMismatchError("Workout data length mismatch with bitmap.")
        }

        var dataList: [WorkoutDataSample] = []
        var cursor = WorkoutDataCursor(bytes: rawData)
        for i in 0..<Int(header.dataCount) {
            var sample = WorkoutDataSample()
            sample.timestamp = Int(header.timestamp) + Int(header.interval) * i

            for j in 0..<bitmapLengths.count {
                guard (bitmapBits & (1 << j)) != 0 else { continue }
                switch j {
                case 0:
                    sample.heartRate = cursor.readInt8()
                case 1:
                    sample.speed = cursor.readInt16BE()
                case 2:
                    sample.stepRate = cursor.readInt8()
                case 3:
                    sample.swolf = cursor.readInt16BE()
                case 4:
                    sample.strokeRate = cursor.readInt16BE()
                case 5:
                    sample.altitude = cursor.readInt32BE()
                case 6:
                    if innerDataLength > 0 {
                        let innerRawData = cursor.readBytes(innerDataLength)
                        parseInnerData(innerRawData, into: &sample, innerBitmap: innerBitmap, tlvBytes: tlv.serialize())
                    }
                case 7:
                    sample.calories = cursor.readInt16BE()
                case 8:
                    sample.frequency = cursor.readInt16BE()
                case 9:
                    sample.cyclingPower = cursor.readInt16BE()
                default:
                    // Dead code upstream too: bitmapLengths has exactly
                    // 10 entries and cases 0-9 above are exhaustive, so
                    // this loop's `j` never reaches a value that would
                    // hit this branch. Kept only because upstream keeps
                    // it (and because a non-enum Swift switch needs a
                    // default case regardless).
                    sample.unknownData = tlv.serialize()
                    cursor.skip(Int(bitmapLengths[j]))
                }
            }
            dataList.append(sample)
        }

        return WorkoutDataResponse(
            error: nil, workoutNumber: workoutNumber, dataNumber: dataNumber,
            rawHeader: rawHeader, rawData: rawData, innerBitmap: innerBitmap,
            innerDataLength: innerDataLength, header: header, dataList: dataList
        )
    }

    /// `Workout.WorkoutData.Response.parseInnerData` upstream.
    ///
    /// **Latent upstream bug, transcribed exactly, not fixed:** bits
    /// 20, 21 and 22 of `innerBitmap` each have a real byte width in
    /// `innerBitmapLengths` (2, 1, 2) and the per-sample length
    /// validation in `parse` above counts those bytes if those bits are
    /// set — but this switch has **no case for 20/21/22** (upstream
    /// comments them out: "cycle analog power" / "Unknown" / "cycle
    /// analog cadence"). If a real device ever sets one of those bits,
    /// this function silently consumes **zero** bytes for it via the
    /// `default: break` below, while the length check upstream (and in
    /// `parse` above) already assumed those bytes were present and
    /// accounted for — leaving every subsequent inner field in that
    /// sample's inner-data blob mis-aligned by however many bytes were
    /// skipped. No device capturing those bits has been observed yet,
    /// so this is recorded rather than "fixed" (fixing it would mean
    /// guessing a byte layout upstream itself never committed to).
    private static func parseInnerData(_ innerRawData: [UInt8], into sample: inout WorkoutDataSample, innerBitmap: Int, tlvBytes: [UInt8]) {
        var cursor = WorkoutDataCursor(bytes: innerRawData)

        for k in 0..<innerBitmapLengths.count {
            guard (innerBitmap & (1 << k)) != 0 else { continue }
            switch k {
            case 0:
                sample.cadence = cursor.readInt16BE()
            case 1:
                sample.stepLength = cursor.readInt16BE()
            case 2:
                sample.groundContactTime = cursor.readInt16BE()
            case 3:
                sample.impact = cursor.readInt8()
            case 4:
                sample.swingAngle = cursor.readInt16BE()
            case 5:
                sample.foreFootLanding = cursor.readInt8()
            case 6:
                sample.midFootLanding = cursor.readInt8()
            case 7:
                sample.backFootLanding = cursor.readInt8()
            case 8:
                sample.eversionAngle = cursor.readInt8()
            case 9:
                sample.hangTime = cursor.readInt16BE()
            case 10:
                sample.impactHangRate = cursor.readInt16BE()
            case 11:
                sample.rideCadence = cursor.readInt8()
            case 12:
                sample.ap = Float(cursor.readInt16BE()) / 10.0
            case 13:
                sample.vo = Float(cursor.readInt16BE()) / 10.0
            case 14:
                sample.gtb = Float(cursor.readInt16BE()) / 100.0
            case 15:
                sample.vr = Float(cursor.readInt16BE()) / 10.0
            case 16:
                sample.ceiling = cursor.readInt8()
            case 17:
                sample.temp = cursor.readInt8()
            case 18:
                sample.spo2 = cursor.readInt8()
            case 19:
                sample.cns = cursor.readInt16BE()
            // case 20: cycle analog power (commented out upstream too)
            // case 21: unknown (commented out upstream too)
            // case 22: cycle analog cadence (commented out upstream too)
            default:
                break
            }
        }
        if cursor.remaining > 0 {
            sample.unknownData = tlvBytes
        }
    }
}

/// A minimal big-endian byte cursor for `WorkoutDataResponse`'s raw
/// (non-TLV) header and sample parsing — this project's first packet
/// family that isn't addressed by TLV tags at this layer. Mirrors
/// Java's default-order (`ByteBuffer`'s default is big-endian)
/// `get()`/`getShort()`/`getInt()`. Upstream performs **no** per-read
/// bounds checking inside its parsing loops — it relies entirely on
/// the three upfront length validations in `parse` above — so, to
/// match that exactly, these reads are unchecked too and will trap on
/// malformed input that somehow bypasses those validations, the same
/// way Java's own unguarded `ByteBuffer` reads would throw an uncaught
/// `BufferUnderflowException` in that situation.
private struct WorkoutDataCursor {
    let bytes: [UInt8]
    var offset: Int = 0

    var remaining: Int { bytes.count - offset }

    mutating func readUInt8() -> UInt8 {
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func readInt8() -> Int8 {
        Int8(bitPattern: readUInt8())
    }

    mutating func readInt16BE() -> Int16 {
        let hi = UInt16(readUInt8())
        let lo = UInt16(readUInt8())
        return Int16(bitPattern: (hi << 8) | lo)
    }

    mutating func readInt32BE() -> Int32 {
        let b0 = UInt32(readUInt8())
        let b1 = UInt32(readUInt8())
        let b2 = UInt32(readUInt8())
        let b3 = UInt32(readUInt8())
        return Int32(bitPattern: (b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }

    mutating func readBytes(_ count: Int) -> [UInt8] {
        defer { offset += count }
        return Array(bytes[offset..<(offset + count)])
    }

    mutating func skip(_ count: Int) {
        offset += count
    }
}

// MARK: - WorkoutPace (command 0x0C)

/// `Workout.WorkoutPace.Request` upstream.
public enum WorkoutPaceRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutPace.rawValue

    public static func payload(workoutNumber: Int16, paceNumber: Int16) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV()
                .put(0x02, workoutNumber)
                .put(0x08, paceNumber)
            )
            .serialize()
    }
}

/// `Workout.WorkoutPace.Response.Block` upstream. `hasCorrection`
/// mirrors upstream's own "does this optional field have a value"
/// companion boolean — a shape not otherwise seen in this project's
/// ports so far (elsewhere, presence is either a plain default or an
/// `Optional`), kept as its own paired boolean rather than folded into
/// an `Int16?` to match upstream's own modeling exactly.
public struct WorkoutPaceBlock: Equatable {
    public let distance: Int16
    public let type: Int8
    public let pace: Int32
    public let pointIndex: Int16
    public let correction: Int16
    public let hasCorrection: Bool
}

/// `Workout.WorkoutPace.Response` upstream.
public struct WorkoutPaceResponse: Equatable {
    public let error: Int?
    public let workoutNumber: Int16
    public let paceNumber: Int16
    public let blocks: [WorkoutPaceBlock]

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutPaceResponse {
        if tlv.contains(0x7F) {
            return WorkoutPaceResponse(error: try tlv.asInteger(0x7F), workoutNumber: 0, paceNumber: 0, blocks: [])
        }

        let container = try tlv.object(0x81)
        let workoutNumber = try container.int16(0x02)
        let paceNumber = try container.int16(0x08)

        var blocks: [WorkoutPaceBlock] = []
        for blockTlv in container.objects(0x83) {
            blocks.append(WorkoutPaceBlock(
                distance: try blockTlv.int16(0x04),
                type: Int8(bitPattern: try blockTlv.byte(0x05)),
                pace: try blockTlv.int32(0x06),
                pointIndex: blockTlv.contains(0x07) ? try blockTlv.int16(0x07) : 0,
                correction: blockTlv.contains(0x09) ? try blockTlv.int16(0x09) : 0,
                hasCorrection: blockTlv.contains(0x09)
            ))
        }
        return WorkoutPaceResponse(error: nil, workoutNumber: workoutNumber, paceNumber: paceNumber, blocks: blocks)
    }
}

// MARK: - WorkoutSwimSegments (command 0x0E)

/// `Workout.WorkoutSwimSegments.Request` upstream.
public enum WorkoutSwimSegmentsRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutSwimSegments.rawValue

    public static func payload(workoutNumber: Int16, segmentNumber: Int16) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV()
                .put(0x02, workoutNumber)
                .put(0x08, segmentNumber)
            )
            .serialize()
    }
}

/// `Workout.WorkoutSwimSegments.Response.Block` upstream — the same
/// `distance`/`type`/`pace`/`pointIndex` shape as `WorkoutPaceBlock`
/// plus swim-specific fields; kept as its own type rather than
/// composed with `WorkoutPaceBlock` since upstream declares two wholly
/// separate `Block` classes with no shared base.
public struct WorkoutSwimSegmentsBlock: Equatable {
    public let distance: Int16
    public let type: Int8
    public let pace: Int32
    public let pointIndex: Int16
    public let segment: Int16
    public let swimType: Int8
    public let strokes: Int16
    public let avgSwolf: Int16
    public let time: Int32
}

/// `Workout.WorkoutSwimSegments.Response` upstream.
public struct WorkoutSwimSegmentsResponse: Equatable {
    public let error: Int?
    public let workoutNumber: Int16
    public let segmentNumber: Int16
    public let blocks: [WorkoutSwimSegmentsBlock]

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutSwimSegmentsResponse {
        if tlv.contains(0x7F) {
            return WorkoutSwimSegmentsResponse(error: try tlv.asInteger(0x7F), workoutNumber: 0, segmentNumber: 0, blocks: [])
        }

        let container = try tlv.object(0x81)
        let workoutNumber = try container.int16(0x02)
        let segmentNumber = try container.int16(0x08)

        var blocks: [WorkoutSwimSegmentsBlock] = []
        for blockTlv in container.objects(0x83) {
            blocks.append(WorkoutSwimSegmentsBlock(
                distance: try blockTlv.int16(0x04),
                type: Int8(bitPattern: try blockTlv.byte(0x05)),
                pace: try blockTlv.int32(0x06),
                pointIndex: blockTlv.contains(0x07) ? try blockTlv.int16(0x07) : 0,
                segment: blockTlv.contains(0x09) ? try blockTlv.int16(0x09) : -1,
                swimType: blockTlv.contains(0x0A) ? Int8(bitPattern: try blockTlv.byte(0x0A)) : -1,
                strokes: blockTlv.contains(0x0B) ? try blockTlv.int16(0x0B) : -1,
                avgSwolf: blockTlv.contains(0x0C) ? try blockTlv.int16(0x0C) : -1,
                time: blockTlv.contains(0x0D) ? try blockTlv.int32(0x0D) : -1
            ))
        }
        return WorkoutSwimSegmentsResponse(error: nil, workoutNumber: workoutNumber, segmentNumber: segmentNumber, blocks: blocks)
    }
}

// MARK: - WorkoutSpO2 (command 0x14)

/// `Workout.WorkoutSpO2.Request` upstream. Unlike `WorkoutPace`/
/// `WorkoutSwimSegments`'s requests (nested in a `0x81` container),
/// this one is flat at the top level — confirmed from source, not an
/// inconsistency introduced by this port.
public enum WorkoutSpO2Request {
    public static let commandId: UInt8 = WorkoutCommand.workoutSpO2.rawValue

    public static func payload(workoutNumber: Int16, spO2Number: Int16) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, workoutNumber)
            .put(0x02, spO2Number)
            .put(0x03) // Bare marker tag.
            .serialize()
    }
}

/// `Workout.WorkoutSpO2.Response.Block` upstream.
public struct WorkoutSpO2Block: Equatable {
    public let interval: Int
    public let value: Int
}

/// `Workout.WorkoutSpO2.Response` upstream. `spO2Number1`/
/// `spO2Number2` keep upstream's own `//TODO: meaning of this field`
/// comment — both are read unconditionally, so a response genuinely
/// lacking either tag throws rather than silently defaulting.
public struct WorkoutSpO2Response: Equatable {
    public let error: Int?
    public let spO2Number1: Int16
    public let spO2Number2: Int16
    public let blocks: [WorkoutSpO2Block]

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutSpO2Response {
        if tlv.contains(0x7F) {
            return WorkoutSpO2Response(error: try tlv.asInteger(0x7F), spO2Number1: 0, spO2Number2: 0, blocks: [])
        }

        let spO2Number1 = try tlv.int16(0x01)
        let spO2Number2 = try tlv.int16(0x02)
        let container = try tlv.object(0x83)

        var blocks: [WorkoutSpO2Block] = []
        for blockTlv in container.objects(0x84) {
            blocks.append(WorkoutSpO2Block(
                interval: blockTlv.contains(0x05) ? try blockTlv.asInteger(0x05) : -1,
                value: blockTlv.contains(0x06) ? try blockTlv.asInteger(0x06) : -1
            ))
        }
        return WorkoutSpO2Response(error: nil, spO2Number1: spO2Number1, spO2Number2: spO2Number2, blocks: blocks)
    }
}

// MARK: - WorkoutCapability (command 0x15)

/// `Workout.WorkoutCapability.Request` upstream — a bare marker tag,
/// no value.
public enum WorkoutCapabilityRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutCapability.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `Workout.WorkoutCapability.Response` upstream. The **only** Response
/// type in this entire file with no `0x7F` error-code handling at all
/// — confirmed from source, not an omission in this port: upstream
/// just reads `flags` if tag `0x01` is present and leaves
/// `supportNewStep` at its `false` default otherwise, full stop.
public struct WorkoutCapabilityResponse: Equatable {
    public let supportNewStep: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutCapabilityResponse {
        guard tlv.contains(0x01) else {
            return WorkoutCapabilityResponse(supportNewStep: false)
        }
        let flags = try tlv.asInteger(0x01)
        return WorkoutCapabilityResponse(supportNewStep: (flags & 2) == 2)
    }
}

// MARK: - WorkoutSections (command 0x16)

/// `Workout.WorkoutSections.Request` upstream — flat at the top level,
/// same shape as `WorkoutSpO2Request`.
public enum WorkoutSectionsRequest {
    public static let commandId: UInt8 = WorkoutCommand.workoutSections.rawValue

    public static func payload(workoutNumber: Int16, additionalDataNumber: Int16) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, workoutNumber)
            .put(0x02, additionalDataNumber)
            .put(0x03) // Bare marker tag.
            .serialize()
    }
}

/// `Workout.WorkoutSections.Response.Block` upstream. Tag gap `0x12`-
/// `0x21` confirmed present in the source between `eversion` and
/// `avgCadence` — not an omission here.
public struct WorkoutSectionsBlock: Equatable {
    public let num: Int
    public let time: Int64
    public let distance: Int64
    public let pace: Int
    public let heartRate: Int
    public let cadence: Int
    public let stepLength: Int
    public let totalRise: Int64
    public let totalDescend: Int64
    public let groundContactTime: Int
    public let groundImpact: Int
    public let swingAngle: Int
    public let eversion: Int
    public let avgCadence: Int
    public let intervalTrainingType: Int
    public let divingMaxDepth: Int
    public let divingUnderwaterTime: Int
    public let divingBreakTime: Int
}

/// `Workout.WorkoutSections.Response` upstream. `workoutId`/`number`
/// (upstream: `//TODO: meaning of this field`, same comment as
/// `WorkoutSpO2Response`'s two fields) are read unconditionally, same
/// as that type.
public struct WorkoutSectionsResponse: Equatable {
    public let error: Int?
    public let workoutId: Int16
    public let number: Int16
    public let blocks: [WorkoutSectionsBlock]

    public static func parse(_ tlv: HuaweiTLV) throws -> WorkoutSectionsResponse {
        if tlv.contains(0x7F) {
            return WorkoutSectionsResponse(error: try tlv.asInteger(0x7F), workoutId: 0, number: 0, blocks: [])
        }

        let workoutId = try tlv.int16(0x01)
        let number = try tlv.int16(0x02)
        let container = try tlv.object(0x83)

        var blocks: [WorkoutSectionsBlock] = []
        for blockTlv in container.objects(0x84) {
            blocks.append(WorkoutSectionsBlock(
                num: blockTlv.contains(0x05) ? try blockTlv.asInteger(0x05) : -1,
                time: blockTlv.contains(0x06) ? try blockTlv.asLong(0x06) : -1,
                distance: blockTlv.contains(0x07) ? try blockTlv.asLong(0x07) : -1,
                pace: blockTlv.contains(0x08) ? try blockTlv.asInteger(0x08) : -1,
                heartRate: blockTlv.contains(0x09) ? try blockTlv.asInteger(0x09) : -1,
                cadence: blockTlv.contains(0x0A) ? try blockTlv.asInteger(0x0A) : -1,
                stepLength: blockTlv.contains(0x0B) ? try blockTlv.asInteger(0x0B) : -1,
                totalRise: blockTlv.contains(0x0C) ? try blockTlv.asLong(0x0C) : -1,
                totalDescend: blockTlv.contains(0x0D) ? try blockTlv.asLong(0x0D) : -1,
                groundContactTime: blockTlv.contains(0x0E) ? try blockTlv.asInteger(0x0E) : -1,
                groundImpact: blockTlv.contains(0x0F) ? try blockTlv.asInteger(0x0F) : -1,
                swingAngle: blockTlv.contains(0x10) ? try blockTlv.asInteger(0x10) : -1,
                eversion: blockTlv.contains(0x11) ? try blockTlv.asInteger(0x11) : -1,
                avgCadence: blockTlv.contains(0x22) ? try blockTlv.asInteger(0x22) : -1,
                intervalTrainingType: blockTlv.contains(0x23) ? try blockTlv.asInteger(0x23) : -1,
                divingMaxDepth: blockTlv.contains(0x28) ? try blockTlv.asInteger(0x28) : -1,
                divingUnderwaterTime: blockTlv.contains(0x29) ? try blockTlv.asInteger(0x29) : -1,
                divingBreakTime: blockTlv.contains(0x2A) ? try blockTlv.asInteger(0x2A) : -1
            ))
        }
        return WorkoutSectionsResponse(error: nil, workoutId: workoutId, number: number, blocks: blocks)
    }
}

// MARK: - NotifyHeartRate (command 0x17)

/// `Workout.NotifyHeartRate.Request` upstream — a watch-initiated push
/// with **no Response class at all** upstream (confirmed: this is the
/// only Workout packet family without one). Tag `0x01`'s value is
/// written upstream as a bare `.put(0x01, 0x03)` with no cast, which
/// Java resolves to the `put(int, int)` overload (confirmed directly
/// against `HuaweiTLV.java`'s overload set) — a full 4-byte big-endian
/// `3`, **not** the 1-byte form `WeatherStartRequest` uses elsewhere in
/// this project for its own similarly-bare `(byte) 0x03` literal. The
/// two look alike at a glance; they are not the same encoding.
public enum NotifyHeartRateRequest {
    public static let commandId: UInt8 = WorkoutCommand.notifyHeartRate.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, Int32(3)).serialize()
    }
}
