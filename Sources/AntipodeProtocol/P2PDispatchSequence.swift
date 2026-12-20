// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiP2PManager.java`'s own step-order/decision logic sitting on
// top of the wire shapes already ported in `P2PPackets.swift`
// (`P2PRequest`/`P2PResponse`/`unsolicitedAck`). Scope: the rotating
// sequence-number counter (`getNextSequence`), the "wake app" link
// dispatch (`handleLink`/`handleWakeApp`), and `handlePacket`'s own
// cmdId/dstPackage-based decision between "this is a wake-app request,
// answer it myself" and "route to whichever registered sub-service
// owns this srcPackage".
//
// Out of scope, confirmed from source: the registry of
// `HuaweiBaseP2PService` instances itself (`registeredServices`,
// `supportedWakeApp`) is host-side object state -- an in-memory list of
// polymorphic service objects, and a path-to-handler map whose only
// registered entry (`HuaweiP2PWakeAppScreenshot`) actually drives the
// phone's screen and launches another app -- the same reasoning that
// ruled out `HuaweiAppManager`/`HuaweiDataSyncManager` in an earlier
// survey (recorded in RESEARCH.md). What IS portable is the *decision*
// logic that consults that registry; this file models the registry's
// answers (is a path registered, did waking it succeed, is a service
// registered for this srcPackage) as caller-supplied parameters rather
// than guessing at or hardcoding them, per this project's established
// convention that host-side capability/state answers are always taken,
// never invented.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiP2PManager.java
//     Copyright (C) 2024-2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

// MARK: - Sequence counter

/// Upstream's rotating `private short sequence = 1` field.
public struct P2PDispatchState: Equatable {
    public var sequence: Int16 = 1

    public init() {}
}

// MARK: - Wake-app link dispatch

/// Upstream's `handleLink`'s own guard, stopping short of the registry
/// lookup it would otherwise do (host state, see this file's header).
/// A recognized link is reduced to the bare path Android's
/// `Uri.parse(link).getPath()` would return for it: confirmed that with
/// both accepted prefixes fixing the scheme and host, the path is
/// simply everything from the first `/` after `healthapp` onward, up
/// to (not including) any `?`/`#` -- `getPath()`'s own query/fragment
/// stripping, matched here rather than assumed away.
public enum P2PLinkDispatch: Equatable {
    /// Upstream's `0xd2`, returned directly for an empty link or one
    /// that doesn't start with either accepted scheme prefix.
    case unsupported
    case wakeAppPath(String)
}

/// The two confirmed scheme prefixes upstream's `handleLink` accepts;
/// anything else (including an empty link) is rejected outright.
/// Confirmed directly from source -- both share the same
/// `huaweischeme://healthapp` scheme and host, differing only in which
/// top-level path they allow.
private let p2pWakeAppSchemePrefixes = [
    "huaweischeme://healthapp/router/",
    "huaweischeme://healthapp/home/",
]

/// The fixed scheme+host portion common to both prefixes above --
/// *not* the same as either full prefix, since `/router/`/`/home/` are
/// themselves part of the path `Uri.getPath()` would return (confirmed:
/// for `huaweischeme://healthapp/router/device/screenshot`,
/// `getPath()` is `/router/device/screenshot`, keeping the leading
/// path segment rather than consuming it the way the guard's own match
/// does).
private let p2pWakeAppSchemeHost = "huaweischeme://healthapp"

/// Upstream's four confirmed result codes across `handleLink` and
/// `handleWakeApp`. All four are forwarded upstream as the same `int`
/// to `sendAck`, but are kept as distinct cases here so a caller
/// inspecting *why* a request failed doesn't have to memorize four
/// hex literals.
public enum P2PWakeAppResultCode: Int32, Equatable {
    /// Upstream's `0xd1`: the registered handler's `onWakeApp` returned
    /// `true`.
    case success = 0xd1
    /// Upstream's `0xd2`: either `handleLink`'s own scheme guard
    /// rejected the link, or a registered handler's `onWakeApp`
    /// returned `false`.
    case unsupportedLink = 0xd2
    /// Upstream's `0xcc`: `handleWakeApp`'s own guard -- the response
    /// carried no data at all.
    case noResponseData = 0xcc
    /// Upstream's `0xcd`: response data was present but didn't decode
    /// to a usable link (`TODO: support other TLV.`, upstream's own
    /// comment on this fallthrough).
    case noRecognizedTlv = 0xcd
}

/// Upstream's `handleWakeApp`'s own two-step result: either it already
/// has a final code to send back (no data, or no recognized link), or
/// it has reduced the response down to a path and needs the caller to
/// resolve the registry lookup via `afterWakeAppPathLookup` below.
public enum P2PWakeAppDispatch: Equatable {
    case result(P2PWakeAppResultCode)
    case wakeAppPath(String)
}

