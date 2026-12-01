// Antipode — an independent iOS client for Huawei wearables
//
// This file ports the two FitnessData (service 0x07) requests the phone
// sends *to* the watch to configure it, rather than the history-sync
// responses the watch sends back (FitnessHistory.swift covers those):
// the user's profile (height/weight/age/birthday/gender/derived
// walk-and-run step-length coefficients/VO2max/precision weight) and
// the daily step goal. Both show up in the post-bond configuration queue
// documented in RESEARCH.md section 7 and modeled as
// `HuaweiPairingStep.fitnessUserInfo`/`.fitnessGoal` in
// PairingSequence.swift — this is what actually builds the TLV payload
// for those two steps, the same way EncryptedEnvelope.swift filled in
// the "how do these primitives wrap a payload" gap left after Crypto.swift
// and Framing.swift were ported separately.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/FitnessData.java
//                    (the UserInfo and MotionGoal nested classes)
//                    service/devices/huawei/requests/SendFitnessUserInfoRequest.java
//                    service/devices/huawei/requests/SendFitnessGoalRequest.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM, Vitalii Tomin and
//     other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// NOTE on FitnessData.MotionGoal.Request's dead code upstream: the Java
// constructor takes `goalType`/`frameType`/`stepGoal`/`calorieGoal`/
// `durationGoal` and looks like it conditionally includes each goal
// field based on a bitmask — but the "bitmask" it checks every field
// against is `FitnessData.Type.data`, a single hardcoded constant
// (`0x01`), not a value derived from any of the method's own parameters.
// `(Type.data & 0x01) != 0` is therefore always true (so the step-goal
// tag is always included when the sentinel guard below it passes), while
// `(Type.data & 0x02)`, `& 0x04`, and `& 0x08` (gating calories, distance,
// duration) are always zero — so those three branches are unreachable
// *as the code is actually called*. The only real call site
// (`SendFitnessGoalRequest.java`) always passes `frameType = 0x00`
// (`Type.motion`) too, which is the only value that would have let the
// calorie/distance `else if (frameType == 0x01)` fallback branches fire.
// Net effect: Gadgetbridge has never actually sent anything but a step
// count through this command, regardless of what the method signature
// suggests is possible. This port reproduces that *observed* behavior
// (`HuaweiFitnessGoal` only has a `stepGoal` field) rather than exposing
// a calorie/distance/duration API that upstream's own code never
// exercises and that nothing has confirmed a real watch even accepts.
// See RESEARCH.md section 4 for the other upstream quirk found the same
// way (the encryption counter's sign-extension bug) — same category of
// "read the call site, not just the method signature" finding.

import Foundation

/// A person's gender as the Huawei protocol encodes it. Transcribed
/// directly from `FitnessData.UserInfo.UserInfoData`'s `GENDER_*`
/// constants.
public enum HuaweiGender: UInt8, Equatable {
    case male = 1
    case female = 2
    case unknown = 3
}

/// The user-profile fields `FitnessData.UserInfo.Request` sends to the
/// watch. Optional fields are omitted from the TLV entirely when `nil`,
/// matching the `if` guards in the upstream constructor — they are not
/// sent as zero/empty values.
public struct HuaweiUserInfo: Equatable {
    /// Height in centimeters. Matches `UserInfoData.getHeight()`:
    /// defaults to 175 when the stored height is zero/negative.
    public static let defaultHeightCm = 175
    /// Weight in kilograms. Matches `UserInfoData.getWeight()`: defaults
    /// to 65 when the stored weight is zero/negative.
    public static let defaultWeightKg: Double = 65

    /// Height in centimeters, as a whole number — the TLV only ever
    /// carries one byte for it (see `buildRequestTLV` for the
    /// truncation behavior that matches Java's `(byte)` cast).
    public var heightCm: Int
    /// Weight in kilograms. Like height, the TLV field itself is a
    /// single byte, so any fractional part is dropped (and only
    /// `precisionWeightKg`, when present, carries a finer-grained
    /// value).
    public var weightKg: Double
    public var age: Int
    /// `nil` when there's no birthday to report (`isBirthdayValid()`
    /// upstream). When present, encoded exactly as
    /// `SendFitnessUserInfoRequest.java` does: `(year << 16) | (month
    /// << 8) | day`, as a single 4-byte big-endian value — there is no
    /// separate year/month/day tag.
    public var birthday: (year: Int, month: Int, day: Int)?
    /// `nil` omits the gender tag outright. A non-nil `.unknown` is
    /// only actually sent when `unknownGenderSupported` is true —
    /// matching upstream's `info.unknownGenderSupported ||
    /// info.gender != GENDER_UNKNOWN` guard — since some devices may
    /// not accept an explicit "unknown" value.
    public var gender: HuaweiGender?
    /// A runtime capability bit, not a per-device-model flag: upstream
    /// reads this from `HuaweiState.supportsUnknownGender()`, which is
    /// bit `0x57` of the `expandCapabilities` bitmap negotiated during
    /// the `ExpandCapability` configuration step (see
    /// `HuaweiPairingStep.expandCapability` in PairingSequence.swift) —
    /// not something this port can determine without a real device and
    /// a completed handshake, so the caller supplies it.
    public var unknownGenderSupported: Bool
    /// VO2max support. `nil` omits both the max and time tags. Note:
    /// Gadgetbridge's own real call site hardcodes this to "not
    /// supported" today (`// TODO: discover Vo2Max capability...`) — so
    /// this field exists for protocol completeness, but nothing has
    /// ever confirmed a real watch accepts it.
    public var vo2: (max: Int32, time: Int32)?
    /// A finer-grained weight, in kilograms, for devices that support
    /// it. Same mechanism as `unknownGenderSupported` above —
    /// `HuaweiState.supportsPrecisionWeight()` upstream is bit `0xb3`
    /// of the same `expandCapabilities` bitmap. `nil` omits the tag.
    public var precisionWeightKg: Double?

