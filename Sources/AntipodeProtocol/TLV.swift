// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift re-implementation of the Huawei Link Protocol's
// TLV (tag-length-value) packet encoding. The packet format and the
// VarInt length-encoding scheme below were originally reverse-engineered
// and documented by the Gadgetbridge project:
//
//     Gadgetbridge — HuaweiTLV.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM, Vitalii Tomin
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//     (TLV parsing/serialisation approach itself credited there to
//      https://github.com/yihleego/tlv)
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// NOTE: this file only covers the transport-agnostic packet format
// (tag/length/value framing). The encryption/handshake primitives
// (HuaweiCrypto.java upstream) live in Crypto.swift — see RESEARCH.md
// section 4.

import Foundation

/// Thrown when a requested tag isn't present in a parsed TLV structure.
public struct MissingTagError: Error {
    public let tag: UInt8
    public init(tag: UInt8) { self.tag = tag }
}

/// Thrown when a buffer is malformed (truncated, or an element size
/// larger than the remaining buffer).
public struct TLVParseError: Error {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// Big-endian, base-128 variable length integer encoding used for TLV
/// element lengths in the Huawei Link Protocol.
///
/// Unlike the more common protobuf-style LEB128 (little-endian, most
/// bytes carry the continuation bit), this format is:
///   - most-significant 7-bit chunk first,
///   - continuation bit (0x80) set on every byte *except the last*,
///   - the final byte (least-significant chunk) has no continuation bit.
enum VarInt {
    /// Number of bytes needed to encode `value`.
    static func size(of value: Int) -> Int {
        var v = UInt32(truncatingIfNeeded: value)
        var result = 0
        repeat {
            result += 1
            v >>= 7
        } while v != 0
        return result
    }

    /// Encode `value` as a VarInt byte sequence.
    static func encode(_ value: Int) -> [UInt8] {
        let count = size(of: value)
        var result = [UInt8](repeating: 0, count: count)
        var v = UInt32(truncatingIfNeeded: value)
        result[count - 1] = UInt8(v & 0x7F)
        var offset = count - 2
        while offset >= 0 {
            v >>= 7
            result[offset] = UInt8((v & 0x7F) | 0x80)
            offset -= 1
        }
        return result
    }

    /// Decode a VarInt starting at `offset` in `bytes`.
    /// Returns the decoded value and the number of bytes consumed.
    static func decode(_ bytes: [UInt8], offset: Int) throws -> (value: Int, size: Int) {
        var result: UInt32 = 0
        var i = offset
        while true {
            guard i < bytes.count else {
                throw TLVParseError("VarInt ran past end of buffer")
            }
            let b = bytes[i]
            result += UInt32(b & 0x7F)
            if (b & 0x80) == 0 { break }
            result <<= 7
            i += 1
        }
        return (Int(result), i - offset + 1)
    }
}

/// A single tag/length/value element.
public struct TLVElement: Equatable {
    public let tag: UInt8
    public let value: [UInt8]

    public init(tag: UInt8, value: [UInt8]) {
        self.tag = tag
        self.value = value
    }

    /// Encoded length: 1 (tag) + VarInt(length) + value bytes.
    public var length: Int {
        1 + VarInt.size(of: value.count) + value.count
    }

    public func serialize() -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(length)
        out.append(tag)
        out.append(contentsOf: VarInt.encode(value.count))
        out.append(contentsOf: value)
        return out
    }
}

/// An ordered collection of TLV elements, mirroring Gadgetbridge's
/// `HuaweiTLV` class. Tags are not required to be unique — `get*(tag:)`
/// returns the *first* match (matching the Java `getBytes` behaviour),
/// while `remove(tag:)` removes the *last* match (matching Java too).
public final class HuaweiTLV {
    private(set) var elements: [TLVElement] = []

    public init() {}

    public var length: Int {
        elements.reduce(0) { $0 + $1.length }
    }

    // MARK: - Parsing

    @discardableResult
    public func parse(_ buffer: [UInt8], offset: Int = 0, length: Int? = nil) throws -> HuaweiTLV {
        let total = length ?? (buffer.count - offset)
        var parsed = 0
        while parsed < total {
            let tag = buffer[offset + parsed]
            parsed += 1
            // A trailing null byte can appear after decryption padding; ignore it.
            if parsed == total && tag == 0 {
                break
            }
            let (size, varIntSize) = try VarInt.decode(buffer, offset: offset + parsed)
            parsed += varIntSize
            guard offset + parsed + size <= buffer.count else {
                throw TLVParseError("Element value overruns buffer (malformed TLV)")
            }
            let value = Array(buffer[(offset + parsed)..<(offset + parsed + size)])
            elements.append(TLVElement(tag: tag, value: value))
            parsed += size
        }
        return self
    }

