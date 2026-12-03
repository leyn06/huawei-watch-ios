// Antipode — an independent iOS client for Huawei wearables
//
// PairingSequence.swift ported the *order* these requests fire in.
// Crypto.swift already ported the digest/key-derivation math each one
// leans on. What was still missing — the actual TLV tag layout of each
// DeviceConfig (service 0x01) pairing request/response — is what this
// file adds: `LinkParams`, `DeviceStatus`, `SecurityNegotiation`,
// `PinCode`, `Auth`, `BondParams`, `Bond`. None of these are
// `isEncrypted` upstream, so there's no envelope wrapping to worry
// about here (compare EncryptedEnvelope.swift, which is for payloads
// that *are* wrapped).
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/DeviceConfig.java
//                    (LinkParams/DeviceStatus/SecurityNegotiation/
//                    PinCode/Auth/BondParams/Bond nested classes)
//                    service/devices/huawei/requests/GetAuthRequest.java
//                    service/devices/huawei/requests/GetBondParamsRequest.java
//                    service/devices/huawei/requests/GetBondRequest.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// SCOPE NOTE: this ports the TLV *shapes* — what bytes go in which tag
// — plus the orchestration that's confirmed and self-contained
// (`AuthRequest`'s challenge/nonce, via `HuaweiCrypto.digestChallenge`).
// It does NOT yet model the *session state* `BondRequest`'s `iv` and
// `secretKey` are read from upstream (`paramsProvider.getIv()` /
// `paramsProvider.getSecretKey()`) — that state now has a fully traced,
// sourced origin (see `BondRequest`'s own doc comment below), but no
// Swift type owns it yet, since nothing in this project runs a live
// pairing session yet. Modeling it is future work, not a gap in
// understanding.

import Foundation

// MARK: - LinkParams (service 0x01 / command 0x01)

/// The very first request of a pairing session. `deviceType == .aw`
/// adds one extra tag (`0x06`) that no other device type sends —
/// otherwise identical across device types.
public struct LinkParamsRequest: Equatable {
    public var deviceType: HuaweiDeviceType

    public init(deviceType: HuaweiDeviceType) {
        self.deviceType = deviceType
    }

    public func buildRequestTLV() -> HuaweiTLV {
        let tlv = HuaweiTLV().put(0x01).put(0x02).put(0x03).put(0x04)
        if deviceType == .aw {
            tlv.put(0x06)
        }
        return tlv
    }
}

/// Every later branching decision in the pairing sequence (which
/// `HuaweiAuthMode`, which `HuaweiHiChainOperation` path, how
/// `AuthRequest`'s challenge is digested) reads one of these fields.
public struct LinkParamsResponse: Equatable {
    public var protocolVersion: UInt8
    public var sliceSize: Int16
    public var mtu: Int16
    public var interval: Int16
    /// From the *second* byte of tag `0x05` — see `serverNonce` below.
    public var authVersion: UInt8
    /// The 16 bytes of tag `0x05` starting at offset 2. Tag `0x05` is a
    /// single packed field upstream, not one tag per value: byte 0 is
    /// unused by Gadgetbridge, byte 1 is `authVersion`, bytes 2...17
    /// are this nonce. Reproduced exactly rather than "cleaned up" into
    /// separate tags, since that packing is what's actually on the
    /// wire.
    public var serverNonce: [UInt8]
    /// This is `authMode` everywhere else in this project (PairingSequence.swift,
    /// RESEARCH.md section 7) — upstream's own field name on the
    /// `LinkParams.Response` struct is `deviceSupportType`, kept here
    /// to match the wire/source naming; `paramsProvider.setDeviceSupportType(...)`
    /// is literally what `paramsProvider.getAuthMode()` reads back
    /// elsewhere.
    public var deviceSupportType: UInt8
    public var authAlgo: UInt8
    public var bondState: UInt8
    public var encryptMethod: UInt8

    public init(tlv: HuaweiTLV) throws {
        protocolVersion = (try? tlv.byte(0x01)) ?? 0
        sliceSize = (try? tlv.int16(0x02)) ?? 0x00f4
        mtu = (try? tlv.int16(0x03)) ?? 0x0014
        interval = (try? tlv.int16(0x04)) ?? 0

        let packed = try tlv.bytes(0x05)
        guard packed.count >= 18 else {
            throw TLVParseError("LinkParams tag 0x05 is \(packed.count) bytes, need at least 18 (1 unused + 1 authVersion + 16 serverNonce)")
        }
        authVersion = packed[1]
        serverNonce = Array(packed[2..<18])

        deviceSupportType = (try? tlv.byte(0x07)) ?? 0
        authAlgo = (try? tlv.byte(0x08)) ?? 0
        bondState = (try? tlv.byte(0x09)) ?? 0
        encryptMethod = (try? tlv.byte(0x0C)) ?? 0
    }
}

