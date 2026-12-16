import XCTest
@testable import AntipodeProtocol

// CryptoKit and CommonCrypto only exist on Apple platforms; see Crypto.swift.
// HiChainSequence.swift's functions all route through HuaweiCrypto, so they
// share that same platform restriction.
#if canImport(CryptoKit) && canImport(CommonCrypto)

/// Test vectors: there is no upstream Java test suite for `GetHiChainRequest`
/// to reuse (Gadgetbridge has none). Every "known answer" below was instead
/// produced by an independent Python transcription of the exact algorithm
/// read from `GetHiChainRequest.java` / `util/CryptoUtils.java` (`hmac` /
/// `hashlib` for HMAC-SHA256/SHA-256/HKDF-SHA256, `cryptography`'s `AESGCM`
/// for the AES-256-GCM steps). They pin this port's byte-for-byte behaviour
/// to the Java algorithm; they are NOT captured from a real device.
final class HiChainSequenceTests: XCTestCase {

    private func hex(_ string: String) -> [UInt8] {
        var bytes = [UInt8]()
        var index = string.startIndex
        while index < string.endIndex {
            let next = string.index(index, offsetBy: 2)
            bytes.append(UInt8(string[index..<next], radix: 16)!)
            index = next
        }
        return bytes
    }

    // Fixtures, all independent of any real device/pairing session.
    private let randSelf: [UInt8] = (0x50...0x5F).map { UInt8($0) }
    private let randPeer: [UInt8] = (0x60...0x6F).map { UInt8($0) }
    private let authIdSelf: [UInt8] = (0x70...0x77).map { UInt8($0) }
    private let authIdPeer: [UInt8] = (0x78...0x7F).map { UInt8($0) }
    private let seed: [UInt8] = (0x00...0x1F).map { UInt8($0) }
    private let pinCode: [UInt8] = Array("123456".utf8)
    private let storedSecretKey: [UInt8] = (0x90...0xAF).map { UInt8($0) }
    private let challenge: [UInt8] = (0x20...0x2F).map { UInt8($0) }
    private let nonce3: [UInt8] = (0x30...0x3B).map { UInt8($0) }
    private let nonce3resp: [UInt8] = (0x3C...0x47).map { UInt8($0) }
    private let authTokenPlain: [UInt8] = (0x80...0x9F).map { UInt8($0) }
    private let nonce4: [UInt8] = (0x48...0x53).map { UInt8($0) }

    private var pskAuth: [UInt8] {
        hex("31c68cdcbc4565dd9b7508c770e154127f506d7b4b11f5b05cf4fedc7671cc82")
    }
    private var sessionKey: [UInt8] {
        hex("f0e5a60de96c3148f73337ca6fa9973c1091ddbfa8d2bd612ceada561e72ae34")
    }

    // MARK: - Step 1: PSK derivation

    func testDerivePSKAuthUsesSHA256OfHexPinCode() throws {
        // Python: key = sha256(hex(pinCode).upper().encode()); psk = hmac(key, seed, sha256)
        let psk = try hiChainDerivePSK(operation: .auth, pinCode: pinCode, storedSecretKey: nil, seed: seed)
        XCTAssertEqual(psk, pskAuth)
    }

    func testDerivePSKAuthThrowsWithoutPinCode() {
        XCTAssertThrowsError(try hiChainDerivePSK(operation: .auth, pinCode: nil, storedSecretKey: storedSecretKey, seed: seed)) { error in
            XCTAssertEqual(error as? HiChainSequenceError, .missingPinCode)
        }
    }

    func testDerivePSKBindUsesStoredSecretKey() throws {
        // Python: psk = hmac(storedSecretKey, seed, sha256)
        let psk = try hiChainDerivePSK(operation: .bind, pinCode: nil, storedSecretKey: storedSecretKey, seed: seed)
        XCTAssertEqual(psk, hex("2826650897c994e525a91753584dda9f04c05d0e078dfd9a232dfe6f3e4e2849"))
    }

    func testDerivePSKBindThrowsWithoutStoredSecretKey() {
        XCTAssertThrowsError(try hiChainDerivePSK(operation: .bind, pinCode: pinCode, storedSecretKey: nil, seed: seed)) { error in
            XCTAssertEqual(error as? HiChainSequenceError, .missingStoredSecretKey)
        }
    }

    // MARK: - Step 1 / Step 2: mutual token challenge

    func testSelfTokenKnownAnswer() throws {
        // Python: hmac(psk, randSelf+randPeer+authIdPeer+authIdSelf, sha256)
        let token = try hiChainSelfToken(psk: pskAuth, randSelf: randSelf, randPeer: randPeer, authIdSelf: authIdSelf, authIdPeer: authIdPeer)
        XCTAssertEqual(token, hex("d99bf38529c00035f4cc88e55e5dd4e05001c303b2a851b3408825613b4a2426"))
    }