    // MARK: - Serializing

    public func serialize() -> [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(length)
        for element in elements {
            out.append(contentsOf: element.serialize())
        }
        return out
    }

    // MARK: - Building (put)

    @discardableResult
    public func put(_ tag: UInt8) -> HuaweiTLV {
        elements.append(TLVElement(tag: tag, value: []))
        return self
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: [UInt8]) -> HuaweiTLV {
        elements.append(TLVElement(tag: tag, value: value))
        return self
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: UInt8) -> HuaweiTLV {
        put(tag, [value])
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: Bool) -> HuaweiTLV {
        put(tag, [value ? 1 : 0])
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: Int32) -> HuaweiTLV {
        var be = value.bigEndian
        return put(tag, withUnsafeBytes(of: &be) { Array($0) })
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: Int16) -> HuaweiTLV {
        var be = value.bigEndian
        return put(tag, withUnsafeBytes(of: &be) { Array($0) })
    }

    /// `HuaweiTLV.put(int, Double)` upstream — confirmed, via direct
    /// reading of the Java source, to be the *odd one out* among this
    /// class's own `put` overloads: it explicitly forces little-endian
    /// byte order (`ByteBuffer.allocate(8).order(ByteOrder
    /// .LITTLE_ENDIAN).putDouble(value)`), while every integer-typed
    /// `put` overload above relies on `ByteBuffer`'s big-endian default
    /// instead. `HuaweiTLV.java` has no corresponding `getDouble` at
    /// all, so this has no in-class counterpart to be consistent (or
    /// inconsistent) with — first used by `GpsAndTimeRequest.swift`'s
    /// `GpsDataSample` (lat/lon/bearing/accuracy).
    @discardableResult
    public func put(_ tag: UInt8, _ value: Double) -> HuaweiTLV {
        var le = value.bitPattern.littleEndian
        return put(tag, withUnsafeBytes(of: &le) { Array($0) })
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: Int64) -> HuaweiTLV {
        var be = value.bigEndian
        return put(tag, withUnsafeBytes(of: &be) { Array($0) })
    }

    @discardableResult
    public func put(_ tag: UInt8, _ value: String) -> HuaweiTLV {
        put(tag, Array(value.utf8))
    }

    @discardableResult
    public func put(_ tag: UInt8, object value: HuaweiTLV) -> HuaweiTLV {
        put(tag, value.serialize())
    }

    // MARK: - Reading (get)

    public func bytes(_ tag: UInt8) throws -> [UInt8] {
        guard let element = elements.first(where: { $0.tag == tag }) else {
            throw MissingTagError(tag: tag)
        }
        return element.value
    }

    public func bytes(_ tag: UInt8, default defaultValue: [UInt8]) -> [UInt8] {
        (try? bytes(tag)) ?? defaultValue
    }

    /// A value shorter than the type asked for throws rather than traps: these
    /// bytes come from the watch.
    private func bytes(_ tag: UInt8, atLeast count: Int) throws -> [UInt8] {
        let value = try bytes(tag)
        guard value.count >= count else {
            throw TLVParseError("tag \(tag) is \(value.count) bytes, need \(count)")
        }
        return value
    }

    public func byte(_ tag: UInt8) throws -> UInt8 {
        try bytes(tag, atLeast: 1)[0]
    }

    /// Mirrors Java's two-argument `getByte(tag, defaultValue)`: unlike
    /// `asInteger(_:default:)` below, this one really is just the
    /// single-argument `getByte` wrapped in a try/catch upstream too --
    /// confirmed by reading both overloads side by side, not assumed
    /// from the similar signature.
    public func byte(_ tag: UInt8, default defaultValue: UInt8) -> UInt8 {
        (try? byte(tag)) ?? defaultValue
    }

    public func bool(_ tag: UInt8) throws -> Bool {
        try byte(tag) == 1
    }

    public func int32(_ tag: UInt8) throws -> Int32 {
        let b = try bytes(tag, atLeast: 4)
        return b.withUnsafeBytes { $0.load(as: Int32.self) }.bigEndian
    }

    public func int16(_ tag: UInt8) throws -> Int16 {
        let b = try bytes(tag, atLeast: 2)
        return b.withUnsafeBytes { $0.load(as: Int16.self) }.bigEndian
    }

    public func int64(_ tag: UInt8) throws -> Int64 {
        let b = try bytes(tag, atLeast: 8)
        return b.withUnsafeBytes { $0.load(as: Int64.self) }.bigEndian
    }

