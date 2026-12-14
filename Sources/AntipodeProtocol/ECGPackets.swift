// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/ECG.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x23). Upstream's own file
// is tiny (42 lines) and declares exactly one command id.

import Foundation

/// `ECG.id` upstream.
public enum ECGService {
    public static let id: UInt8 = 0x23
}

/// `ECG.SetECGOpen.Request` upstream (phone -> watch): starts or
/// stops an ECG (electrocardiogram) capture. Upstream gives its one
/// parameter the bare name `state` with no further documentation of
/// what values it accepts — kept as an opaque `UInt8` here rather
/// than guessing at an open/closed enum.
///
/// Upstream explicitly sets `this.isEncrypted = true` here too — a
/// reaffirmation of `HuaweiPacket`'s own base-class default, not a
/// deviation from it (see `BreathPackets.swift`'s file comment for
/// the fuller explanation of this recurring, purely documentary note).
public enum ECGSetECGOpenRequest {
    public static let commandId: UInt8 = ECGCommand.setECGOpen.rawValue

    public static func payload(state: UInt8) -> [UInt8] {
        HuaweiTLV().put(0x01, state).serialize()
    }
}