// MARK: - DeviceStatus (service 0x01 / command 0x16)

public struct DeviceStatusRequest: Equatable {
    /// `true` asks for status (tag `0x01`, empty value); `false` is a
    /// "notify" variant (tag `0x02` = `0x00`) that upstream's wrapper
    /// also supports but `HuaweiPairingSequence` only ever uses the
    /// `askStatus` form.
    public var askStatus: Bool

    public init(askStatus: Bool) {
        self.askStatus = askStatus
    }

    public func buildRequestTLV() -> HuaweiTLV {
        askStatus ? HuaweiTLV().put(0x01) : HuaweiTLV().put(0x02, UInt8(0x00))
    }
}

/// See `HuaweiPairingSequence.isAlreadyBonded(deviceStatus:deviceType:)`
/// in PairingSequence.swift for what this value decides.
public struct DeviceStatusResponse: Equatable {
    /// `nil` when tag `0x01` is absent — upstream's own comment: "AW70
    /// doesn't seem to have this", and defaults to `-1` in that case.
    /// Kept as `nil` here, rather than pre-defaulted to `-1`, so
    /// `isAlreadyBonded`'s own `deviceStatus ?? -1` stays the one place
    /// that encodes that default.
    public var status: Int8?

    public init(tlv: HuaweiTLV) throws {
        status = tlv.contains(0x01) ? Int8(bitPattern: try tlv.byte(0x01)) : nil
    }
}

// MARK: - SecurityNegotiation (service 0x01 / command 0x33)

public struct SecurityNegotiationRequest: Equatable {
    public var authMode: UInt8
    public var deviceUUID: [UInt8]
    /// Only sent when `authMode == 0x04` — see `buildRequestTLV`.
    public var phoneModel: String
    public var encryptMethod: UInt8

    public init(authMode: UInt8, deviceUUID: [UInt8], phoneModel: String, encryptMethod: UInt8) {
        self.authMode = authMode
        self.deviceUUID = deviceUUID
        self.phoneModel = phoneModel
        self.encryptMethod = encryptMethod
    }

    public func buildRequestTLV() -> HuaweiTLV {
        let tlv = HuaweiTLV().put(0x01, authMode)
        // Upstream's own comment on this tag: "force to not reconnected
        // else 0x02" — reproduced as-is; its exact meaning to the
        // device firmware isn't independently confirmed.
        if authMode == 0x02 || authMode == 0x04 {
            tlv.put(0x02, UInt8(0x01))
        }
        tlv.put(0x05, deviceUUID)
        tlv.put(0x03, UInt8(0x01))
        tlv.put(0x04, UInt8(0x00))
        if authMode == 0x04 {
            tlv.put(0x06)
            tlv.put(0x07, phoneModel)
        }
        if encryptMethod == 1 {
            tlv.put(0x0d, UInt8(0x01))
        }
        return tlv
    }
}

/// Feeds `HuaweiAuthModeResolver.resolveHiChainVariant(authType:)` in
/// PairingSequence.swift. The `authType` value itself is computed here
/// from a small, slightly convoluted rule upstream (an XOR against a
/// `pw` flag derived from tag `0x01`) — reproduced exactly rather than
/// simplified, since `isHiChain3` downstream checks the *result* of
/// this XOR, not the raw tag bytes.
public struct SecurityNegotiationResponse: Equatable {
    public var authType: Int

    public init(tlv: HuaweiTLV) throws {
        var resolvedAuthType = -1
        var pw = -1
        if tlv.contains(0x01) {
            let b = try tlv.byte(0x01)
            if b == 0x01 { resolvedAuthType = 0x0186A0 }
            if b == 0x04 { pw = 4 }
        }
        if tlv.contains(0x02) {
            resolvedAuthType = Int(try tlv.byte(0x02))
            if pw != -1 {
                resolvedAuthType ^= pw
            }
        }
        if tlv.contains(0x7F) {
            resolvedAuthType = Int(try tlv.byte(0x7F))
        }
        authType = resolvedAuthType
    }
}

// MARK: - PinCode (service 0x01 / command 0x2C)

public struct PinCodeRequest: Equatable {
    public init() {}

    public func buildRequestTLV() -> HuaweiTLV {
        HuaweiTLV().put(0x01)
    }
}