public enum P2PDispatchSequence {
    /// Upstream's `getNextSequence()`. Note the `- 1`, confirmed
    /// directly from source: this deliberately never lets `sequence`
    /// reach `Short.MAX_VALUE` itself, not merely avoiding signed
    /// overflow (which stopping at `Short.MAX_VALUE - 1` would do on
    /// its own with a plain `+ 1` wraparound at that boundary anyway).
    public static func nextSequence(_ state: P2PDispatchState) -> (state: P2PDispatchState, sequence: Int16) {
        var state = state
        state.sequence = Int16((Int(state.sequence) + 1) % (Int(Int16.max) - 1))
        return (state, state.sequence)
    }

    /// Upstream's `handleLink`.
    public static func handleLink(_ link: String) -> P2PLinkDispatch {
        guard !link.isEmpty,
            p2pWakeAppSchemePrefixes.contains(where: { link.hasPrefix($0) })
        else {
            return .unsupported
        }
        // Drop only the fixed scheme+host, not the matched prefix's own
        // "/router/"/"/home/" segment -- that segment is part of the
        // path, not consumed by it (see p2pWakeAppSchemeHost's doc
        // comment).
        let afterHost = link.dropFirst(p2pWakeAppSchemeHost.count)
        let path = afterHost.prefix { $0 != "?" && $0 != "#" }
        return .wakeAppPath(String(path))
    }

    /// Continues `handleLink` once the caller has consulted its own
    /// registry. `isRegisteredPath`/`wakeSucceeded` stand in for
    /// `supportedWakeApp.get(path) != null` and that handler's own
    /// `onWakeApp(...)` return value -- both genuine host-side answers
    /// (the registry's contents, and whatever waking the target app
    /// actually did), supplied by the caller rather than guessed at
    /// here. Upstream short-circuits with `&&`, so a path with no
    /// registered handler never asks whether waking "succeeded" --
    /// matched here by `isRegisteredPath` gating whether
    /// `wakeSucceeded` is even consulted.
    public static func afterWakeAppPathLookup(
        isRegisteredPath: Bool,
        wakeSucceeded: Bool
    ) -> P2PWakeAppResultCode {
        isRegisteredPath && wakeSucceeded ? .success : .unsupportedLink
    }

    /// Upstream's `handleWakeApp`. Parses `respData` for TLV tag
    /// `0x04` (the link string) and, if present and non-empty,
    /// dispatches into `handleLink`'s own guard exactly as upstream
    /// chains the two methods.
    ///
    /// **A deliberate fidelity divergence, not an oversight**: upstream
    /// calls `tlv.parse(respData)` completely unguarded -- not even
    /// wrapped in upstream's own surrounding `try`/`catch
    /// (MissingTagException)`, which only covers the `getString(0x04)`
    /// call after it -- so a genuinely malformed buffer would propagate
    /// as an uncaught runtime exception there. This port has no
    /// unchecked-exception equivalent to propagate into, so a parse
    /// failure here is folded into the same `.noRecognizedTlv` result
    /// `handleWakeApp` already returns when tag `0x04` is absent, rather
    /// than left to crash or silently produce a wrong path.
    public static func handleWakeApp(respData: [UInt8]?) -> P2PWakeAppDispatch {
        guard let respData, !respData.isEmpty else {
            return .result(.noResponseData)
        }
        guard let tlv = try? HuaweiTLV().parse(respData),
            tlv.contains(0x04),
            let link = try? tlv.string(0x04),
            !link.isEmpty
        else {
            return .result(.noRecognizedTlv)
        }
        switch handleLink(link) {
        case .unsupported:
            return .result(.unsupportedLink)
        case .wakeAppPath(let path):
            return .wakeAppPath(path)
        }
    }

    // MARK: - Packet dispatch

    /// Upstream's `handlePacket`'s own routing decision, stopping
    /// short of the registry walk it would otherwise do for the
    /// "route to service" case (host state, see this file's header).
    ///
    /// **Confirmed directly from source, and easy to misread**: the
    /// "is this a wake-app request addressed to me" check only ever
    /// fires for `cmdId == .ping` (TLV tag `0x01` value `1`) -- not
    /// `.data`, which the "an app is messaging me" framing might
    /// suggest -- gated on `dstPackage`'s own dot-split having a third
    /// segment (`split[2]`, i.e. index `2`) equal to the literal
    /// string `"wakeapp"`. A `.data`, `.ack`, or `.getVersion` packet
    /// always falls through to the "route to service" case below,
    /// whatever its `dstPackage` looks like.
    public enum PacketDispatch: Equatable {
        case wakeAppRequest
        case routeToService(srcPackage: String)
    }

    public static func handlePacket(
        cmdId: UInt8,
        srcPackage: String,
        dstPackage: String
    ) -> PacketDispatch {
        if cmdId == P2PCommandId.ping.rawValue {
            // omittingEmptySubsequences: false to track Java's
            // String.split("\\.")'s own preservation of internal empty
            // segments (it only drops *trailing* empty strings, which
            // this project has no realistic dstPackage input for
            // anyway) more closely than the stdlib default would.
            let segments = dstPackage.split(separator: ".", omittingEmptySubsequences: false)
            if segments.count > 2, segments[2] == "wakeapp" {
                return .wakeAppRequest
            }
        }
        return .routeToService(srcPackage: srcPackage)
    }
}
