// Antipode — an independent iOS client for Huawei wearables
//
// RESEARCH.md's P2P section (open question #4) found that every `P2P`
// (0x34/0x01) packet captured live so far is the *same outer envelope*
// shared by several unrelated sub-services (calendar sync, canned
// replies, contacts, workout/track sync, app icons, screenshots, ...),
// multiplexed by `srcPackage`/`dstPackage` rather than by `commandId`.
// This file ports that outer envelope only — the generic
// request/response shape every sub-service rides inside of — not any
// individual sub-service's own payload format (those live inside tag
// `0x07`/`sendData`, opaque to this layer, and are a different porting
// job each).
//
// Every `cmdId` value below is directly sourced, not guessed: `ping`/
// `data` are the two cases `HuaweiBaseP2PService.handlePacket` branches
// on by name; `ack` is the literal value `HuaweiP2PManager.sendAck`
// constructs a request with; `getVersion` is what
// `HuaweiBaseP2PService.sendGetVersion` sends (gated upstream behind a
// device-capability check this project hasn't ported).
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/P2P.java
//                    (P2PCommand.Request/Response)
//                    service/devices/huawei/HuaweiP2PManager.java
//                    (sequencing, ack, dispatch-by-srcPackage)
//                    service/devices/huawei/p2p/HuaweiBaseP2PService.java
//                    (the four cmdId values and when each is sent)
//     Copyright (C) 2024 Me7c7; (C) 2024-2025 Me7c7, José Rebelo
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - P2P (service 0x34 / command 0x01)

/// The four confirmed values of `P2PRequest`/`P2PResponse`'s `cmdId`
/// (TLV tag `0x01`) — see this file's header for where each is sourced.
public enum P2PCommandId: UInt8, Equatable {
    case ping = 1
    case data = 2
    case ack = 3
    case getVersion = 4
}

/// Phone -> watch (or watch -> phone — `HuaweiBaseP2PService.sendCommand`
/// and `HuaweiP2PManager.sendAck` both build this same shape in either
/// direction over the generic envelope). `srcFingerprint`/`dstFingerprint`
/// are only ever sent upstream when `cmdId == .data`; `sendCode` only
/// when `cmdId == .ack`.
public struct P2PRequest: Equatable {
    public var cmdId: P2PCommandId
    public var sequenceId: Int16
    public var srcPackage: String
    public var dstPackage: String
    public var srcFingerprint: String?
    public var dstFingerprint: String?
    public var sendData: [UInt8]?
    public var sendCode: Int32?

    public init(
        cmdId: P2PCommandId,
        sequenceId: Int16,
        srcPackage: String,
        dstPackage: String,
        srcFingerprint: String? = nil,
        dstFingerprint: String? = nil,
        sendData: [UInt8]? = nil,
        sendCode: Int32? = nil
    ) {
        self.cmdId = cmdId
        self.sequenceId = sequenceId
        self.srcPackage = srcPackage
        self.dstPackage = dstPackage
        self.srcFingerprint = srcFingerprint
        self.dstFingerprint = dstFingerprint
        self.sendData = sendData
        self.sendCode = sendCode
    }

    public func serialize() -> HuaweiTLV {
        let tlv = HuaweiTLV()
            .put(0x01, cmdId.rawValue)
            .put(0x02, sequenceId)
            .put(0x03, srcPackage)
            .put(0x04, dstPackage)
        if cmdId == .data {
            if let srcFingerprint { tlv.put(0x05, srcFingerprint) }
            if let dstFingerprint { tlv.put(0x06, dstFingerprint) }
        }
        if let sendData, !sendData.isEmpty {
            tlv.put(0x07, sendData)
        }
        if cmdId == .ack, let sendCode {
            tlv.put(0x08, sendCode)
        }
        return tlv
    }
}

public struct P2PResponse: Equatable {
    /// Raw value of TLV tag `0x01`. Kept alongside `knownCmdId` (not
    /// just the enum) because this is also how a *sub-service* payload
    /// would eventually be distinguished from an envelope-level value
    /// this project hasn't seen yet.
    public var cmdId: UInt8
    public var knownCmdId: P2PCommandId? { P2PCommandId(rawValue: cmdId) }
    public var sequenceId: Int16
    public var srcPackage: String
    public var dstPackage: String
    public var srcFingerprint: String?
    public var dstFingerprint: String?
    public var respData: [UInt8]?
    /// TLV tag `0x08`, read with `asInteger` rather than a fixed width.
    /// Upstream's own comment on this field: Huawei's firmware sends it
    /// as a single byte from the watch but Gadgetbridge sends it as a
    /// 4-byte integer to the watch — i.e. the width is known to vary by
    /// direction on real devices, not just a theoretical concern.
    public var respCode: Int

    public init(tlv: HuaweiTLV) throws {
        cmdId = try tlv.byte(0x01)
        sequenceId = try tlv.int16(0x02)
        srcPackage = try tlv.string(0x03)
        dstPackage = try tlv.string(0x04)
        srcFingerprint = tlv.contains(0x05) ? try tlv.string(0x05) : nil
        dstFingerprint = tlv.contains(0x06) ? try tlv.string(0x06) : nil
        respData = tlv.contains(0x07) ? try tlv.bytes(0x07) : nil
        respCode = tlv.contains(0x08) ? try tlv.asInteger(0x08) : 0
    }
}

// MARK: - Update (2026-12-07): unsolicited-packet auto-ack

// Found while porting `HuaweiP2PDirection` (`DirectionP2PPackets.swift`),
// but confirmed in the shared base class, not that sub-service:
// `HuaweiBaseP2PService.handlePacket` has two paths, not one. If an
// incoming packet's `sequenceId` matches something *this side* is
// waiting on (a reply to our own `sendPing`/`sendCommand`/
// `sendGetVersion`), it's handed to that call's own callback — the
// `P2PRequest`/`P2PResponse` round trip already modeled above. But if
// the sequence isn't recognized (the watch initiating unprompted —
// `cmdId == .ping` or `cmdId == .data`), the base class automatically
// builds and sends an ack of its own, via `HuaweiP2PManager.sendAck`
// (confirmed: `cmdId` 3, `srcPackage`/`dstPackage` swapped from the
// packet being acked, no `sendData`, just the response code). For
// `cmdId == .data` specifically, `handleData(respData)` is *also*
// invoked on the sub-service — both the ack and the data handling
// happen, not one or the other.
//
// The response code in that auto-ack is `0xcf` by default for both
// cmdId cases (`onPingPacket`/`onDataPacket`'s base-class
// implementations), but either is a per-sub-service override point —
// confirmed in practice by `HuaweiP2PDirection`, which overrides
// `onPingPacket` to always return `0xcd` instead (see
// `DirectionP2PService.pingAckCode`) while leaving `onDataPacket` at
// the shared default.
//
// Not ported here: the `sequenceId` bookkeeping (`waitPackets`, a
// `ConcurrentHashMap` the live manager owns) that decides *which* of
// the two paths a given incoming packet takes — that's session state,
// not wire format. What's portable is the ack's own shape, below.

/// `HuaweiBaseP2PService.handlePacket`'s automatic ack for an
/// unsolicited incoming ping or data packet, addressed as a reply to
/// `response` (`srcPackage`/`dstPackage` swapped) with whatever code
/// the sub-service decided on.
public func unsolicitedAck(replyingTo response: P2PResponse, code: Int32) -> P2PRequest {
    P2PRequest(
        cmdId: .ack,
        sequenceId: response.sequenceId,
        srcPackage: response.dstPackage,
        dstPackage: response.srcPackage,
        sendCode: code
    )
}