    /// Mirrors Java's `getAsInteger`: interprets 1/2/4-byte fields as an
    /// unsigned value of the appropriate width, widened to Int.
    public func asInteger(_ tag: UInt8) throws -> Int {
        let b = try bytes(tag)
        switch b.count {
        case 1:
            return Int(b[0])
        case 2:
            return Int(try int16(tag)) & 0xFFFF
        default:
            return Int(try int32(tag))
        }
    }

    /// Mirrors Java's `getAsLong` (first needed by `OTAPackets.swift`):
    /// interprets 1/2-byte fields as unsigned, a 4-byte field as a
    /// signed `Int32` widened to `Int64` (matching upstream's own
    /// `(long) ByteBuffer.getInt()` cast, which sign-extends), and
    /// anything else -- in practice exactly 8 bytes -- falls through to
    /// a plain `int64(_:)` read, mirroring upstream's own
    /// `ByteBuffer.getLong()` fallback exactly (including the fact
    /// that, like `asInteger(_:)`'s own `default:` branch, a length
    /// that fits none of the named cases, such as 3 or 5 bytes, isn't
    /// specially guarded here either -- confirmed upstream doesn't
    /// guard it, so this doesn't either).
    public func asLong(_ tag: UInt8) throws -> Int64 {
        let b = try bytes(tag)
        switch b.count {
        case 1:
            return Int64(b[0])
        case 2:
            return Int64(try int16(tag)) & 0xFFFF
        case 4:
            return Int64(try int32(tag))
        default:
            return try int64(tag)
        }
    }

    /// Mirrors Java's two-argument `getAsInteger(tag, def)` --
    /// confirmed by reading `HuaweiTLV.java` directly to be a
    /// genuinely *different* implementation from the single-argument
    /// `asInteger(_:)` above, not that method wrapped in a try/catch.
    /// Upstream's two-arg overload manually folds 1-4 bytes into an
    /// unsigned-per-byte running total via a bit-shifting loop, and
    /// returns `defaultValue` outright for a 0-byte or >4-byte value --
    /// it does **not** fall through to a 4-byte `ByteBuffer.getInt()`
    /// read the way the single-argument overload's own `default:`
    /// branch does. That matters because the single-argument version
    /// would fail for a 3-byte or 0-byte value (an unchecked
    /// `BufferUnderflowException` in Java; a thrown `TLVParseError` in
    /// this port's `int32(_:)`), where this two-argument version instead
    /// returns a real 3-byte value or `defaultValue` respectively.
    /// `(try? asInteger(tag)) ?? defaultValue` would NOT reproduce this:
    /// it would default for the 3-byte value too.
    public func asInteger(_ tag: UInt8, default defaultValue: Int) -> Int {
        guard let b = try? bytes(tag), !b.isEmpty, b.count <= 4 else {
            return defaultValue
        }
        if b.count == 4 {
            // A full 4-byte fold can be negative, same as `int32(_:)`
            // -- matches Java's `int res` semantics exactly, since
            // OR-ing 4 unsigned bytes into a 32-bit accumulator is bit-
            // for-bit identical to a big-endian 4-byte signed read.
            // Computed directly from `b` (already in hand) rather than
            // re-fetching via `int32(tag)`.
            return Int(b.withUnsafeBytes { $0.load(as: Int32.self) }.bigEndian)
        }
        var result = 0
        for byte in b {
            result = (result << 8) | Int(byte)
        }
        return result
    }

    public func string(_ tag: UInt8) throws -> String {
        String(decoding: try bytes(tag), as: UTF8.self)
    }

    public func object(_ tag: UInt8) throws -> HuaweiTLV {
        try HuaweiTLV().parse(try bytes(tag))
    }

    public func objects(_ tag: UInt8) -> [HuaweiTLV] {
        elements
            .filter { $0.tag == tag }
            .compactMap { try? HuaweiTLV().parse($0.value) }
    }

    public func contains(_ tag: UInt8) -> Bool {
        elements.contains { $0.tag == tag }
    }

    /// Removes the *last* element with the given tag (matches Java
    /// behaviour) and returns its value, if any.
    @discardableResult
    public func remove(_ tag: UInt8) -> [UInt8]? {
        guard let index = elements.lastIndex(where: { $0.tag == tag }) else {
            return nil
        }
        return elements.remove(at: index).value
    }
}

extension HuaweiTLV: CustomStringConvertible {
    public var description: String {
        guard !elements.isEmpty else { return "Empty" }
        return elements
            .map { "{tag: \(String($0.tag, radix: 16)) - Value: \($0.value.map { String(format: "%02x", $0) }.joined())}" }
            .joined(separator: " - ")
    }
}
