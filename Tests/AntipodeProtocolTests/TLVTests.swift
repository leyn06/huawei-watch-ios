import XCTest
@testable import AntipodeProtocol

final class TLVTests: XCTestCase {

    // VarInt encode/decode is validated against the original Java
    // algorithm's test vectors (see RESEARCH.md / commit history for
    // the Python cross-check used during porting).
    func testVarIntRoundTrip() throws {
        let values = [0, 1, 5, 127, 128, 129, 300, 16383, 16384, 2_097_151, 2_097_152, 123_456_789]
        for value in values {
            let encoded = VarInt.encode(value)
            let (decoded, size) = try VarInt.decode(encoded, offset: 0)
            XCTAssertEqual(decoded, value, "round-trip mismatch for \(value)")
            XCTAssertEqual(size, encoded.count)
            XCTAssertEqual(VarInt.size(of: value), encoded.count)
        }
    }

    func testVarIntKnownEncodings() {
        // Cross-checked against the Java implementation's output.
        XCTAssertEqual(VarInt.encode(0), [0x00])
        XCTAssertEqual(VarInt.encode(127), [0x7F])
        XCTAssertEqual(VarInt.encode(128), [0x81, 0x00])
        XCTAssertEqual(VarInt.encode(300), [0x82, 0x2C])
        XCTAssertEqual(VarInt.encode(16384), [0x81, 0x80, 0x00])
    }

    func testSimpleElementRoundTrip() throws {
        let tlv = HuaweiTLV()
        tlv.put(0x01, UInt8(0x2A))
        tlv.put(0x02, "hello")
        tlv.put(0x03, true)

        let serialized = tlv.serialize()
        let parsed = try HuaweiTLV().parse(serialized)

        XCTAssertEqual(try parsed.byte(0x01), 0x2A)
        XCTAssertEqual(try parsed.string(0x02), "hello")
        XCTAssertEqual(try parsed.bool(0x03), true)
    }

    func testNestedObjectRoundTrip() throws {
        let inner = HuaweiTLV()
        inner.put(0x10, Int32(42))

        let outer = HuaweiTLV()
        outer.put(0x01, object: inner)

        let serialized = outer.serialize()
        let parsed = try HuaweiTLV().parse(serialized)
        let nested = try parsed.object(0x01)

        XCTAssertEqual(try nested.int32(0x10), 42)
    }

