// Antipode — an independent iOS client for Huawei wearables
//
// One concrete P2P sub-service (see P2PPackets.swift for the shared
// outer envelope this rides inside of, as that file's tag `0x07`/
// `sendData`): the canned-reply chip text configuration. This is *not*
// the watch -> phone reply-delivery path (see
// NotificationReplyPackets.swift for that) — it only lets the phone
// push the short labels (e.g. "OK"/"Yes"/"No") the watch offers as
// quick-reply chips, and query what's currently stored on the watch.
// Very likely how the watch gets the chip labels a user taps to
// trigger an actual `NotificationReply`, but that link hasn't been
// confirmed live — nothing in this project has observed either
// exchange on the wire yet.
//
// Scope note, same as P2PPackets.swift: this ports the TLV *shape* of
// the inner payload only. Wiring it into an actual `P2PRequest` isn't
// done here (no live P2P session exists in this project yet), but the
// pieces line up like this, each sourced directly from
// `HuaweiP2PCannedRepliesService`/`HuaweiBaseP2PService`:
//
//     P2PRequest(
//         cmdId: .data,
//         sequenceId: <from HuaweiP2PManager.getNextSequence() equivalent>,
//         srcPackage: CannedRepliesP2PService.module,   // "hw.unitedevice.smsquick"
//         dstPackage: CannedRepliesP2PService.package,  // "com.huawei.watch.home"
//         srcFingerprint: "UniteDeviceManagement",      // HuaweiBaseP2PService.getLocalFingerprint()
//         dstFingerprint: CannedRepliesP2PService.fingerprint,
//         sendData: CannedRepliesUpdateRequest(replies: [...]).serialize().serialize()
//     )
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PCannedRepliesService.java
//     Copyright (C) 2024 Me7c7, José Rebelo
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Module/package/fingerprint identifiers `HuaweiP2PCannedRepliesService`
/// registers itself under — needed to address this sub-service inside a
/// `P2PRequest`'s `srcPackage`/`dstPackage`/`dstFingerprint`.
public enum CannedRepliesP2PService {
    public static let module = "hw.unitedevice.smsquick"
    public static let package = "com.huawei.watch.home"
    public static let fingerprint = "603AC6A57E2023E00C9C93BB539CA653DF3003EBA4E92EA1904BA4AAA5D938F0"
}

/// The three confirmed values of this sub-service's own inner `0x01`
/// command code (distinct from, and nested one layer inside,
/// `P2PRequest`/`P2PResponse`'s own `cmdId`).
public enum CannedRepliesCommandCode: Int32, Equatable {
    case query = 7001
    case update = 7002
    /// Upstream has a standing warning on this one, kept here rather
    /// than silently dropped: `registered()`'s call to `sendConnect()`
    /// is commented out with a note that it "can clean saved canned
    /// messages" on the watch and needs more research — so sending
    /// this isn't necessarily safe to wire up without first confirming
    /// that upstream's own caution still applies to this device.
    case connect = 7003
}

/// A trivial request carrying only the command code itself — covers
/// both `.query` and `.connect`.
public struct CannedRepliesCommandRequest: Equatable {
    public var code: CannedRepliesCommandCode

    public init(code: CannedRepliesCommandCode) {
        self.code = code
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV().put(0x01, code.rawValue)
    }
}

/// Phone -> watch: replace the watch's stored canned-reply chip text.
/// Upstream always sends at least `{"OK", "Yes", "No"}` by default —
/// its own comment notes replies "cannot be empty".
public struct CannedRepliesUpdateRequest: Equatable {
    public var replies: [String]

    public init(replies: [String]) {
        self.replies = replies
    }

    public func serialize() -> HuaweiTLV {
        let repliesObject = HuaweiTLV()
        for reply in replies {
            repliesObject.put(0x83, object: HuaweiTLV().put(0x04, reply))
        }
        return HuaweiTLV()
            .put(0x01, CannedRepliesCommandCode.update.rawValue)
            .put(0x82, object: repliesObject)
    }
}

/// Watch -> phone: either acknowledges `.connect`/`.update`, or — for
/// `.query` — carries back the currently stored chip text in `replies`.
///
/// **Not ported**: upstream's `parseDeviceReplies` pads/truncates
/// `replies` to a per-device "canned reply slot count" read from a
/// device-capability/coordinator object this project hasn't ported.
/// This type exposes exactly what the TLV itself contains instead —
/// whatever `0x83`/`0x04` entries are actually present, in order — so
/// it doesn't guess at a slot count never confirmed for the Watch Fit 4.
public struct CannedRepliesMessage: Equatable {
    /// Raw value of TLV tag `0x01`.
    public var code: Int32
    public var knownCode: CannedRepliesCommandCode? { CannedRepliesCommandCode(rawValue: code) }
    /// From tag `0x82`'s repeated `0x83` objects, each carrying a reply
    /// string in tag `0x04`. Empty when tag `0x82` is absent (always
    /// the case for anything other than a `.query` response).
    public var replies: [String]

    public init(tlv: HuaweiTLV) throws {
        code = try tlv.int32(0x01)
        if tlv.contains(0x82) {
            let repliesObject = try tlv.object(0x82)
            replies = repliesObject.objects(0x83).compactMap { try? $0.string(0x04) }
        } else {
            replies = []
        }
    }
}
