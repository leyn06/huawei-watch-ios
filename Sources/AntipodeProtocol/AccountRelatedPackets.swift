// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the AccountRelated top-level service
// from:
//
//     Gadgetbridge — devices/huawei/packets/AccountRelated.java
//     Copyright (C) 2024 Damien Gaignon, Vitalii Tomin
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A fourth non-P2P top-level service (service id 0x1A), ported in the
// same plain-payload-building style as
// AlarmsPackets.swift/GpsAndTimePackets.swift/ContactsPackets.swift.
// All three responses upstream are empty `HuaweiPacket` subclasses
// with no `parseTlv()` override at all — there's nothing to parse, so
// no response type is ported here either; the caller only needs to
// know whether the generic transport-level ack succeeded.
//
// One real asymmetry worth transcribing precisely rather than
// smoothing over: `SendAccountToDevice`'s "empty account" case writes
// a bare, value-less tag `0x01` (`tlv.put(0x01)`), while
// `SendExtendedAccountToDevice`'s own "empty account" case instead
// writes an explicit zero byte (`tlv.put(0x01, (byte) 0x00)`) — two
// different on-the-wire representations of "no account", confirmed
// from source, not unified into one here.

import Foundation

/// `AccountRelated.id` upstream.
public enum AccountRelatedService {
    public static let id: UInt8 = 0x1A
}

/// Builds the plaintext payload for
/// `AccountRelated.SendAccountToDevice.Request`
/// (`AccountRelatedCommand.sendAccountToDevice`, 0x01).
public enum SendAccountToDeviceRequest {
    public static let commandId: UInt8 = AccountRelatedCommand.sendAccountToDevice.rawValue

    /// An empty `account` string is sent as a bare, value-less tag
    /// `0x01` — not an empty-string value, and not a zero byte either
    /// (contrast `SendExtendedAccountToDeviceRequest.payload`, below).
    public static func payload(account: String) -> [UInt8] {
        let tlv = HuaweiTLV()
        if !account.isEmpty {
            tlv.put(0x01, account)
        } else {
            tlv.put(0x01)
        }
        return tlv.serialize()
    }
}

/// Builds the plaintext payload for
/// `AccountRelated.SendExtendedAccountToDevice.Request`
/// (`AccountRelatedCommand.sendExtendedAccountToDevice`, 0x05).
public enum SendExtendedAccountToDeviceRequest {
    public static let commandId: UInt8 = AccountRelatedCommand.sendExtendedAccountToDevice.rawValue

    /// An empty `account` string is sent as an explicit zero byte
    /// under tag `0x01` — not a bare tag (contrast
    /// `SendAccountToDeviceRequest.payload`, above). Tag `0x03` is
    /// only emitted at all when `accountPairingOptimization` is
    /// `true`; when `false`, the tag is omitted entirely rather than
    /// sent as a zero/false value.
    public static func payload(accountPairingOptimization: Bool, account: String) -> [UInt8] {
        let tlv = HuaweiTLV()
        if !account.isEmpty {
            tlv.put(0x01, account)
        } else {
            tlv.put(0x01, UInt8(0x00))
        }
        if accountPairingOptimization {
            tlv.put(0x03, UInt8(0x01))
        }
        return tlv.serialize()
    }
}

/// Builds the plaintext payload for
/// `AccountRelated.SendCountryCodeToDevice.Request`
/// (`AccountRelatedCommand.sendCountryCodeToDevice`, 0x0A).
public enum SendCountryCodeToDeviceRequest {
    public static let commandId: UInt8 = AccountRelatedCommand.sendCountryCodeToDevice.rawValue

    /// `siteId` is upstream's own boxed, nullable `Byte` — `nil` here
    /// omits tag `0x02` entirely, matching upstream's own
    /// `if (siteId != null)` guard.
    public static func payload(countryCode: String, siteId: Int8? = nil) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, countryCode)
        if let siteId {
            tlv.put(0x02, UInt8(bitPattern: siteId))
        }
        return tlv.serialize()
    }
}
