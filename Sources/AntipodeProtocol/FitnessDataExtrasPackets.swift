// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the remaining, not-yet-ported half of
// the FitnessData top-level service from:
//
//     Gadgetbridge — devices/huawei/packets/FitnessData.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM, Me7c7 (HuaweiRunPaceConfig)
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// `FitnessData.java`'s step/sleep goal, user-profile, totals, and
// step/sleep history commands are already ported, in
// `FitnessConfiguration.swift` and `FitnessHistory.swift` respectively
// (`MotionGoal` 0x01, `UserInfo` 0x02, `FitnessTotals` 0x03,
// `MessageCount`/`MessageData` 0x0A-0x0D). This file covers everything
// else: a long-sit activity reminder, a device-side report-threshold
// list, TruSleep, several heart-rate/SpO2 toggles and alerts, running
// pace zones, a walk/run-detection threshold tuner, and skin
// temperature measurement on/off.
//
// No case is added here (or anywhere in `Commands.swift`) for
// `HeartRateZoneConfigPacket` (ids `0x13` simple / `0x21` extended):
// it's one of **two mutually exclusive paths** upstream has for the
// identical heart-rate-zone-configuration feature, the other being the
// P2P `HuaweiP2PTrackService`, already ported in `TrackP2PPackets.swift`
// (see that file's own file comment, and `RESEARCH.md`'s P2P section,
// for the confirmed `requestSupported()`/`supportsTrack()` gating that
// makes the two paths mutually exclusive on a given device). Porting
// both would mean maintaining two parallel implementations of one
// feature for no gain.
//
// Like `GpsAndTimePackets.swift`, every request in this file inherits
// `HuaweiPacket`'s own `protected boolean isEncrypted = true;`
// base-class default. Several classes below (`EnableAutomaticHeartrate`,
// `EnableRealtimeHeartRate`, `HighHeartRateAlert`, `LowHeartRateAlert`,
// `EnableAutomaticSpo`, `LowSpoAlert`) additionally set `this.isEncrypted
// = true` explicitly in their constructors -- confirmed, by reading the
// Java source directly, to be a reaffirmation of that same default, not
// a special override; nothing extra to port for that distinction. This
// file builds plaintext TLV payloads only, leaving envelope/encryption
// composition to the caller, same as every other plain-payload service
// in this project.

import Foundation

// MARK: - ActivityReminder (command 0x07)

/// `FitnessData.ActivityReminder` upstream: a long-sit ("stand up and
/// move") reminder.
public enum ActivityReminderRequest {
    public static let commandId: UInt8 = FitnessDataCommand.activityReminder.rawValue

    /// - Parameters:
    ///   - longSitStart: raw 2-byte wire value upstream passes straight
    ///     through with no validation (presumably `[hour, minute]`,
    ///     matching the shape other time-of-day fields in this project
    ///     use, but upstream's own `Request` constructor never
    ///     interprets these bytes itself, so no claim beyond "2 raw
    ///     bytes" is made here).
    ///   - longSitEnd: same shape and same caveat as `longSitStart`.
    public static func payload(
        longSitSwitch: Bool,
        longSitInterval: UInt8,
        longSitStart: [UInt8],
        longSitEnd: [UInt8],
        cycle: UInt8
    ) -> [UInt8] {
        let inner = HuaweiTLV()
            .put(0x02, longSitSwitch)
            .put(0x03, longSitInterval)
            .put(0x04, longSitStart)
            .put(0x05, longSitEnd)
            .put(0x06, cycle)
        return HuaweiTLV().put(0x81, object: inner).serialize()
    }
}

// MARK: - DeviceReportThreshold (command 0x0E)

/// `HuaweiReportThreshold` upstream (a small standalone class, not
/// nested in `FitnessData`, but only ever used by
/// `DeviceReportThreshold` below). Field types kept as `Int`, matching
/// the Java fields' own declared type, with narrowing happening only at
/// the point `bytes` serializes them -- same convention this project
/// already uses for `NotificationAdditionalParams.voipType`.
public struct HuaweiReportThreshold: Equatable {
    public var dataType: Int
    public var valueType: Int
    public var value: Int
    public var action: Int

    public init(dataType: Int, valueType: Int, value: Int, action: Int) {
        self.dataType = dataType
        self.valueType = valueType
        self.value = value
        self.action = action
    }

