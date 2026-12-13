// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/WorkMode.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x26). Upstream's own file is
// tiny (57 lines) and, at the time this port was written, contains
// exactly ONE live, compiled class: `SwitchStatusRequest`. The other
// two "classes" that appear in the source — `ModeStatus` (would-be id
// `0x01`) and `FootWear` (would-be id `0x03`) — are entirely commented
// out:
//
//     /*
//      * public static class ModeStatus {
//      *     public static final byte id = 0x01;
//      *     public static final int autoDetectMode  = 0x01;
//      *     public static final int footWear  = 0x02;
//      * }
//      */
//
//     /*
//      * public static class FootWear {
//      *     public static final byte id = 0x03;
//      *     public static final int AutoDetectMode  = 0x01;
//      *     public static final int FootWear  = 0x02;
//      * }
//      */
//
// Neither block has ever been compiled, has no `extends HuaweiPacket`,
// no constructor, and no parsing/serialization logic — it's leftover
// scaffolding (or a note-to-self) from upstream's own author, not a
// protocol upstream ever committed to. Per this project's own rule of
// never guessing an unconfirmed protocol id/name into the codebase,
// this port deliberately does NOT invent `WorkModeModeStatus...` or
// `WorkModeFootWear...` types. Their existence is recorded here (and
// in `WorkModeCommand`'s own doc comment) purely so a reader
// cross-referencing the Java source isn't surprised by the gap.

import Foundation

/// `WorkMode.id` upstream.
public enum WorkModeService {
    public static let id: UInt8 = 0x26
}

/// `WorkMode.SwitchStatusRequest` upstream: phone→watch, turning
/// "automatic work mode" (upstream's own term; this project has no
/// further context on what the watch does with the flag) on or off.
///
/// Upstream declares `setStatus = 0x01` as a public constant on this
/// class but never actually reads it anywhere in the constructor body
/// — the single TLV write below goes straight to the literal tag
/// `0x01` instead of to `setStatus`. Confirmed by reading the full
/// (very short) `WorkMode.java` directly: this isn't a Swift-porting
/// omission, it's upstream's own dead constant. Kept here for
/// faithfulness and so a reader comparing against the Java source
/// doesn't wonder where it went.
public enum WorkModeSwitchStatusRequest {
    public static let commandId: UInt8 = WorkModeCommand.switchStatus.rawValue

    /// `WorkMode.SwitchStatusRequest.setStatus` upstream — declared,
    /// never referenced by upstream's own constructor. Not used by
    /// `payload(autoWorkMode:)` below either, to match.
    public static let setStatus: Int32 = 0x01

    /// Builds the TLV payload: a single boolean flag at tag `0x01`.
    public static func payload(autoWorkMode: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, autoWorkMode).serialize()
    }
}
