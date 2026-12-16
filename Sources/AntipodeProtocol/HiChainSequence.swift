// Antipode — an independent iOS client for Huawei wearables
//
// The actual step-by-step math `GetHiChainRequest.java` performs
// around the wire shapes HiChainPackets.swift ports: pre-shared-key
// derivation, the mutual token challenge/verification in steps 1-2,
// the session-key derivation and AES-GCM challenge/result exchange in
// steps 3-4, and the long-term secret key each cycle hands off at the
// end (step 3's decrypted `authToken` for `.auth`, step 4's derived
// `finalKey` for `.bind`).
//
// Every function here is pure: given the bytes `GetHiChainRequest`'s
// own instance fields would hold at that point in its state machine,
// it returns the bytes the next step needs, and throws where upstream
// would abort the connection. What's deliberately NOT here: generating
// fresh randomness (`seed`/`randSelf` for step 1, the nonces for steps
// 3-4 — upstream's own `new Random().nextBytes(...)`, left to the
// caller, same as `AuthRequest`'s `challenge`/`nonce` in
// PairingPackets.swift already does) and actually running the 4-step
// exchange over a live connection — persisting `psk`/`sessionKey`/
// `randPeer`/etc. across round trips, retrying, timing out, chaining
// `.auth` into `.bind` on success. This project has no live-pairing
// orchestrator yet for any auth mode, HiChain included; that's
// `AntipodeBluetooth`'s job, not `AntipodeProtocol`'s, matching
// PairingSequence.swift's own stated scope.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/requests/GetHiChainRequest.java
//                    util/CryptoUtils.java (the HMAC-SHA256/SHA-256/
//                    HKDF-SHA256/AES-GCM calls GetHiChainRequest makes;
//                    the primitives themselves are ported in
//                    Crypto.swift, not duplicated here)
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Errors the functions below throw. These correspond to the caller
/// inputs upstream assumes are always present by this point (a
/// confirmed PIN code, a stored secret key) and to the two explicit
/// verification failures `GetHiChainRequest.processResponse` throws
/// `RequestCreationException` on (`tokenCheck`/`returnCodeMacCheck`
/// mismatches) — modeled as typed errors rather than a generic
/// exception, same spirit as `HuaweiCryptoError`.
public enum HiChainSequenceError: Error, Equatable {
    /// `operation == .auth` but no PIN code was supplied. Upstream reads
    /// `paramsProvider.getPinCode()` unconditionally here and would hit
    /// a `NullPointerException` turning a missing PIN into a hex string
    /// if this is reached without one ever having been confirmed.
    case missingPinCode
    /// `operation == .bind` but no previously-stored secret key was
    /// supplied. Upstream reads `supportProvider.getSecretKey()`
    /// unconditionally; the same "should never happen, but no Java null
    /// check guards it" situation as above.
    case missingStoredSecretKey
    /// Step 1's response `token` didn't match the locally-recomputed
    /// `tokenCheck`. Upstream: throws `RequestCreationException`,
    /// aborting the exchange.
    case tokenMismatch
    /// Step 2's response `returnCodeMac` didn't match the
    /// locally-recomputed `returnCodeMacCheck`. Same upstream handling
    /// as `tokenMismatch`.
    case returnCodeMacMismatch
}

// MARK: - Step 1: PSK derivation

/// Upstream, inside `processResponse`'s `step == 1` branch: `key =
/// SHA-256(UTF8(hex(pinCode)))` when `operation == .auth` (the
/// user-confirmed PIN gates a genuinely first-ever pairing), or the
/// previously-stored secret key when `operation == .bind`; either way,
/// `psk = HMAC-SHA256(key: key, message: seed)`, where `seed` is this
/// side's own step-1 random value (not the response's).
public func hiChainDerivePSK(
    operation: HuaweiHiChainOperation,
    pinCode: [UInt8]?,
    storedSecretKey: [UInt8]?,
    seed: [UInt8]
) throws -> [UInt8] {
    let key: [UInt8]
    switch operation {
    case .auth:
        guard let pinCode else {
            throw HiChainSequenceError.missingPinCode
        }
        let pinCodeHex = HuaweiCrypto.hexdump(pinCode)
        key = HuaweiCrypto.sha256(Array(pinCodeHex.utf8))
    case .bind:
        guard let storedSecretKey else {
            throw HiChainSequenceError.missingStoredSecretKey
        }
        key = storedSecretKey
    }
    return HuaweiCrypto.hmacSHA256(key: key, message: seed)
}

