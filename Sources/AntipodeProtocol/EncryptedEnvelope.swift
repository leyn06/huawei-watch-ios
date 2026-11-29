// Antipode — an independent iOS client for Huawei wearables
//
// Ports the encrypted-packet ENVELOPE format — the outer TLV wrapping that
// replaces a packet's plaintext payload whenever transactions are
// encrypted — from:
//
//     Gadgetbridge — devices/huawei/HuaweiTLV.java
//                    (encryptRaw/encrypt, decryptRaw/decrypt)
//                    devices/huawei/HuaweiConstants.java
//                    (CryptoTags: the three tag numbers this envelope uses)
//     Copyright (C) 2024 Gadgetbridge contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This is the piece that connects two previously separate, already-ported
// building blocks: Crypto.swift (the AES/HMAC primitives, from the
// now-merged crypto-port Antipode request) and Framing.swift (packet
// slicing/CRC16, ported earlier, with a HuaweiPacketCrypto protocol left
// as a speculative seam for this exact purpose). Neither file described
// how a plaintext TLV payload and an IV actually become the bytes that
// travel inside a framed packet — that's what's ported here, now that
// reading HuaweiTLV.java directly (rather than guessing at the seam's
// shape) shows it's a flat three-tag TLV, not a nested value under one
// tag of an otherwise-ordinary payload. That's also why this doesn't
// conform to `HuaweiPacketCrypto` as written: that protocol assumed raw
// `[UInt8]` in and out, but the real wire format operates on whole TLVs
// and needs the AES mode and IV as separate inputs the protocol had no
// room for. Framing.swift's doc comment already flagged that protocol as
// "a starting proposal... not a contract that PR is required to match
// exactly" — this is that deviation, now that the real shape is known.
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// The three TLV tag numbers Gadgetbridge's `HuaweiConstants.CryptoTags`
/// defines (confirmed directly from source, not inferred): `encryption`
/// is a boolean flag marking a TLV as an encrypted envelope rather than
/// the real payload; `initVector` and `cipherText` hold the IV and AES
/// output respectively. An encrypted packet's *entire* top-level TLV is
/// exactly these three tags — this replaces the plaintext payload
/// wholesale, rather than nesting it inside one tag of an
/// otherwise-unencrypted TLV.
public enum HuaweiCryptoTags {
    public static let encryption: UInt8 = 0x7C
    public static let initVector: UInt8 = 0x7D
    public static let cipherText: UInt8 = 0x7E
}

public enum HuaweiEnvelopeError: Error, Equatable {
    /// `isEnvelope` was false: `0x7C` was missing, or present but not
    /// `true`. Distinguished from a TLV-parsing error so callers can
    /// tell "not encrypted" apart from "malformed envelope".
    case notAnEnvelope
}

/// Wraps/unwraps the three-tag encrypted envelope around a plaintext TLV
/// payload. `isEnvelope` has no AES dependency and is available on every
/// platform; `wrap`/`unwrap` need `HuaweiCrypto` (Crypto.swift), which —
/// like that file — only exists where CryptoKit/CommonCrypto do.
public enum HuaweiEnvelope {
    /// Matches upstream's `tlv.contains(0x7C) && tlv.getBoolean(0x7C)`
    /// check in `HuaweiPacket.attemptDecrypt`: `true` iff `tlv` is an
    /// encrypted envelope rather than an ordinary plaintext TLV.
    public static func isEnvelope(_ tlv: HuaweiTLV) -> Bool {
        (try? tlv.bool(HuaweiCryptoTags.encryption)) == true
    }
}

#if canImport(CryptoKit) && canImport(CommonCrypto)
extension HuaweiEnvelope {
    /// Encrypts `plaintext.serialize()` and wraps the result (plus `iv`)
    /// in the three-tag envelope. `useGCM`/`key` pick the AES variant and
    /// key — a session-negotiated choice upstream
    /// (`ParamsProvider.getEncryptMethod() == 0x01 ||
    /// ParamsProvider.getDeviceSupportType() == 0x04` in
    /// `HuaweiTLV.encryptRaw`), so it's a parameter here too, not
    /// something this type decides on its own. `iv` should come from
    /// `HuaweiCrypto.initializationVector(counter:)` — generating it,
    /// and tracking the counter across calls, is the caller's job, since
    /// a single `wrap` call has no session state of its own to keep it
    /// in.
    public static func wrap(
        _ plaintext: HuaweiTLV,
        useGCM: Bool,
        key: [UInt8],
        iv: [UInt8]
    ) throws -> HuaweiTLV {
        let ciphertext = try HuaweiCrypto.encrypt(
            useGCM: useGCM, message: plaintext.serialize(), key: key, iv: iv
        )
        return HuaweiTLV()
            .put(HuaweiCryptoTags.encryption, true)
            .put(HuaweiCryptoTags.initVector, iv)
            .put(HuaweiCryptoTags.cipherText, ciphertext)
    }

    /// Inverse of `wrap`: extracts the IV and ciphertext from the
    /// envelope, decrypts, and re-parses the result as the plaintext TLV
    /// it was before encryption — matching upstream's
    /// `HuaweiTLV.decrypt(paramsProvider)`, which replaces its own
    /// `valueMap` with the decrypted contents in place. This port
    /// returns a new `HuaweiTLV` instead, consistent with the rest of
    /// this package treating `HuaweiTLV` as a value type to build and
    /// parse rather than mutate.
    public static func unwrap(
        _ tlv: HuaweiTLV,
        useGCM: Bool,
        key: [UInt8]
    ) throws -> HuaweiTLV {
        guard isEnvelope(tlv) else { throw HuaweiEnvelopeError.notAnEnvelope }
        let iv = try tlv.bytes(HuaweiCryptoTags.initVector)
        let ciphertext = try tlv.bytes(HuaweiCryptoTags.cipherText)
        let plaintext = try HuaweiCrypto.decrypt(useGCM: useGCM, message: ciphertext, key: key, iv: iv)
        return try HuaweiTLV().parse(plaintext)
    }
}
#endif
