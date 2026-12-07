// Antipode — an independent iOS client for Huawei wearables
//
// The 8th P2P sub-service (see P2PPackets.swift for the shared outer
// envelope this rides inside of): turn-by-turn navigation. Phone pushes
// instructions to the watch during a navigation session started on the
// phone (OsmAnd via Gadgetbridge's generic AIDL navigation API, per
// upstream's own comment — not a Huawei Maps-specific feature).
//
// Easily the simplest sub-service payload format found in this project
// so far: no TLV, no JSON negotiation — just two literal ASCII command
// strings and one small JSON object, sent as raw bytes straight into
// the shared envelope's `sendData` (tag `0x07`).
//
// Ported here:
// - Service identity, including a confirmed override of the *ping*
//   package (`getPingPackage()`) away from the base class's default —
//   see `DirectionP2PService.pingPackage`.
// - The two literal outgoing commands and the turn-by-turn instruction
//   JSON shape.
// - Gadgetbridge's own cross-device `NavigationInfoSpec.ACTION_*`
//   table, mapped to this watch's icon-id vocabulary
//   (`actionToIconId`).
// - Every ack-code check upstream makes on its own outgoing commands —
//   including a confirmed, genuine bug in one of the three (see
//   `DirectionP2PService.isInstructionAckSuccessful`), transcribed
//   exactly rather than fixed.
//
// Explicitly NOT ported (host/Android-specific, not wire protocol):
// - The `Handler`/`Looper`-based resend timer (`sendNavigationInfo`)
//   and its `AtomicBoolean`/`AtomicInteger`/`AtomicReference` session
//   state (`isInProgress`, `isStarted`, `currCount`, `lastInstruction`).
//   The *behavior* that state machine implements — resend the last
//   instruction every `resendIntervalMillis` up to
//   `resendCountBeforeAutoEnd` times, then auto-end the session — is
//   documented on those two constants instead of reimplemented as
//   mutable state, consistent with how this project has handled every
//   other sub-service's own async orchestration.
// - `manager.getSupportProvider().getDeviceState()
//   .setNavigationAvailability(...)` — host device-state, set from
//   `sendGetVersion`'s result (a generic envelope-level operation
//   already covered by `P2PPackets.swift`; Direction adds nothing new
//   to it beyond calling it).
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PDirection.java
//                    model/NavigationInfoSpec.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - Service identity

public enum DirectionP2PService {
    public static let module = "com.huawei.maps.app"

    /// Upstream's own comment: this can also be `com.huawei.maps.watch.app`,
    /// in which case the fingerprint below would differ too. Only the
    /// value `getPackage()` actually returns is recorded; the
    /// alternative isn't guessed at.
    public static let package = "com.huawei.ohos.maps.app"

    public static let fingerprint = "com.huawei.ohos.maps.app_BE6sofwTFkNMSom4aaR6KF0TAtbNfZpqQ7iHI3XSqEdR1oxlZ2qYfJRBzidRW6M3D885bZdLAFgD08c9ODFDX6E="

    /// Overrides `HuaweiBaseP2PService.getLocalFingerprint()`'s default
    /// (`"UniteDeviceManagement"`, used verbatim by several other
    /// already-ported sub-services) with this service's own value.
    public static let localFingerprint = "DDAB0C1DB857B116AB1F7A41583F8B452A609CDBD9A2EF088F5592D6FADB5CFF"

    /// Overrides `HuaweiBaseP2PService.getPingPackage()`'s default
    /// (`"com.huawei.health"` — every ping impersonates the Huawei
    /// Health companion app's identity unless a sub-service says
    /// otherwise) to send pings as this service's own module identity
    /// instead. Confirmed by direct comparison against the base class;
    /// no other sub-service ported in this project so far overrides it.
    public static let pingPackage = module

    // MARK: Ack codes