    func testVerifyPeerTokenAcceptsMatchingTokenCheck() throws {
        // Python: hmac(psk, randPeer+randSelf+authIdSelf+authIdPeer, sha256) — note the
        // different field order from testSelfTokenKnownAnswer above.
        let tokenCheck = hex("d0c4e5d032f0ca5c913208b1d0c4e5acf9986a6210a56d3d6b6f47bd9387e2b0")
        XCTAssertNoThrow(try hiChainVerifyPeerToken(
            psk: pskAuth, randSelf: randSelf, randPeer: randPeer,
            authIdSelf: authIdSelf, authIdPeer: authIdPeer, peerToken: tokenCheck))
    }

    func testVerifyPeerTokenRejectsMismatch() {
        XCTAssertThrowsError(try hiChainVerifyPeerToken(
            psk: pskAuth, randSelf: randSelf, randPeer: randPeer,
            authIdSelf: authIdSelf, authIdPeer: authIdPeer, peerToken: [0x00, 0x01])) { error in
            XCTAssertEqual(error as? HiChainSequenceError, .tokenMismatch)
        }
    }

    // MARK: - Step 2 response: returnCodeMac verification

    func testVerifyReturnCodeMacAcceptsMatchingMac() throws {
        // Python: hmac(psk, bytes([0,0,0,0]), sha256)
        let mac = hex("5539be8b6bac12b8b54df2cd12e8a23a39f2c80842c70196a0f9e186e9339586")
        XCTAssertNoThrow(try hiChainVerifyReturnCodeMac(psk: pskAuth, returnCodeMac: mac))
    }

    func testVerifyReturnCodeMacRejectsMismatch() {
        XCTAssertThrowsError(try hiChainVerifyReturnCodeMac(psk: pskAuth, returnCodeMac: [0xFF])) { error in
            XCTAssertEqual(error as? HiChainSequenceError, .returnCodeMacMismatch)
        }
    }

    // MARK: - Step 3: session key derivation

    func testDeriveSessionKeyKnownAnswer() throws {
        // Python: HKDF-SHA256(secret: psk, salt: randSelf+randPeer, info: b"hichain_iso_session_key", 32)
        let key = try hiChainDeriveSessionKey(psk: pskAuth, randSelf: randSelf, randPeer: randPeer)
        XCTAssertEqual(key, sessionKey)
    }

    // MARK: - Step 3 (operation == .auth only): challenge exchange

    func testEncryptChallengeKnownAnswer() throws {
        // Python: AESGCM(sessionKey).encrypt(nonce3, challenge, b"hichain_iso_exchange")
        let encData = try hiChainEncryptChallenge(sessionKey: sessionKey, nonce: nonce3, challenge: challenge)
        XCTAssertEqual(encData, hex("eb65a1efac8561bf23ef0279a5f80749c3f592dd4236468d3e6ac725ba0af2e4"))
    }

    func testDecryptAuthTokenKnownAnswer() throws {
        // Python: AESGCM(sessionKey).encrypt(nonce3resp, authTokenPlain, aad=challenge)
        let encAuthToken = hex("8a7e6524a7041aaea5e1001634d572ea25357eaf57835fe129112d514389a493be2f3500c62eb25d23cbf217520d14aa")
        let authToken = try hiChainDecryptAuthToken(sessionKey: sessionKey, nonce: nonce3resp, encAuthToken: encAuthToken, challenge: challenge)
        XCTAssertEqual(authToken, authTokenPlain)
    }

    func testDecryptAuthTokenFailsWithWrongChallengeAAD() {
        // Confirms the AAD really is `challenge` (not a fixed string) — using
        // any other bytes as the AAD must fail to authenticate, per
        // GetHiChainRequest.java's own `decryptAES_GCM_NoPad(..., challenge)`.
        let encAuthToken = hex("8a7e6524a7041aaea5e1001634d572ea25357eaf57835fe129112d514389a493be2f3500c62eb25d23cbf217520d14aa")
        XCTAssertThrowsError(try hiChainDecryptAuthToken(sessionKey: sessionKey, nonce: nonce3resp, encAuthToken: encAuthToken, challenge: randSelf)) { error in
            XCTAssertEqual(error as? HuaweiCryptoError, .decryptionFailed)
        }
    }

    // MARK: - Step 4: result exchange

    func testEncryptResultKnownAnswer() throws {
        // Python: AESGCM(sessionKey).encrypt(nonce4, bytes([0,0,0,0]), b"hichain_iso_result")
        let encResult = try hiChainEncryptResult(sessionKey: sessionKey, nonce: nonce4)
        XCTAssertEqual(encResult, hex("8c5568304e7da3424612abc614f4d905a6c825a9"))
    }

    // MARK: - Step 4 response (operation == .bind only): final key

    func testDeriveFinalKeyKnownAnswer() throws {
        // Python: HKDF-SHA256(secret: sessionKey, salt: randSelf+randPeer, info: b"hichain_return_key", 32)
        let finalKey = try hiChainDeriveFinalKey(sessionKey: sessionKey, randSelf: randSelf, randPeer: randPeer)
        XCTAssertEqual(finalKey, hex("dc8da718c72a3bc82b75e0ddb3438415dc458fc0ea7ca31d9415bb9c6b73a675"))
    }
}

#endif