    /// `getBytes()` upstream: `dataType`/`valueType`/`action` each
    /// narrowed to a single byte, `value` narrowed to a big-endian
    /// 2-byte short (`ByteBuffer`'s default order) -- 5 bytes total.
    public var bytes: [UInt8] {
        let shortValue = Int16(truncatingIfNeeded: value)
        return [
            UInt8(truncatingIfNeeded: dataType),
            UInt8(truncatingIfNeeded: valueType),
            UInt8(truncatingIfNeeded: shortValue >> 8),
            UInt8(truncatingIfNeeded: shortValue & 0xFF),
            UInt8(truncatingIfNeeded: action),
        ]
    }

    /// `HuaweiReportThreshold.getReportThresholds()` upstream: the
    /// three fixed thresholds Gadgetbridge sends on every device. The
    /// third threshold's `value` depends on the current hour upstream
    /// (`Calendar.getInstance().get(Calendar.HOUR_OF_DAY)`) --- taken
    /// here as an explicit parameter instead, consistent with this
    /// project's existing convention (e.g. `NotificationActionRequest`'s
    /// `currentEpochSeconds`) of not reading the clock from inside a
    /// pure packet-building function.
    public static func defaultThresholds(currentHour: Int) -> [HuaweiReportThreshold] {
        [
            HuaweiReportThreshold(dataType: 1, valueType: 3, value: 500, action: 2),
            HuaweiReportThreshold(dataType: 3, valueType: 3, value: 100, action: 2),
            HuaweiReportThreshold(dataType: 4, valueType: 3, value: currentHour < 6 ? 21600 : 3600, action: 2),
        ]
    }
}

/// `FitnessData.DeviceReportThreshold` upstream (command `0x0E`): tells
/// the watch when to proactively push certain data types to the phone
/// rather than waiting to be asked.
public enum DeviceReportThresholdRequest {
    public static let commandId: UInt8 = FitnessDataCommand.deviceReportThreshold.rawValue

    public static func payload(thresholds: [HuaweiReportThreshold]) -> [UInt8] {
        let inner = HuaweiTLV()
        for threshold in thresholds {
            // Tag 0x02 repeated once per threshold, matching upstream's
            // loop -- not a single combined value.
            inner.put(0x02, threshold.bytes)
        }
        return HuaweiTLV().put(0x81, object: inner).serialize()
    }
}

// MARK: - TruSleep (command 0x16)

/// `FitnessData.TruSleep` upstream (command `0x16`): Huawei's
/// higher-accuracy sleep-detection algorithm, on/off.
public enum TruSleepRequest {
    public static let commandId: UInt8 = FitnessDataCommand.truSleep.rawValue

    public static func payload(enabled: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, enabled).serialize()
    }
}

// MARK: - EnableAutomaticHeartrate (command 0x17)

public enum EnableAutomaticHeartRateRequest {
    public static let commandId: UInt8 = FitnessDataCommand.enableAutomaticHeartRate.rawValue

    public static func payload(enabled: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, enabled).serialize()
    }
}

// MARK: - EnableRealtimeHeartRate (command 0x1C)

public enum EnableRealtimeHeartRateRequest {
    public static let commandId: UInt8 = FitnessDataCommand.enableRealtimeHeartRate.rawValue

    public static func payload(enabled: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, enabled).serialize()
    }
}

// MARK: - HighHeartRateAlert (command 0x1D)

/// `FitnessData.HighHeartRateAlert` upstream (command `0x1D`).
public enum HighHeartRateAlertRequest {
    public static let commandId: UInt8 = FitnessDataCommand.highHeartRateAlert.rawValue

    /// Upstream only sends the threshold tag (`0x02`) when `enabled` is
    /// true -- an unconditional `.put(0x01, enabled)` either way.
    public static func payload(enabled: Bool, threshold: UInt8) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, enabled)
        if enabled {
            tlv.put(0x02, threshold)
        }
        return tlv.serialize()
    }
}

// MARK: - LowHeartRateAlert (command 0x22)

/// `FitnessData.LowHeartRateAlert` upstream (command `0x22`). Same
/// shape as `HighHeartRateAlertRequest` above, a separate class
/// upstream rather than a shared one.
public enum LowHeartRateAlertRequest {
    public static let commandId: UInt8 = FitnessDataCommand.lowHeartRateAlert.rawValue

    public static func payload(enabled: Bool, threshold: UInt8) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, enabled)
        if enabled {
            tlv.put(0x02, threshold)
        }
        return tlv.serialize()
    }
}

