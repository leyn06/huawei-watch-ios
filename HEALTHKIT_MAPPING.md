[🇫🇷 Lire en français](./HEALTHKIT_MAPPING.fr.md)

# Mapping fitness data to Apple Health

This is a design document, not yet implemented code. It covers one specific
question: once `FitnessStepSample` / `FitnessSleepSample` / `FitnessTotalsResponse`
(see `FitnessHistory.swift`) have been parsed from the watch, how do their
fields become `HKObject`s written through `HKHealthStore`? Nothing here
touches Bluetooth transport or the crypto layer — those are separate,
already-tracked questions (see `RESEARCH.md`).

This is also, as far as I can tell, the one piece of this project that
neither Gadgetbridge nor either active Antipode request has any reason to
cover: Gadgetbridge targets Android, so nothing in it maps to HealthKit at
all, and the two Antipode requests are scoped to the crypto layer and to
BLE-vs-MFi research respectively. This document is original design work,
not a port.

## A platform constraint that shapes the whole design

`Crypto.swift` (ported in the now-merged crypto-port request) hit a real
problem: it needs CryptoKit/CommonCrypto, which don't exist on Linux, so its
CI had to move to macOS (`macos-15` as of this writing — `macos-14` was
retired by GitHub shortly after that PR landed). HealthKit has the same kind
of constraint, but worse: **HealthKit doesn't exist on macOS at all** — it's
iOS/watchOS/visionOS only. A file that `import HealthKit` cannot be built by
`swift test` on *any* CI runner this package could plausibly use, macOS
included, because `swift test` builds for the host platform, not for iOS.

That means HealthKit-facing code can't live in `AntipodeProtocol` the way
everything else in this package does, with full XCTest coverage. The design
below deliberately splits into two layers so that only the unavoidably
untestable part is actually untestable:

1. **A pure-Swift mapping layer** (proposed: `Sources/AntipodeProtocol/HealthKitMapping.swift`,
   same package, no `import HealthKit` anywhere in it) that turns parsed
   fitness samples into a neutral intermediate representation — plain
   structs/enums describing *which* HealthKit quantity/category type, *what*
   value, *what* unit, *what* time range. This is just data transformation,
   so it's fully unit-testable with the same `XCTest` + Python-simulation
   approach as the rest of this package, on Linux or macOS alike.
2. **A thin HealthKit adapter**, living in the iOS app target (not this SPM
   package — or, if a separate iOS-only SPM target turns out to be cleaner,
   one that nothing cross-platform depends on), that takes the neutral
   representation from (1) and does the minimal, mechanical translation into
   real `HKQuantitySample`/`HKCategorySample` objects and `HKHealthStore`
   calls. This part can't be exercised by `swift test` at all — it needs a
   real iOS simulator or device with HealthKit entitlements, which is why
   it's kept as small and dumb as possible: table lookups and unit
   conversions, no parsing logic, no business logic. Anything with logic in
   it belongs in layer (1) instead, specifically so it can be tested.

## Confirmed source values and their units

These come from reading Gadgetbridge's own Huawei support code directly
(`service/devices/huawei/HuaweiSupportProvider.java`,
`service/devices/huawei/requests/GetStepDataRequest.java`,
`devices/huawei/HuaweiSampleProvider.java`), not assumed by convention.
Confidence is marked per field — several of these are standard wearable
conventions that Gadgetbridge itself never states explicitly, and that
matters for how much to trust them without a real device to check against.

| Field | Source command | Unit | Confidence |
|---|---|---|---|
| Steps | `FitnessData` step history / totals | count | **Confirmed** — plain integer, no conversion anywhere upstream |
| Distance | `FitnessData` step history / totals | **meters** | **Confirmed** — `HuaweiSupportProvider.addTotalFitnessData` logs it as `"FITNESS total distance: {} m"` |
| Calories | `FitnessData` step history / totals | kilocalories? | **Unconfirmed** — Gadgetbridge's own code has a `// TODO: May actually be kilocalories` comment on this exact field. Do not assume kcal without checking against a real device's own app total for the same period first. |
| Heart rate | `FitnessData` step history | bpm | **Inferred** — standard convention for wearables (Gadgetbridge stores it as a plain byte, 0-255 range, consistent with bpm, but no comment states the unit) |
| SpO2 | `FitnessData` step history | percent, 0-100 integer | **Inferred** — same caveat as heart rate. **Important for the adapter**: `HKUnit.percent()` expects a 0.0-1.0 fraction, not 0-100, so the adapter divides by 100 — this is a unit-mismatch bug waiting to happen if skipped. |
| Sleep stage | `FitnessData` sleep history | n/a (categorical) | **Partially confirmed** — see below |
| Sleep start/duration | `FitnessData` sleep history | Unix seconds / seconds | **Confirmed** — decoded in `FitnessSleepSample.parse` (see `FitnessHistory.swift`), matching `GetSleepDataRequest.processResponse` exactly: big-endian uint32 start timestamp, big-endian uint16 duration *in minutes* |