/// Unlike every other `Response` type in this file, decoding this one
/// needs the shared crypto context: the PIN arrives AES-encrypted (tag
/// `0x01` ciphertext, tag `0x02` IV), keyed with this auth version's
/// digest secret (`HuaweiCrypto.decryptPinCode`, already ported in
/// Crypto.swift).
public struct PinCodeResponse: Equatable {
    public var pinCode: [UInt8]

    public init(tlv: HuaweiTLV, crypto: HuaweiCrypto, encryptMethod: UInt8) throws {
        let message = try tlv.bytes(0x01)
        let iv = try tlv.bytes(0x02)
        pinCode = try crypto.decryptPinCode(encryptMethod: encryptMethod, message: message, iv: iv)
    }
}

// MARK: - Auth (service 0x01 / command 0x13)

/// `challenge`/`nonce` are not arbitrary — `GetAuthRequest.java` builds
/// them as follows, already fully supported by `HuaweiCrypto` in
/// Crypto.swift:
///   - `clientNonce`: 16 random bytes.
///   - `doubleNonce`: `LinkParamsResponse.serverNonce` (16 bytes) ||
///     `clientNonce` (16 bytes) — the `nonce` parameter to
///     `HuaweiCrypto.digestChallenge(secretKey:nonce:)`.
///   - the digest `key` passed to `digestChallenge`: `nil` in Normal
///     mode; the PIN code (`PinCodeResponse.pinCode`) in HiChain-Lite
///     when `authVersion != 0x02`; the previously-stored secret key
///     when HiChain-Lite *and* `authVersion == 0x02`.
///   - `challenge` (this struct's field): the first 32 bytes of
///     `digestChallenge(secretKey: key, nonce: doubleNonce)`'s result.
///   - a `firstKey` (not part of this request, but derived alongside
///     it): the *next* 16 bytes of that same digest result (offset
///     32..<48) — stored for `BondRequest`'s `encryptionKey` in
///     HiChain-Lite mode, see the note there.
///   - `nonce` (this struct's field): a fresh 18-byte buffer, big-endian
///     `authVersion` (2 bytes) followed by `clientNonce` (16 bytes) —
///     not the same value as `doubleNonce` above, despite the similar
///     name.
public struct AuthRequest: Equatable {
    public var challenge: [UInt8]
    public var nonce: [UInt8]
    /// Only sent when `authMode == 0x02` (HiChain-Lite) — `nil` in
    /// every other mode, matching the upstream `if` guard.
    public var authAlgo: UInt8?

    public init(challenge: [UInt8], nonce: [UInt8], authAlgo: UInt8?) {
        self.challenge = challenge
        self.nonce = nonce
        self.authAlgo = authAlgo
    }

    public func buildRequestTLV() -> HuaweiTLV {
        let tlv = HuaweiTLV().put(0x01, challenge).put(0x02, nonce)
        if let authAlgo {
            tlv.put(0x03, authAlgo)
        }
        return tlv
    }
}

/// Verified, not just parsed: `GetAuthRequest.processResponse` compares
/// `challengeResponse` against its own `digestResponse(secretKey: key,
/// nonce: doubleNonce)` (same `key`/`doubleNonce` as `AuthRequest`
/// above, `HuaweiCrypto.digestResponse` already ported in Crypto.swift)
/// and aborts the connection on a mismatch. That comparison is a
/// caller's responsibility, not this struct's — it just carries the
/// bytes to compare.
public struct AuthResponse: Equatable {
    public var challengeResponse: [UInt8]

    public init(tlv: HuaweiTLV) throws {
        challengeResponse = try tlv.bytes(0x01)
    }
}

// MARK: - BondParams (service 0x01 / command 0x0F)

public struct BondParamsRequest: Equatable {
    public var clientSerial: [UInt8]
    public var mac: [UInt8]

    public init(clientSerial: [UInt8], mac: [UInt8]) {
        self.clientSerial = clientSerial
        self.mac = mac
    }

    public func buildRequestTLV() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01)
            .put(0x03, clientSerial)
            .put(0x04, UInt8(0x02))
            .put(0x05)
            .put(0x07, mac)
            .put(0x09)
    }
}

public struct BondParamsResponse: Equatable {
    public var status: UInt8
    public var encryptionCounter: UInt32

    public init(tlv: HuaweiTLV) throws {
        status = try tlv.byte(0x01)
        encryptionCounter = UInt32(bitPattern: try tlv.int32(0x09))
    }

