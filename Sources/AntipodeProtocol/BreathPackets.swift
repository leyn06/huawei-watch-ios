// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Breath.java
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// Unlike every other upstream file ported so far, `Breath.java` itself
// carries no AGPL license header or copyright notice of its own — this
// is a fact about the upstream file, not a licensing choice for this
// port, which remains licensed, like the rest of this project, under
// the GNU Affero General Public License v3.0 or later. See /LICENSE at
// the repository root for the full license text.
//
// A non-P2P top-level service (service id 0x2D). Upstream's own file
// is tiny (26 lines) and declares exactly one command id.

import Foundation

/// `Breath.id` upstream.
public enum BreathService {
    public static let id: UInt8 = 0x2D
}

/// `Breath.SleepBreath.Request` upstream (phone -> watch): starts or
/// stops a guided-breathing session. Upstream gives its one parameter
/// the bare name `type` with no further documentation of what values
/// it accepts or what they mean — kept as an opaque `UInt8` here
/// rather than guessing at an enum of session kinds.
///
/// Upstream explicitly sets `this.isEncrypted = true` in this
/// request's constructor — the same value `HuaweiPacket`'s own
/// `protected boolean isEncrypted = true;` base-class default already
/// provides, so this is a reaffirmation rather than a deviation (see
/// `GpsAndTimePackets.swift`'s file comment for the first instance of
/// this same pattern, and `CallsPackets.swift`'s `AnswerCallResponse`
/// for the deviating case). Purely documentary here, as elsewhere:
/// this file builds a plaintext TLV payload only and leaves envelope/
/// encryption composition to the caller.
public enum BreathSleepBreathRequest {
    public static let commandId: UInt8 = BreathCommand.sleepBreath.rawValue

    public static func payload(type: UInt8) -> [UInt8] {
        HuaweiTLV().put(0x01, type).serialize()
    }
}
