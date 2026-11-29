import XCTest
@testable import AntipodeProtocol

final class EncryptedEnvelopeTests: XCTestCase {

    // MARK: - isEnvelope (no CryptoKit/CommonCrypto dependency — runs everywhere)

    func testIsEnvelopeTrueWhenEncryptionFlagSet() {
        let tlv = HuaweiTLV()
            .put(HuaweiCryptoTags.encryption, true)
            .put(HuaweiCryptoTags.initVector, [UInt8](repeating: 0, count: 16))
            .put(HuaweiCryptoTags.cipherText, [0x01, 0x02])
        XCTAssertTrue(HuaweiEnvelope.isEnvelope(tlv))
    }

    func testIsEnvelopeFalseWhenFlagAbsent() {
        let tlv = HuaweiTLV().put(0x01, UInt8(42))
        XCTAssertFalse(HuaweiEnvelope.isEnvelope(tlv))
    }

    func testIsEnvelopeFalseWhenFlagExplicitlyFalse() {
        let tlv = HuaweiTLV().put(HuaweiCryptoTags.encryption, false)
        XCTAssertFalse(HuaweiEnvelope.isEnvelope(tlv))
    }

    func testCryptoTagValuesConfirmedFromHuaweiConstants() {
        // devices/huawei/HuaweiConstants.java, CryptoTags: 124/125/126.
        XCTAssertEqual(HuaweiCryptoTags.encryption, 0x7C)
        XCTAssertEqual(HuaweiCryptoTags.initVector, 0x7D)
        XCTAssertEqual(HuaweiCryptoTags.cipherText, 0x7E)
    }

#if canImport(CryptoKit) && canImport(CommonCrypto)
    // MARK: - wrap/unwrap round trips (need CryptoKit/CommonCrypto — macOS CI only)

    private let testKey: [UInt8] = Array(repeating: 0x42, count: 16)

    func testWrapUnwrapRoundTripCBC() throws {
        let plaintext = HuaweiTLV().put(0x01, UInt8(7)).put(0x02, "hello")
        let (iv, _) = HuaweiCrypto.initializationVector(counter: 0, randomPrefix: [UInt8](repeating: 0xAB, count: 12))

        let envelope = try HuaweiEnvelope.wrap(plaintext, useGCM: false, key: testKey, iv: iv)
        XCTAssertTrue(HuaweiEnvelope.isEnvelope(envelope))
        XCTAssertEqual(try envelope.bytes(HuaweiCryptoTags.initVector), iv)

        let recovered = try HuaweiEnvelope.unwrap(envelope, useGCM: false, key: testKey)
        XCTAssertEqual(try recovered.byte(0x01), 7)
        XCTAssertEqual(try recovered.string(0x02), "hello")
    }

    func testWrapUnwrapRoundTripGCM() throws {
        let plaintext = HuaweiTLV().put(0x03, Int32(123_456))
        let (iv, _) = HuaweiCrypto.initializationVector(counter: 0, randomPrefix: [UInt8](repeating: 0xCD, count: 12))

        let envelope = try HuaweiEnvelope.wrap(plaintext, useGCM: true, key: testKey, iv: iv)
        let recovered = try HuaweiEnvelope.unwrap(envelope, useGCM: true, key: testKey)
        XCTAssertEqual(try recovered.int32(0x03), 123_456)
    }

    func testUnwrapNonEnvelopeThrows() {
        let notAnEnvelope = HuaweiTLV().put(0x01, UInt8(1))
        XCTAssertThrowsError(try HuaweiEnvelope.unwrap(notAnEnvelope, useGCM: false, key: testKey)) { error in
            XCTAssertEqual(error as? HuaweiEnvelopeError, .notAnEnvelope)
        }
    }

    func testWrapUnwrapRoundTripNestedPayload() throws {
        // A step-history-shaped payload (nested object + bitmap bytes), to
        // confirm the envelope round-trips something structurally closer to
        // what real traffic looks like than a couple of flat scalar tags.
        let inner = HuaweiTLV().put(0x05, UInt8(0)).put(0x06, [UInt8]([0x02, 0x80, 0x04, 0xD2]))
        let plaintext = HuaweiTLV().put(0x02, Int16(1)).put(0x84, object: inner)
        let (iv, _) = HuaweiCrypto.initializationVector(counter: 41, randomPrefix: [UInt8](repeating: 0x11, count: 12))

        let envelope = try HuaweiEnvelope.wrap(plaintext, useGCM: false, key: testKey, iv: iv)
        let recovered = try HuaweiEnvelope.unwrap(envelope, useGCM: false, key: testKey)
        XCTAssertEqual(try recovered.int16(0x02), 1)
        XCTAssertEqual(try recovered.object(0x84).byte(0x05), 0)
        XCTAssertEqual(try recovered.object(0x84).bytes(0x06), [0x02, 0x80, 0x04, 0xD2])
    }
#endif
}