// MARK: - Step 1 / Step 2: mutual token challenge

/// Upstream, inside `createRequest`'s `step == 2` branch: this side's
/// own token, sent in the step-2 request for the peer to verify.
/// `HMAC-SHA256(key: psk, message: randSelf‖randPeer‖authIdPeer‖
/// authIdSelf)` — note the order (self first, then the two auth ids
/// peer-then-self) differs from `hiChainVerifyPeerToken`'s below.
public func hiChainSelfToken(
    psk: [UInt8], randSelf: [UInt8], randPeer: [UInt8],
    authIdSelf: [UInt8], authIdPeer: [UInt8]
) throws -> [UInt8] {
    let message = try HuaweiCrypto.fixedBuffer(
        capacity: randSelf.count + randPeer.count + authIdPeer.count + authIdSelf.count,
        randSelf, randPeer, authIdPeer, authIdSelf)
    return HuaweiCrypto.hmacSHA256(key: psk, message: message)
}

/// Upstream, inside `processResponse`'s `step == 1` branch: verifies
/// the peer's `token` (from the step-1 response) against a locally
/// recomputed `tokenCheck = HMAC-SHA256(key: psk, message: randPeer‖
/// randSelf‖authIdSelf‖authIdPeer)` — peer-first here, the mirror image
/// of `hiChainSelfToken`'s own field order. Throws `tokenMismatch`
/// where upstream throws `RequestCreationException`.
public func hiChainVerifyPeerToken(
    psk: [UInt8], randSelf: [UInt8], randPeer: [UInt8],
    authIdSelf: [UInt8], authIdPeer: [UInt8], peerToken: [UInt8]
) throws {
    let message = try HuaweiCrypto.fixedBuffer(
        capacity: randPeer.count + randSelf.count + authIdSelf.count + authIdPeer.count,
        randPeer, randSelf, authIdSelf, authIdPeer)
    let tokenCheck = HuaweiCrypto.hmacSHA256(key: psk, message: message)
    guard tokenCheck == peerToken else {
        throw HiChainSequenceError.tokenMismatch
    }
}

// MARK: - Step 2 response: returnCodeMac verification

/// Upstream, inside `processResponse`'s `step == 2` branch:
/// `returnCodeMacCheck = HMAC-SHA256(key: psk, message: [0,0,0,0])`,
/// compared against the step-2 response's `returnCodeMac`. Throws
/// `returnCodeMacMismatch` where upstream throws
/// `RequestCreationException`.
public func hiChainVerifyReturnCodeMac(psk: [UInt8], returnCodeMac: [UInt8]) throws {
    let check = HuaweiCrypto.hmacSHA256(key: psk, message: [0x00, 0x00, 0x00, 0x00])
    guard check == returnCodeMac else {
        throw HiChainSequenceError.returnCodeMacMismatch
    }
}

// MARK: - Step 3: session key derivation

/// Upstream, inside `createRequest`'s `step == 3` branch, computed
/// unconditionally for *both* cycles (`.bind` needs it too, even though
/// it skips step 3's wire message — see `hiChainMessageId` in
/// HiChainPackets.swift): `sessionKey = HKDF-SHA256(secret: psk, salt:
/// randSelf‖randPeer, info: "hichain_iso_session_key", outputByteCount:
/// 32)`.
public func hiChainDeriveSessionKey(psk: [UInt8], randSelf: [UInt8], randPeer: [UInt8]) throws -> [UInt8] {
    let salt = try HuaweiCrypto.fixedBuffer(capacity: randSelf.count + randPeer.count, randSelf, randPeer)
    return HuaweiCrypto.hkdfSHA256(
        secret: psk, salt: salt, info: Array("hichain_iso_session_key".utf8), outputByteCount: 32)
}

