// Antipode — an independent iOS client for Huawei wearables
//
// This file is NOT a port of anything upstream — unlike the rest of this
// package, there's no Gadgetbridge equivalent to translate from, since
// Gadgetbridge targets Android and has no reason to know about HealthKit.
// This is original design work specific to this project's actual goal
// (sync to Apple Health), covering the one gap neither Gadgetbridge nor
// either active Antipode request (crypto port, BLE research) has any
// reason to fill. See HEALTHKIT_MAPPING.md at the repository root for the
// full design rationale, including why this is deliberately split into a
// pure-Swift layer (this file) and a separate, much thinner HealthKit
// adapter that has to live outside this package.
//
// Load-bearing constraint: this file must never `import HealthKit`.
// HealthKit doesn't exist on macOS at all (unlike CryptoKit, which is the
// reason the crypto port's CI runs on macOS — currently macos-15; macos-14
// was retired by GitHub after that port landed) — only iOS/watchOS/
// visionOS. A file that imports it can't be built by `swift test` on any
// runner this package could plausibly use. Keeping this file free of that
// import is what keeps it testable at all.
//
// This Swift port is licensed under the GNU Affero General Public License
// v3.0 or later. See /LICENSE at the repository root for the full license
// text.

import Foundation

/// Which HealthKit sample type a `HealthKitExportSample` is destined for.
/// Deliberately named after the real `HKQuantityTypeIdentifier`/
/// `HKCategoryTypeIdentifier` constants it corresponds to, so the mapping
/// in the (untestable, HealthKit-importing) adapter is a one-line lookup
/// rather than something that needs its own logic.
public enum HealthKitSampleKind: Equatable {
    /// `HKQuantityTypeIdentifier.stepCount`, `HKUnit.count()`.
    case stepCount
    /// `HKQuantityTypeIdentifier.distanceWalkingRunning`, `HKUnit.meter()`
    /// — confirmed unit; see HEALTHKIT_MAPPING.md's source table.
    case distanceWalkingRunning
    /// `HKQuantityTypeIdentifier.activeEnergyBurned`. Unit is proposed as
    /// `HKUnit.kilocalorie()` but **not confirmed** — Gadgetbridge's own
    /// source has a `// TODO: May actually be kilocalories` comment on
    /// this exact field. The adapter should not silently assume kcal
    /// without a cross-check against a real device.
    case activeEnergyBurned
    /// `HKQuantityTypeIdentifier.heartRate`, `HKUnit.count().unitDivided(by: .minute())`.
    case heartRate
    /// `HKQuantityTypeIdentifier.oxygenSaturation`, `HKUnit.percent()`.
    /// `HealthKitExportSample.value` for this kind is already converted
    /// to the 0.0-1.0 fraction `HKUnit.percent()` expects — see
    /// `HealthKitMapping.map(_:FitnessStepSample)`.
    case oxygenSaturation
    /// `HKCategoryTypeIdentifier.sleepAnalysis`. The associated
    /// `HuaweiSleepStage` carries everything needed to pick an
    /// `HKCategoryValueSleepAnalysis` case (see HEALTHKIT_MAPPING.md's
    /// sleep-stage table) — `.value` on the enclosing
    /// `HealthKitExportSample` is `nil` for this kind, since HealthKit
    /// category samples don't carry a quantity value the way the others
    /// do.
    case sleepAnalysis(HuaweiSleepStage)
}

/// Neutral intermediate representation of one HealthKit-bound sample —
/// everything the (untestable) HealthKit adapter needs to construct an
/// `HKQuantitySample`/`HKCategorySample` and nothing it has to compute
/// itself, so that adapter stays mechanical lookup-and-construct rather
/// than logic that would otherwise go uncovered by tests.
public struct HealthKitExportSample: Equatable {
    public let kind: HealthKitSampleKind
    /// `nil` for `.sleepAnalysis` (a HealthKit *category* sample — its
    /// stage is already on `kind`); present for every quantity kind.
    public let value: Double?
    public let start: Date
    public let end: Date
}

/// Turns parsed fitness samples (`FitnessHistory.swift`) into
/// `HealthKitExportSample`s. Pure data transformation — no I/O, no
/// HealthKit framework dependency — so it's covered the same way as the
/// rest of this package, by `HealthKitMappingTests.swift`.
public enum HealthKitMapping {
    /// One `FitnessStepSample` fans out into zero or more export samples
    /// — HealthKit has no single type that bundles steps, calories,
    /// distance, heart rate and SpO2 together the way the Huawei wire
    /// format's per-minute record does, so each non-nil field becomes
    /// its own sample. All share the same point-in-time start/end, since
    /// a per-minute step record isn't a range in the way a sleep record
    /// is.
    public static func map(_ sample: FitnessStepSample) -> [HealthKitExportSample] {
        let date = Date(timeIntervalSince1970: TimeInterval(sample.timestamp))
        var result: [HealthKitExportSample] = []

        if let steps = sample.steps {
            result.append(HealthKitExportSample(kind: .stepCount, value: Double(steps), start: date, end: date))
        }
        if let distance = sample.distance {
            result.append(HealthKitExportSample(kind: .distanceWalkingRunning, value: Double(distance), start: date, end: date))
        }
        if let calories = sample.calories {
            result.append(HealthKitExportSample(kind: .activeEnergyBurned, value: Double(calories), start: date, end: date))
        }
        if let heartRate = sample.heartRate {
            result.append(HealthKitExportSample(kind: .heartRate, value: Double(heartRate), start: date, end: date))
        }
        if let spo2 = sample.spo2 {
            // HKUnit.percent() expects a 0.0-1.0 fraction, not the raw
            // 0-100 integer the device reports — converting here, in the
            // tested layer, rather than leaving it for the untestable
            // adapter to get right (or wrong) on its own.
            result.append(HealthKitExportSample(kind: .oxygenSaturation, value: Double(spo2) / 100.0, start: date, end: date))
        }

        return result
    }

    /// A `FitnessSleepSample` maps to exactly one export sample, since
    /// unlike steps it's already a range (`startTimestamp` +
    /// `durationSeconds`) rather than a point.
    public static func map(_ sample: FitnessSleepSample) -> HealthKitExportSample {
        let start = Date(timeIntervalSince1970: TimeInterval(sample.startTimestamp))
        let end = start.addingTimeInterval(TimeInterval(sample.durationSeconds))
        return HealthKitExportSample(kind: .sleepAnalysis(sample.stage), value: nil, start: start, end: end)
    }
}