### Sleep stage mapping — what's actually confirmed

Gadgetbridge's `HuaweiSampleProvider.RawTypes` maps exactly two raw byte
values:

- `0x06` → light sleep
- `0x07` → deep sleep
- anything else → `ActivityKind.UNKNOWN` (Gadgetbridge itself does this —
  it's not a gap specific to this port)

There's no REM or "awake" code anywhere in Gadgetbridge's Huawei support,
even though most modern trackers report at least those four stages. Either
the device sends more granularity that Gadgetbridge has simply never
bothered to decode, or it doesn't — there's no way to tell from source
reading alone. **This needs a real device capture to resolve**, not more
digging through Gadgetbridge.

Proposed `HKCategoryValueSleepAnalysis` mapping, deliberately conservative
given the above:

| `HuaweiSleepStage` | `HKCategoryValueSleepAnalysis` |
|---|---|
| `.light` | `.asleepCore` |
| `.deep` | `.asleepDeep` |
| `.unknown` | `.asleepUnspecified` — **not** a guess at REM/awake; this says "the device reported sleep but we don't know what kind," which is honest given the data |

A `.unknown` sample is never silently dropped or merged into a neighboring
known stage — same philosophy as `FitnessUnknownValue` for step data:
surface what isn't understood rather than hide it.

## Neutral representation (layer 1) — implemented

Now built, in `Sources/AntipodeProtocol/HealthKitMapping.swift` (tests in
`Tests/AntipodeProtocolTests/HealthKitMappingTests.swift`), no
`import HealthKit` anywhere in it:

```swift
public enum HealthKitSampleKind: Equatable {
    case stepCount
    case distanceWalkingRunning
    case activeEnergyBurned   // flagged unconfirmed-unit at the call site, not here
    case heartRate
    case oxygenSaturation
    case sleepAnalysis(HuaweiSleepStage)
}

public struct HealthKitExportSample: Equatable {
    public let kind: HealthKitSampleKind
    public let value: Double?      // nil for .sleepAnalysis (a category sample, not a quantity);
                                    // already unit-converted otherwise (e.g. SpO2 as 0.0-1.0, not 0-100)
    public let start: Date
    public let end: Date           // == start for point samples (steps, calories, distance, HR, SpO2);
                                    // the actual sleep span for sleepAnalysis
}

public enum HealthKitMapping {
    public static func map(_ sample: FitnessStepSample) -> [HealthKitExportSample] { ... }
    public static func map(_ sample: FitnessSleepSample) -> HealthKitExportSample { ... }
}
```

(The step mapping doesn't take a separate `date` parameter — `FitnessStepSample.timestamp`
already carries it, computed during parsing.)

A `FitnessStepSample` maps to *several* `HealthKitExportSample`s (one per
non-nil field it carries), since HealthKit has no single "step record" type
that bundles steps+calories+distance+HR+SpO2 together the way the Huawei
wire format does. A record with only unknown/unassigned bitmap bits set
(see `FitnessUnknownValue`) maps to an empty array — there's no
`HealthKitSampleKind` case for "unknown", on purpose, so nothing is
silently invented for data this project doesn't understand yet. This
fan-out is exactly the kind of logic that belongs in the testable layer,
not the adapter.

The still-undone part — layer 2, the actual `import HealthKit`
adapter that turns a `[HealthKitExportSample]` into real
`HKQuantitySample`/`HKCategorySample` writes through `HKHealthStore` — isn't
implemented. It needs a real iOS app target (or at least an iOS-only SPM
target) to live in, which this package isn't set up for yet, and can't be
covered by `swift test` the way layer 1 is regardless of where it ends up.

## What's still open

- **Calorie unit** — needs a real device reading cross-checked against
  Huawei's own app before the adapter can safely pick `HKUnit.kilocalorie()`.
- **REM/awake sleep codes** — needs a real device capture; not resolvable
  from Gadgetbridge source alone (see above).
- **Authorization/entitlements flow** (`HKHealthStore.requestAuthorization`,
  Info.plist usage-description strings) — straightforward iOS boilerplate,
  intentionally not designed here since it has nothing to do with the
  Huawei-specific parts of this project.
- **Where layer 2 actually lives** — app target vs. a separate iOS-only SPM
  target. Doesn't block writing layer 1, which is why layer 1 is the
  concrete next piece of work rather than this document alone.