// MARK: - NotifyRestHeartRate (command 0x23)

/// `FitnessData.NotifyRestHeartRate` upstream (command `0x23`): a
/// parameterless "send me the resting heart rate now" request.
///
/// Upstream's own call is `.put(0x01, 0x01)` -- a bare `int` literal
/// with no cast, which Java resolves to `HuaweiTLV.put(int tag, int
/// value)`, the plain 4-byte big-endian int overload, **not** the
/// 1-byte `put(int tag, byte value)` overload a `(byte) 0x01` literal
/// would have selected. Confirmed by reading `HuaweiTLV.java`'s
/// overload set directly rather than assumed from the literal's small
/// value -- easy to get wrong, so ported as the 4-byte `Int32` put to
/// match.
public enum NotifyRestHeartRateRequest {
    public static let commandId: UInt8 = FitnessDataCommand.notifyRestHeartRate.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, Int32(0x01)).serialize()
    }
}

// MARK: - EnableAutomaticSpo (command 0x24)

public enum EnableAutomaticSpoRequest {
    public static let commandId: UInt8 = FitnessDataCommand.enableAutomaticSpo2.rawValue

    public static func payload(enabled: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, enabled).serialize()
    }
}

// MARK: - LowSpoAlert (command 0x25)

/// `FitnessData.LowSpoAlert` upstream (command `0x25`). Same
/// conditional-threshold shape as the heart-rate alerts above --
/// confirmed from source, upstream's own constructor parameter is even
/// still named `lowHeartRateAlert` here (a copy-paste leftover from
/// `LowHeartRateAlert`, transcribed as a plain `threshold` parameter
/// name here instead since the misnomer carries no wire meaning).
public enum LowSpoAlertRequest {
    public static let commandId: UInt8 = FitnessDataCommand.lowSpoAlert.rawValue

    public static func payload(enabled: Bool, threshold: UInt8) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, enabled)
        if enabled {
            tlv.put(0x02, threshold)
        }
        return tlv.serialize()
    }
}

// MARK: - RunPaceConfig (command 0x28)

/// `HuaweiRunPaceConfig` upstream (a small standalone config class, not
/// nested in `FitnessData`): running-pace zone boundaries, in seconds
/// per kilometer (upstream's own file comment: generic, reusable
/// beyond this one device). Defaults copied verbatim from upstream's
/// own field initializers.
public struct HuaweiRunPaceConfig: Equatable {
    public var zone1JogMin: Int16
    public var zone2MarathonMin: Int16
    public var zone3LactateThresholdMin: Int16
    public var zone4AnaerobicMin: Int16
    public var zone5HIITRunMin: Int16
    public var zone5HIITRunMax: Int16

    public init(
        zone1JogMin: Int16 = 450,
        zone2MarathonMin: Int16 = 420,
        zone3LactateThresholdMin: Int16 = 390,
        zone4AnaerobicMin: Int16 = 360,
        zone5HIITRunMin: Int16 = 330,
        zone5HIITRunMax: Int16 = 300
    ) {
        self.zone1JogMin = zone1JogMin
        self.zone2MarathonMin = zone2MarathonMin
        self.zone3LactateThresholdMin = zone3LactateThresholdMin
        self.zone4AnaerobicMin = zone4AnaerobicMin
        self.zone5HIITRunMin = zone5HIITRunMin
        self.zone5HIITRunMax = zone5HIITRunMax
    }
}

/// `FitnessData.RunPaceConfig` upstream (command `0x28`).
public enum RunPaceConfigRequest {
    public static let commandId: UInt8 = FitnessDataCommand.runPaceConfig.rawValue

    public static func payload(_ config: HuaweiRunPaceConfig) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, config.zone1JogMin)
            .put(0x02, config.zone2MarathonMin)
            .put(0x03, config.zone3LactateThresholdMin)
            .put(0x04, config.zone4AnaerobicMin)
            .put(0x05, config.zone5HIITRunMin)
            .put(0x06, config.zone5HIITRunMax)
            .serialize()
    }
}

/// `FitnessData.RunPaceConfig.Response` upstream: a bare generic-
/// result-code ack, same tag and same success value `ResultCode.swift`
/// already documents (`huaweiResultCodeTag = 0x7F`,
/// `HuaweiResultCode.success`). Upstream reads it via the plain 4-byte
/// `getInteger`, not the variable-width `getAsInteger` `Watchface.java`
/// uses -- confirmed by reading `HuaweiTLV.java` directly, matching
/// this project's `int32(_:)`.
public enum RunPaceConfigResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Bool {
        try tlv.int32(0x7F) == HuaweiResultCode.success.rawValue
    }
}