    public init(
        heightCm: Int,
        weightKg: Double,
        age: Int,
        birthday: (year: Int, month: Int, day: Int)? = nil,
        gender: HuaweiGender? = nil,
        unknownGenderSupported: Bool = false,
        vo2: (max: Int32, time: Int32)? = nil,
        precisionWeightKg: Double? = nil
    ) {
        self.heightCm = heightCm > 0 ? heightCm : Self.defaultHeightCm
        self.weightKg = weightKg > 0 ? weightKg : Self.defaultWeightKg
        self.age = age
        self.birthday = birthday
        self.gender = gender
        self.unknownGenderSupported = unknownGenderSupported
        self.vo2 = vo2
        self.precisionWeightKg = precisionWeightKg
    }

    public static func == (lhs: HuaweiUserInfo, rhs: HuaweiUserInfo) -> Bool {
        lhs.heightCm == rhs.heightCm
            && lhs.weightKg == rhs.weightKg
            && lhs.age == rhs.age
            && lhs.birthday?.year == rhs.birthday?.year
            && lhs.birthday?.month == rhs.birthday?.month
            && lhs.birthday?.day == rhs.birthday?.day
            && lhs.gender == rhs.gender
            && lhs.unknownGenderSupported == rhs.unknownGenderSupported
            && lhs.vo2?.max == rhs.vo2?.max
            && lhs.vo2?.time == rhs.vo2?.time
            && lhs.precisionWeightKg == rhs.precisionWeightKg
    }

    /// The walking/running step-length coefficients Gadgetbridge derives
    /// from height and sends alongside the profile — tags `0x06`/`0x07`.
    /// `WALK_CF`/`RUN_CF` are transcribed directly from
    /// `UserInfoData`; both are always sent, unconditionally.
    private static let walkCoefficient = 0.42
    private static let runCoefficient = 0.83

    /// Builds the request TLV exactly as `FitnessData.UserInfo.Request`'s
    /// Java constructor does, tag for tag.
    public func buildRequestTLV() -> HuaweiTLV {
        let heightByte = UInt8(truncatingIfNeeded: heightCm)
        let weightByte = UInt8(truncatingIfNeeded: Int(weightKg))
        let bmiWalk = UInt8(truncatingIfNeeded: Int((Self.walkCoefficient * Double(heightCm)).rounded()))
        let bmiRun = UInt8(truncatingIfNeeded: Int((Self.runCoefficient * Double(heightCm)).rounded()))

        let tlv = HuaweiTLV()
            .put(0x01, heightByte)
            .put(0x02, weightByte)
            .put(0x03, UInt8(truncatingIfNeeded: age))

        if let birthday {
            let encoded = Int32((birthday.year << 16) | (birthday.month << 8) | birthday.day)
            tlv.put(0x04, encoded)
        }

        if let gender {
            if unknownGenderSupported || gender != .unknown {
                tlv.put(0x05, gender.rawValue)
            }
        }

        tlv.put(0x06, bmiWalk)
        tlv.put(0x07, bmiRun)

        if let vo2 {
            tlv.put(0x08, vo2.max)
            tlv.put(0x09, vo2.time)
        }

        if let precisionWeightKg {
            let precision = Int32((precisionWeightKg * 100).rounded())
            tlv.put(0x0b, precision)
        }

        return tlv
    }
}

/// The daily step goal `FitnessData.MotionGoal.Request` sends to the
/// watch. See the file-level note above for why this only carries a
/// step count: calorie/distance/duration goals are part of the upstream
/// method signature but are never actually reachable from Gadgetbridge's
/// real call site.
public struct HuaweiFitnessGoal: Equatable {
    public var stepGoal: Int32

    public init(stepGoal: Int32) {
        self.stepGoal = stepGoal
    }

    /// The fixed goal-type/frame-type bytes Gadgetbridge always sends
    /// (`FitnessData.Type.goal` / `FitnessData.Type.motion`).
    private static let goalType: UInt8 = 0x01
    private static let frameType: UInt8 = 0x00

    public func buildRequestTLV() -> HuaweiTLV {
        let subTlv = HuaweiTLV()
            .put(0x03, Self.goalType)
            .put(0x04, Self.frameType)
            .put(0x05, stepGoal)
        let containerTlv = HuaweiTLV().put(0x82, object: subTlv)
        return HuaweiTLV().put(0x81, object: containerTlv)
    }
}