    /// `onPingPacket`'s fixed return value: when the *watch* pings
    /// *this service* unprompted, the base class's generic auto-ack
    /// dispatch (see `P2PPackets.swift`'s "Update (2026-12-07)"
    /// section) always acks with this code, regardless of the ping's
    /// own content. The base class default (not overridden here) would
    /// have been `0xcf` instead — so this really is a deliberate,
    /// service-specific choice.
    public static let pingAckCode: Int32 = 0xcd

    /// `startNavigation`'s check on its own outgoing ping's response:
    /// either of these two codes is treated as success. `0xc9` is never
    /// explained upstream beyond being accepted alongside `0xca` — no
    /// comment distinguishes what each one means.
    public static let acceptedPingResponseCodes: Set<Int> = [0xca, 0xc9]

    /// `startNavigation`'s check on the "start navigation" command's
    /// ack, and `endNavigation`'s check on "end navigation"'s ack — a
    /// plain, correct comparison against the int literal `0xcf` (207).
    public static func isStartOrEndNavigationAckSuccessful(_ code: Int) -> Bool {
        code == 0xcf
    }

    /// `sendInstruction`'s own ack check — and a confirmed bug in
    /// upstream, not a porting mistake, transcribed exactly rather than
    /// corrected. Where `startNavigation`/`endNavigation` compare
    /// against the plain int literal `0xcf` (207, see
    /// `isStartOrEndNavigationAckSuccessful` above), `sendInstruction`
    /// instead compares against `(byte) 0xcf` — which Java's implicit
    /// widening turns into the *signed* value `-49`, not `207`, when
    /// compared to the `int` response code.
    ///
    /// `HuaweiTLV.getAsInteger` (confirmed by reading it directly)
    /// always parses a single-byte response code as *unsigned*
    /// (`bytes[0] & 0xFF`), so a real `0xcf` ack from the watch arrives
    /// as `207`, never `-49`. That means this check — as written
    /// upstream — is always true: every single turn-by-turn instruction
    /// ack is treated as a failure (`isInProgress.set(false)`),
    /// regardless of what the watch actually sent back. Combined with
    /// how `sendNavigationInfo`'s resend timer checks `isInProgress` at
    /// the start of every tick, this likely means the periodic resend
    /// loop silently stops resending after its first tick in practice,
    /// not after `resendCountBeforeAutoEnd` ticks as the constant below
    /// would suggest on its own.
    public static func isInstructionAckSuccessful(_ code: Int) -> Bool {
        code == -49
    }

    // MARK: Outgoing literal commands

    /// `startNavigation`'s command payload — the literal ASCII bytes
    /// of this exact string, not JSON or TLV.
    public static let startNavigationCommand: [UInt8] = Array("start navigation".utf8)

    /// `endNavigation`'s command payload, same shape as above.
    public static let endNavigationCommand: [UInt8] = Array("end navigation".utf8)

    // MARK: Resend timing (documented, not reimplemented as live state)

    /// `SEND_DELAY`: milliseconds between each resend of the current
    /// instruction while a navigation session is in progress.
    public static let resendIntervalMillis = 3_000

    /// `SEND_COUNT_BEFORE_END`: how many resends of the same
    /// instruction are allowed before upstream gives up and
    /// auto-ends the session on its own — upstream's own comment
    /// explains this exists because Gadgetbridge's generic
    /// navigation-source API (OsmAnd's AIDL interface) never signals
    /// navigation start or end by itself, only turn-by-turn updates.
    public static let resendCountBeforeAutoEnd = 10
}

// MARK: - Outgoing: turn-by-turn instruction

/// Mirrors `updateInstruction`'s own `Gson` object.
public struct NavigationInstruction: Equatable {
    public let distance: String
    public let iconId: String
    /// Upstream's own asymmetry, transcribed rather than "simplified"
    /// away: the wire field (`roadName`) is a JSON *array*
    /// (`JsonArray`), but exactly one element is ever put into it.
    /// Modeled here as a single string, with `serialize()` wrapping it
    /// back into a one-element array to match the wire shape.
    public let roadName: String