// MARK: - Step 3 (operation == .auth only): challenge exchange

/// Upstream, inside `createRequest`'s `step == 3` branch,
/// `operationCode == 0x01` only: `encData = AES-256-GCM-encrypt(
/// challenge, key: sessionKey, iv: nonce, aad: "hichain_iso_exchange")`.
/// `challenge` is this side's own fresh random 16 bytes; `nonce` is a
/// fresh random 12 bytes (both generated by the caller, not here — see
/// this file's header).
public func hiChainEncryptChallenge(sessionKey: [UInt8], nonce: [UInt8], challenge: [UInt8]) throws -> [UInt8] {
    try HuaweiCrypto.encryptGCM(challenge, key: sessionKey, iv: nonce, aad: Array("hichain_iso_exchange".utf8))
}

/// Upstream, inside `processResponse`'s `step == 3` branch,
/// `operationCode == 0x01` only: `authToken = AES-256-GCM-decrypt(
/// encAuthToken, key: sessionKey, iv: nonce, aad: challenge)` — the
/// decrypt's AAD is `challenge` itself (the raw bytes this side
/// generated for `hiChainEncryptChallenge` above), *not* the
/// `"hichain_iso_exchange"` string the encrypt step used. This is
/// upstream's own asymmetry (`CryptoUtils.decryptAES_GCM_NoPad(
/// encAuthToken, sessionKey, nonce, challenge)`), not a transcription
/// slip, and it's reproduced exactly. The returned bytes become the new
/// long-term secret key (upstream: `supportProvider.setSecretKey(
/// authToken)`) — persisting it is the caller's job.
public func hiChainDecryptAuthToken(
    sessionKey: [UInt8], nonce: [UInt8], encAuthToken: [UInt8], challenge: [UInt8]
) throws -> [UInt8] {
    try HuaweiCrypto.decryptGCM(encAuthToken, key: sessionKey, iv: nonce, aad: challenge)
}

// MARK: - Step 4: result exchange

/// Upstream, inside `createRequest`'s `if (step == 4)` block, reached
/// by both cycles: `encResult = AES-256-GCM-encrypt([0,0,0,0], key:
/// sessionKey, iv: nonce, aad: "hichain_iso_result")`. `nonce` is a
/// fresh random 12 bytes, generated by the caller.
public func hiChainEncryptResult(sessionKey: [UInt8], nonce: [UInt8]) throws -> [UInt8] {
    try HuaweiCrypto.encryptGCM(
        [0x00, 0x00, 0x00, 0x00], key: sessionKey, iv: nonce, aad: Array("hichain_iso_result".utf8))
}

// MARK: - Step 4 response (operation == .bind only): final key

/// Upstream, inside `processResponse`'s `step == 4` branch,
/// `operationCode == 0x02` only (the `.auth` cycle's own step-4 response
/// instead chains straight into a fresh `.bind` cycle — see this file's
/// header): `finalKey = HKDF-SHA256(secret: sessionKey, salt: randSelf‖
/// randPeer, info: "hichain_return_key", outputByteCount: 32)`. This is
/// the key upstream persists for every future reconnect (`paramsProvider
/// .setSecretKey(key)`) — persisting it is the caller's job.
public func hiChainDeriveFinalKey(sessionKey: [UInt8], randSelf: [UInt8], randPeer: [UInt8]) throws -> [UInt8] {
    let salt = try HuaweiCrypto.fixedBuffer(capacity: randSelf.count + randPeer.count, randSelf, randPeer)
    return HuaweiCrypto.hkdfSHA256(
        secret: sessionKey, salt: salt, info: Array("hichain_return_key".utf8), outputByteCount: 32)
}
