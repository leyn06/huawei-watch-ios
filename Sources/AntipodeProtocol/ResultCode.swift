// Antipode — an independent iOS client for Huawei wearables
//
// A generic, cross-cutting result-code TLV tag (`0x7F`) reused across
// many unrelated Huawei Link Protocol services — not modeled anywhere
// in this project until now, despite four live packets in a single
// capture session on 2026-12-04 using it (`DeviceConfig`/`batteryLevel`
// twice in two different shapes, `DeviceConfig`/`timeRequest`,
// `DeviceConfig`/`activityType`).
//
// Grepping the Gadgetbridge mirror for tag `0x7f` turns up the same
// 4-byte integer, compared against the same sentinel value, repeated
// nearly verbatim across `Contacts.java`, `DataSync.java`,
// `DeviceConfig.java`, `Ephemeris.java`, `EphemerisFileUpload.java`,
// `FileDownloadService0A.java`, `FileUpload.java`, `FitnessData.java`,
// `GpsAndTime.java`, `MusicControl.java`, `OTA.java`, `Weather.java`,
// `Workout.java`, and `CameraRemote.java`/`Watchface.java` (which send
// it rather than read it) — strongly suggesting a protocol-wide
// convention rather than something any one service invented for
// itself, even though no shared base class or constant ties these
// together upstream (each file repeats the literal `0x7f`/`0x186A0`
// pair on its own).
//
// `0x000186A0` (decimal 100000) is confirmed, across every one of the
// call sites above, as the universal "success" value. One file,
// `Weather.java`, additionally treats `0x000186A3` (success + 3) as
// success too (`this.success = this.successCode == 0x000186A0 ||
// this.successCode == 0x000186A3`), with no comment on what the "+3"
// specifically distinguishes — so this port exposes the raw code
// (`HuaweiResultCode.rawValue`) and only `isKnownSuccess` for the two
// values confirmed as success somewhere upstream, rather than
// collapsing everything else into a single "error" case: a 2026-12-04
// live capture of `DeviceConfig`/`batteryLevel` returned `0x000186A4`
// (success + 4) instead of the documented level/status shape, and nothing
// in Gadgetbridge or this project's own prior research says whether
// that's a distinct error code, a success variant analogous to
// Weather's `+3`, or something else — so this project doesn't guess.
//
// `Weather.java` is now itself ported (`WeatherPackets.swift`) —
// `WeatherStartResult.parse` is the exact call site described above,
// confirming `weatherAlternateSuccess` against the live source rather
// than this header's earlier second-hand description of it.
//
// A third variant surfaced while porting `HuaweiWeatherManager.java`'s
// own decision logic (`WeatherSyncSequence.swift`): `+10`
// (`0x000186AA`), compared against this same tag in
// `handleAsyncMessage`. Unlike `weatherAlternateSuccess`'s `+3` or the
// unexplained live-captured `+4` above, this one is confirmed **not**
// a result/status code being reported at all — it's the watch reusing
// `WeatherDeviceRequest`'s own command id, in the opposite direction,
// as an unsolicited "do you have fresh weather for me?" check, with
// this tag's value serving as the discriminator rather than a result.
// See `WeatherSyncSequence.weatherSyncRequestCode`'s own doc comment
// for the full story. Not added as a `HuaweiResultCode` case here,
// since by this reading it was never a *result* code in this
// direction to begin with — it stays local to the one file that
// actually interprets it that way.
//
// Ported from (the shared pattern observed across):
//
//     Gadgetbridge — devices/huawei/packets/Weather.java (the `+3` variant)
//                    devices/huawei/packets/MusicControl.java (the one
//                    call site with its own named constant, `successValue`)
//                    and the other files listed above
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other
//     contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// The TLV tag this result code always rides on, across every service
/// observed using it.
public let huaweiResultCodeTag: UInt8 = 0x7F

/// A generic result/status code, read from tag `0x7F`, as a 4-byte
/// big-endian integer (`HuaweiTLV.getInteger` upstream).
public struct HuaweiResultCode: Equatable, RawRepresentable {
    public static let success = HuaweiResultCode(rawValue: 0x000186A0)
    /// Also treated as success, but only by `Weather.java` upstream —
    /// see this file's header for why this project doesn't extend that
    /// to every service that uses this tag.
    public static let weatherAlternateSuccess = HuaweiResultCode(rawValue: 0x000186A3)

    public let rawValue: Int32

    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }

    /// `true` only for the two values some service upstream is actually
    /// known to treat as success (see this file's header). `false`
    /// does **not** mean "confirmed error" — it means "not confirmed as
    /// success by any source this project has", which is a weaker claim
    /// and deliberately so.
    public var isKnownSuccess: Bool {
        self == .success || self == .weatherAlternateSuccess
    }

    /// Reads tag `0x7F` from `tlv`, if present.
    public static func read(from tlv: HuaweiTLV) -> HuaweiResultCode? {
        guard tlv.contains(huaweiResultCodeTag) else { return nil }
        guard let value = try? tlv.int32(huaweiResultCodeTag) else { return nil }
        return HuaweiResultCode(rawValue: value)
    }
}