    func testMissingTagThrows() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try tlv.bytes(0x99))
    }

    func testDefaultValueOnMissingTag() {
        let tlv = HuaweiTLV()
        XCTAssertEqual(tlv.bytes(0x99, default: [0xFF]), [0xFF])
    }

    func testRemoveReturnsLastMatchingElement() {
        let tlv = HuaweiTLV()
        tlv.put(0x01, UInt8(1))
        tlv.put(0x01, UInt8(2))
        let removed = tlv.remove(0x01)
        XCTAssertEqual(removed, [2])
        XCTAssertEqual(try? tlv.byte(0x01), 1)
    }

    // MARK: - put(_:Double)
    // Added alongside GpsAndTimePackets.swift (GpsDataSample is the
    // first thing in this project to write a floating-point TLV
    // field). Expected bytes cross-checked against Python's
    // `struct.pack("<d", ...)`, independent of this implementation —
    // see GpsAndTimePackets.swift's header comment for the confirmed
    // little-endian/big-endian asymmetry this uncovered.

    func testPutDoubleIsLittleEndian() throws {
        // struct.pack("<d", 1.5).hex() == "000000000000f83f"
        let tlv = HuaweiTLV().put(0x01, 1.5)
        XCTAssertEqual(try tlv.bytes(0x01), [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0xf8, 0x3f])
    }

    func testPutDoubleNegativeValue() throws {
        // struct.pack("<d", -2.25).hex() == "00000000000002c0"
        let tlv = HuaweiTLV().put(0x01, -2.25)
        XCTAssertEqual(try tlv.bytes(0x01), [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xc0])
    }

    func testPutDoubleZeroValue() throws {
        let tlv = HuaweiTLV().put(0x01, 0.0)
        XCTAssertEqual(try tlv.bytes(0x01), [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00])
    }

    // MARK: - asInteger
    // Mirrors upstream `HuaweiTLV.getAsInteger`: a 1-byte field reads
    // as an unsigned byte, a 2-byte field as an unsigned short, and
    // anything else as a plain 4-byte int. Already present in this
    // file before any port actually needed it; first exercised by
    // WatchfacePackets.swift's `width`/`height` fields, which upstream
    // reads this same way rather than with a fixed-width getter.

    func testAsIntegerOneByteIsUnsigned() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0xFF))
        XCTAssertEqual(try tlv.asInteger(0x01), 255)
    }

    func testAsIntegerTwoBytesIsUnsigned() throws {
        // 0xFFFF as a signed Int16 would be -1; asInteger must widen
        // it to 65535 instead, matching Java's `& 0xFFFF` masking.
        let tlv = HuaweiTLV().put(0x01, [0xFF, 0xFF])
        XCTAssertEqual(try tlv.asInteger(0x01), 65535)
    }

    func testAsIntegerFourBytesIsPlainInt32() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(466))
        XCTAssertEqual(try tlv.asInteger(0x01), 466)
    }

    func testAsIntegerThrowsOnMissingTag() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try tlv.asInteger(0x99))
    }

    // MARK: - byte(_:default:)
    // Added alongside FileUploadPackets.swift, which is the first port
    // to need it (`FileUploadDeviceResponse.Response`'s
    // `getByte(0x01, (byte) 0)`). Confirmed from source to be a plain
    // try/catch wrapper around the single-argument `getByte`, unlike
    // `asInteger(_:default:)` below.

    func testByteWithDefaultReturnsValueWhenPresent() {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x42))
        XCTAssertEqual(tlv.byte(0x01, default: 0), 0x42)
    }

    func testByteWithDefaultReturnsDefaultWhenMissing() {
        let tlv = HuaweiTLV()
        XCTAssertEqual(tlv.byte(0x99, default: 7), 7)
    }

    // MARK: - asInteger(_:default:)
    // Added alongside FileUploadPackets.swift
    // (`FileUploadDeviceResponse.Response`'s `getAsInteger(0x7f, 0)`).
    // A genuinely different algorithm from the single-argument
    // `asInteger(_:)` above, confirmed by reading both Java overloads
    // side by side -- not that method wrapped in a try/catch. The
    // tests below specifically exercise the cases where the two
    // diverge: a 3-byte or 0-byte value, which the single-argument
    // version (via this file's own `int32(_:)`) would crash on rather
    // than gracefully default.

    func testAsIntegerWithDefaultOneByte() {
        let tlv = HuaweiTLV().put(0x01, UInt8(0xFF))
        XCTAssertEqual(tlv.asInteger(0x01, default: -1), 255)
    }

    func testAsIntegerWithDefaultTwoBytes() {
        let tlv = HuaweiTLV().put(0x01, [0xFF, 0xFF])
        XCTAssertEqual(tlv.asInteger(0x01, default: -1), 65535)
    }

    func testAsIntegerWithDefaultThreeBytesFoldsWithoutCrashing() {
        // The single-argument asInteger(_:) would crash here (its
        // `default:` branch demands exactly 4 bytes) -- this overload
        // must not.
        let tlv = HuaweiTLV().put(0x01, [0x01, 0x02, 0x03])
        XCTAssertEqual(tlv.asInteger(0x01, default: -1), 0x010203)
    }

    func testAsIntegerWithDefaultFourBytesCanBeNegative() {
        // Top bit set on a full 4-byte fold -- matches Java's signed
        // `int` semantics, same as the single-argument asInteger(_:)
        // would produce for the same 4 bytes.
        let tlv = HuaweiTLV().put(0x01, [0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertEqual(tlv.asInteger(0x01, default: 0), -1)
    }

    func testAsIntegerWithDefaultZeroBytesReturnsDefault() {
        let tlv = HuaweiTLV().put(0x01, [UInt8]())
        XCTAssertEqual(tlv.asInteger(0x01, default: 99), 99)
    }

    func testAsIntegerWithDefaultMoreThanFourBytesReturnsDefault() {
        // Also where this overload diverges from upstream's own
        // single-argument getAsInteger, which would silently read
        // only the first 4 bytes instead of defaulting.
        let tlv = HuaweiTLV().put(0x01, [0x01, 0x02, 0x03, 0x04, 0x05])
        XCTAssertEqual(tlv.asInteger(0x01, default: 99), 99)
    }

    func testAsIntegerWithDefaultReturnsDefaultWhenMissing() {
        let tlv = HuaweiTLV()
        XCTAssertEqual(tlv.asInteger(0x99, default: 42), 42)
    }

    // MARK: - asLong(_:)
    // Added alongside OTAPackets.swift, the first port to need it
    // (several OTA.java fields read via `getAsLong`). Mirrors Java's
    // getAsLong: 1/2 bytes unsigned, 4 bytes a signed Int32 widened
    // (sign-extended) to Int64, else a plain 8-byte read.

    func testAsLongOneByteIsUnsigned() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0xFF))
        XCTAssertEqual(try tlv.asLong(0x01), 255)
    }

    func testAsLongTwoBytesIsUnsigned() throws {
        let tlv = HuaweiTLV().put(0x01, [0xFF, 0xFF])
        XCTAssertEqual(try tlv.asLong(0x01), 65535)
    }

    func testAsLongFourBytesIsSignExtended() throws {
        // A full 4-byte fold with the top bit set is negative, same as
        // int32(_:) would read it, then sign-extended (not
        // zero-extended) when widened to Int64 -- matching Java's
        // `(long) ByteBuffer.getInt()` cast.
        let tlv = HuaweiTLV().put(0x01, [0xFF, 0xFF, 0xFF, 0xFF])
        XCTAssertEqual(try tlv.asLong(0x01), -1)
    }

    func testAsLongEightBytesFallsThroughToInt64() throws {
        let tlv = HuaweiTLV().put(0x01, Int64(0x0102030405060708))
        XCTAssertEqual(try tlv.asLong(0x01), 0x0102030405060708)
    }

    func testAsLongThrowsOnMissingTag() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try tlv.asLong(0x99))
    }
}
