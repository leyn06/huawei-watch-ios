// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Menstrual.java
//     Copyright (C) 2024 Damien Gaignon
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x32). Upstream's own file
// declares exactly two command ids — `ModifyTime` (0x02) and
// `CapabilityRequest` (0x05) — and nothing else.
//
// `ModifyTime.Response` has no ported counterpart here: upstream's own
// `parseTlv()` for it is a literal no-op, with the comment "Do not
// know data yet" as its entire body. Per the same precedent already
// used for `HuaweiService.activityType` (see `Commands.swift`), this
// project doesn't invent fields for a response upstream itself admits
// it hasn't reverse-engineered yet.

import Foundation

/// `Menstrual.id` upstream.
public enum MenstrualService {
    public static let id: UInt8 = 0x32
}

/// `Menstrual.ModifyTime.Request` upstream (phone -> watch).
///
/// Upstream's constructor branches on its `errorCode` parameter, but
/// only ever checks whether it's exactly zero — the actual nonzero
/// value a caller passes in is never itself transmitted:
///
///   - `errorCode == 0`: writes `time` (a Java `long`, i.e. an 8-byte
///     big-endian value here) to tag `0x01`.
///   - otherwise: writes the literal `0x249F1` (150001 decimal) as a
///     4-byte value to the shared result-code tag `0x7F`
///     (`huaweiResultCodeTag`, see `ResultCode.swift`).
///
/// `0x249F1` does not match either confirmed "success" value already
/// recorded in `ResultCode.swift` (`0x186A0`, or Weather's `+3`
/// variant `0x186A3`) — it reads as a distinct, real error code this
/// request sends to the watch, not a success value, and not
/// previously documented anywhere else in this project. Transcribed
/// exactly rather than second-guessed.
public enum MenstrualModifyTimeRequest {
    public static let commandId: UInt8 = MenstrualCommand.modifyTime.rawValue

    public static func payload(errorCode: Int32, time: Int64) -> [UInt8] {
        let tlv = HuaweiTLV()
        if errorCode == 0 {
            tlv.put(0x01, time)
        } else {
            tlv.put(huaweiResultCodeTag, Int32(0x249F1))
        }
        return tlv.serialize()
    }
}

/// `Menstrual.CapabilityRequest` upstream (phone -> watch). Upstream
/// hardcodes its one field to `(byte) 0x02` with no explanation and
/// no constructor parameter for it — kept as a fixed, zero-argument
/// payload here too, the same way `WeatherStartRequest`'s equally
/// unexplained hardcoded byte was kept in `WeatherPackets.swift`.
public enum MenstrualCapabilityRequest {
    public static let commandId: UInt8 = MenstrualCommand.capability.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, UInt8(0x02)).serialize()
    }
}