    /// Upstream's `GetBondParamsRequest.processResponse` uses this
    /// response to decide whether to stop the bonding chain *before*
    /// `BondRequest` is ever sent: when `authMode != 0x02` (i.e.
    /// outside HiChain-Lite — the only other branch that reaches
    /// BondParams/Bond at all is Normal mode for BLE/AW devices) and
    /// `status == 1`, upstream calls `stopChain(this)` and `Bond` never
    /// goes out. `HuaweiPairingSequence.bondingSteps(...)` doesn't (and
    /// can't, being pure/response-independent) model this — it's a
    /// response-driven short-circuit, not a fixed step order — so a
    /// caller driving a real connection needs to check this after
    /// `BondParamsResponse` arrives and skip `BondRequest` accordingly.
    public func shouldSkipBond(authMode: UInt8) -> Bool {
        authMode != 0x02 && status == 1
    }
}

// MARK: - Bond (service 0x01 / command 0x0E)

/// The `key` field below is
/// `HuaweiCrypto.encryptBondingKey(encryptMethod:data:key:iv:)` (already
/// ported in Crypto.swift) applied to a plaintext `secretKey`, using as
/// the *encryption* key either `AuthRequest`'s `firstKey` (HiChain-Lite,
/// `authMode == 0x02`) or a fresh `HuaweiCrypto.createSecretKey(macAddress:)`
/// (every other branch that reaches `Bond` — Normal mode for BLE/AW
/// devices, since HiChain-full never sends `Bond` at all).
///
/// **Previously an open gap, now traced end to end** (both `iv` and the
/// plaintext `secretKey` upstream's `GetBondRequest.createRequest()`
/// reads from `paramsProvider`, confirmed from
/// `HuaweiPacket.ParamsProvider` and its callers — none of this is
/// assigned inside `GetBondRequest` itself, which only reads it):
///
/// - **`iv`** comes from `ParamsProvider.getIv()`, computed fresh on
///   every call rather than stored: when `deviceSupportType == 0x04` it's
///   a plain `HuaweiCrypto.generateNonce()` (16 fully random bytes, no
///   counter) — a selector this project hasn't ported yet, since nothing
///   here drives a live session to read `deviceSupportType` from.
///   Otherwise it's exactly `Crypto.swift`'s already-ported
///   `HuaweiCrypto.initializationVector(counter:)`: 12 fresh random bytes
///   followed by the big-endian low 32 bits of an incrementing counter.
///   That counter isn't arbitrary either — `GetBondParamsRequest`'s
///   response handler seeds it from the watch's own `BondParams` reply
///   (`encryptionCounter`, this file's TLV tag `0x09`, read a few lines
///   above), so a reconnecting session resumes the counter where the
///   watch last saw it rather than risking IV/counter reuse.
/// - **`secretKey`** has no single source — which one applies depends on
///   which auth path is live, each one sourced to a distinct call site:
///   on a device with no key saved yet, `HuaweiSupportProvider
///   .createSecretKey()` generates 16 random bytes and persists them
///   locally; `GetHiChainRequest`'s very first bind step keys off
///   `SHA-256(hex(pinCode))` instead; a HiChain-full bind's step 3
///   AES-GCM-decrypts an `authToken` and calls `setSecretKey` on it
///   ("Set secret key" in upstream's own log); and a successful bind's
///   closing step 4 derives a fresh long-term key via
///   `HKDF-SHA256(sessionKey, salt: randSelf‖randPeer,
///   info: "hichain_return_key", 32 bytes)`. None of this is state this
///   project has anywhere to put yet — it belongs to a future
///   pairing-session type, not to `Crypto.swift` (pure algorithms) or
///   this file (pure packet shapes).
///
/// One live-capture puzzle this sharpens rather than resolves: two
/// `P2P` (`0x34`/`0x01`) packets this project captured share the first
/// 8 bytes of their 16-byte IV and differ only in the last 8 (see
/// RESEARCH.md's P2P section) — the *reverse* of what
/// `initializationVector(counter:)` produces, where the first 12 bytes
/// are the fresh-random part and only the last 4 are counter-derived.
/// Left open rather than guessed at: whether `P2P` routes its IV through
/// a different mechanism entirely, or the hand-transcribed capture has
/// an error (this project has had transcription slips before).
public struct BondRequest: Equatable {
    public var clientSerial: [UInt8]
    /// Pre-encrypted — see the type-level doc comment for how upstream
    /// computes this; this struct only carries the already-encrypted
    /// bytes onto the wire, the same division of labor as `AuthRequest.challenge`.
    public var key: [UInt8]
    public var iv: [UInt8]

    public init(clientSerial: [UInt8], key: [UInt8], iv: [UInt8]) {
        self.clientSerial = clientSerial
        self.key = key
        self.iv = iv
    }

    public func buildRequestTLV() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01)
            .put(0x03, UInt8(0x00))
            .put(0x05, clientSerial)
            .put(0x06, key)
            .put(0x07, iv)
    }
}
