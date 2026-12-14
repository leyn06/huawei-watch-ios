// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Stress.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x20). Upstream's own file
// declares exactly one command id.

import Foundation

/// `Stress.id` upstream.
public enum StressService {
    public static let id: UInt8 = 0x20
}

/// `Stress.AutomaticStress.Request` upstream (phone -> watch): a push
/// describing one automatic stress-detection result.
///
/// Upstream's constructor always writes `status` (tag `0x01`), then
/// only writes the remaining three fields — `score` (tag `0x02`), a
/// 12-value float "feature" vector (tag `0x03`, 48 raw bytes), and
/// `time` (tag `0x04`) — when `feature` is both non-null **and**
/// has exactly 12 elements. Any other `feature` (nil, empty, or any
/// size other than 12) silently drops `score` and `time` as well,
/// not just `feature` — transcribed exactly rather than relaxed into
/// three independently-optional fields.
///
/// Upstream builds the 48-byte feature blob with a `ByteBuffer`
/// (default big-endian) via `putFloat`. It also carries one leftover
/// commented-out line in the same loop:
///
///     //feat.putInt(Float.floatToIntBits(f));
///
/// `Float.floatToIntBits` returns the exact same IEEE-754 bit pattern
/// `putFloat` itself writes, so a `putInt` of that value would have
/// produced byte-for-byte identical output — a stylistic leftover
/// from an earlier draft, not an abandoned, functionally different
/// encoding. This port mirrors `putFloat`'s big-endian bit-pattern
/// encoding exactly (`Float.bitPattern.bigEndian`) and leaves out the
/// dead alternate, noting it here instead.
///
/// Upstream also sets `this.isEncrypted = true`, reaffirming (not
/// deviating from) `HuaweiPacket`'s own base-class default — see
/// `BreathPackets.swift`'s file comment for the fuller note on this
/// recurring, purely documentary pattern.
public enum StressAutomaticStressRequest {
    public static let commandId: UInt8 = StressCommand.automaticStress.rawValue

    public static func payload(status: UInt8, score: UInt8, feature: [Float]?, time: Int32) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, status)
        if let feature = feature, feature.count == 12 {
            tlv.put(0x02, score)
            var featureBytes: [UInt8] = []
            featureBytes.reserveCapacity(12 * 4)
            for value in feature {
                featureBytes.append(contentsOf: bigEndianFloatBytes(value))
            }
            tlv.put(0x03, featureBytes)
            tlv.put(0x04, time)
        }
        return tlv.serialize()
    }
}

/// Big-endian IEEE-754 single-precision encoding, matching Java
/// `ByteBuffer`'s default byte order with `putFloat` — file-local
/// since `HuaweiTLV` itself has no `put(_:Float)` overload upstream
/// (only this one request needs raw, concatenated float bytes rather
/// than a single tagged element).
private func bigEndianFloatBytes(_ value: Float) -> [UInt8] {
    var be = value.bitPattern.bigEndian
    return withUnsafeBytes(of: &be) { Array($0) }
}