// MARK: - MediumToStrengthThreshold (command 0x29)

/// `FitnessData.MediumToStrengthThreshold` upstream (command `0x29`):
/// tuning parameters for the watch's walk/run/climb activity-intensity
/// detector.
public enum MediumToStrengthThresholdRequest {
    public static let commandId: UInt8 = FitnessDataCommand.mediumToStrengthThreshold.rawValue

    /// Clamps each parameter to upstream's own valid range, substituting
    /// upstream's own default when out of range. Parameters are kept as
    /// `Int8`, matching Java's signed `byte` -- a deliberate choice, not
    /// just convention-following: upstream's own checks compare each
    /// byte, promoted to `int`, against bounds like `0xc8` (200) and
    /// `0xff` (255) that a signed byte's positive range (max 127) can
    /// *never* reach, so for `walkRun`/`climb`/`cycleSpeed` only each
    /// check's `< 0` half is actually reachable -- it fires for any byte
    /// with its top bit set (0x80-0xFF unsigned), which Java reads as
    /// negative. `heartRate`'s upper bound (`0x64` = 100) and `sample`/
    /// `countLength`'s (`0xa` = 10) *are* within a signed byte's positive
    /// range, so those upper checks are genuinely reachable. A `UInt8`
    /// parameter would make every "< 0" half unreachable instead and
    /// silently change which wire values get clamped -- confirmed by
    /// working through Java's int-promotion rules against each literal,
    /// not assumed from the small magnitudes involved. `countLength` is
    /// also the odd one out structurally: clamped to `1...10` like
    /// `sample`, and *then*, independently, raised to at least `sample`
    /// if it ended up lower -- both checks apply in sequence.
    public static func payload(
        walkRun: Int8,
        climb: Int8,
        heartRate: Int8,
        cycleSpeed: Int8,
        sample: Int8,
        countLength: Int8,
        walkRunSpeed: Int = -1,
        walkRunWithHeartRate: Int = -1
    ) -> [UInt8] {
        let clampedWalkRun: Int8 = (walkRun < 0) ? 0x6E : walkRun
        let clampedClimb: Int8 = (climb < 0) ? 0x3C : climb
        let clampedHeartRate: Int8 = (heartRate < 0 || heartRate > 0x64) ? 0x40 : heartRate
        let clampedCycleSpeed: Int8 = (cycleSpeed < 0) ? 0x50 : cycleSpeed
        let clampedSample: Int8 = (sample < 0x1 || sample > 0xA) ? 0x3 : sample
        var clampedCountLength: Int8 = (countLength < 0x1 || countLength > 0xA) ? 0x5 : countLength
        if clampedCountLength < clampedSample {
            clampedCountLength = clampedSample
        }

        let tlv = HuaweiTLV()
            .put(0x01, UInt8(bitPattern: clampedWalkRun))
            .put(0x02, UInt8(bitPattern: clampedClimb))
            .put(0x03, UInt8(bitPattern: clampedHeartRate))
            .put(0x04, UInt8(bitPattern: clampedCycleSpeed))
            .put(0x05, UInt8(bitPattern: clampedSample))
            .put(0x06, UInt8(bitPattern: clampedCountLength))
        if walkRunSpeed != -1 {
            tlv.put(0x07, UInt8(truncatingIfNeeded: walkRunSpeed))
        }
        if walkRunWithHeartRate != -1 {
            tlv.put(0x08, UInt8(truncatingIfNeeded: walkRunWithHeartRate))
        }
        return tlv.serialize()
    }
}

// MARK: - SkinTemperatureMeasurement (command 0x2A)

/// `FitnessData.SkinTemperatureMeasurement` upstream (command `0x2A`).
/// Upstream always sends a hardcoded `0x01` on tag `0x01` ahead of the
/// actual on/off switch on tag `0x02` -- not explained by any comment
/// upstream, transcribed as shipped rather than guessed at.
public enum SkinTemperatureMeasurementRequest {
    public static let commandId: UInt8 = FitnessDataCommand.skinTemperatureMeasurement.rawValue

    public static func payload(enabled: Bool) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, UInt8(0x01))
            .put(0x02, enabled)
            .serialize()
    }
}