    public init(distance: String, iconId: String, roadName: String) {
        self.distance = distance
        self.iconId = iconId
        self.roadName = roadName
    }

    public func serialize() throws -> [UInt8] {
        let object: [String: Any] = [
            "distance": distance,
            "iconId": iconId,
            "roadName": [roadName],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        return Array(data)
    }
}

// MARK: - NavigationInfoSpec.ACTION_* -> this watch's icon-id vocabulary

/// Gadgetbridge's own cross-device navigation action constants
/// (`NavigationInfoSpec.ACTION_*`), not something Huawei-specific —
/// this is the generic model Gadgetbridge feeds every watch brand's own
/// `actionToIconId`-style function from. Recorded here only because
/// `actionToIconId` below switches on these exact values.
public enum NavigationAction: Int, Equatable {
    case continueStraight = 1
    case turnLeft = 2
    case turnLeftSlightly = 3
    case turnLeftSharply = 4
    case turnRight = 5
    case turnRightSlightly = 6
    case turnRightSharply = 7
    case keepLeft = 8
    case keepRight = 9
    case uturnLeft = 10
    case uturnRight = 11
    case offRoute = 12
    case roundaboutRight = 13
    case roundaboutLeft = 14
    case roundaboutStraight = 15
    case roundaboutUTurn = 16
    case finish = 17
    case merge = 18
}

/// Mirrors `HuaweiP2PDirection.actionToIconId` exactly, including its
/// `switch`'s own `default` fallthrough. Takes a plain `Int` rather
/// than `NavigationAction` because upstream switches on a raw `int`
/// with a `default` case — any value outside the known 1...18 range
/// (including `0`, or anything `NavigationInfoSpec` might add later
/// without a matching case here) falls through to `"unknown"`, exactly
/// as it does upstream.
///
/// Two entries are worth flagging as found, not "corrected": both
/// `.roundaboutLeft` and `.roundaboutStraight` map to an icon id
/// starting `roundabout_right_*` (`roundabout_right_4` and
/// `roundabout_right_1` respectively) — there is no `roundabout_left_*`
/// anywhere in this table. Either this watch's icon set only has a
/// "right" family, with the trailing number standing in for the actual
/// variant regardless of turn direction, or this is a genuine upstream
/// mix-up; nothing in the Java source says which, so it's transcribed
/// exactly as found rather than renamed or guessed at.
public func actionToIconId(_ action: Int) -> String {
    switch action {
    case NavigationAction.continueStraight.rawValue: return "straight"
    case NavigationAction.turnLeft.rawValue: return "turn_left"
    case NavigationAction.turnLeftSlightly.rawValue: return "turn_slight_left"
    case NavigationAction.turnLeftSharply.rawValue: return "turn_sharp_left"
    case NavigationAction.turnRight.rawValue: return "turn_right"
    case NavigationAction.turnRightSlightly.rawValue: return "turn_slight_right"
    case NavigationAction.turnRightSharply.rawValue: return "turn_sharp_right"
    case NavigationAction.keepLeft.rawValue: return "fork_left_3"
    case NavigationAction.keepRight.rawValue: return "fork_right_3"
    case NavigationAction.uturnLeft.rawValue: return "uturn_left"
    case NavigationAction.uturnRight.rawValue: return "uturn_right"
    case NavigationAction.offRoute.rawValue: return "default"
    case NavigationAction.roundaboutRight.rawValue: return "roundabout_right_5"
    case NavigationAction.roundaboutLeft.rawValue: return "roundabout_right_4"
    case NavigationAction.roundaboutStraight.rawValue: return "roundabout_right_1"
    case NavigationAction.roundaboutUTurn.rawValue: return "roundabout_right_8"
    case NavigationAction.finish.rawValue: return "end"
    case NavigationAction.merge.rawValue: return "merge"
    default: return "unknown"
    }
}
