// Antipode — an independent iOS client for Huawei wearables
//
// Ports `FileDownloadService2C` (service `0x2C`) itself — the actual
// request/response shapes for each of the seven commands already
// catalogued as `FileDownload2CCommand` in Commands.swift. File
// downloads: sleep state, sleep data, RRI, GPS, PDR, sequence data, and
// ECG analysis data. Chosen over the older `FileDownloadService0A`
// (see FileDownload0APackets.swift) per-data-type via
// `SettingRelatedResponse` (see DeviceCapabilityPackets.swift and
// RESEARCH.md's "resolving the 0x01/0x31 capability-query lead" note).
//
// `BlockResponse` (command `0x05`) is the one command this project's
// own `RESEARCH.md` already flagged as NOT a plain TLV payload (it's in
// the small list of service/command pairs with a `// TODO: this
// doesn't seem to be TLV` note upstream — see `Framing.swift`'s
// `ReassembledHuaweiPacket` doc comment) — its real upstream parser
// reads the *encrypted envelope* (`0x7C`/`0x7D`/`0x7E`) when present
// and falls back to raw bytes otherwise, then reads a fixed binary
// layout (fileId byte, 4-byte offset, one unknown byte, then the rest
// is file data) rather than TLV tags. Ported as closely as this
// project's own `EncryptedEnvelope.swift` allows: this type takes
// already-decrypted bytes (or the original plaintext payload, when
// unencrypted) rather than re-implementing upstream's raw envelope
// sniffing/decryption inline, since that's already a separate,
// already-ported concern elsewhere in this project.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/FileDownloadService2C.java
//     Copyright (C) 2024 Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// The seven known file types `FileDownloadService2C` transfers.
/// Upstream's own enum has an eighth case, `UNKNOWN`, with a comment
/// "Never use this as input" — modeled here as `nil` from
/// `init(rawValue:)` rather than a case of its own, so this type can't
/// be constructed with it as an input by accident (matching upstream's
/// intent) while still round-tripping an unrecognized response byte
/// without throwing.
public enum FileDownload2CFileType: UInt8, Equatable {
    case sleepState = 0x0E
    case sleepData = 0x0F
    case rri = 0x10
    case gps = 0x11
    case pdr = 0x12
    case sequenceData = 0x16
    case ecgAnalysisData = 0x18
}

// MARK: - FileDownloadInit (command 0x01)

public struct FileDownload2CInitRequest: Equatable {
    public var filename: String
    public var fileType: FileDownload2CFileType
    public var startTime: Int32
    public var endTime: Int32
    /// Only sent when `fileType == .sequenceData` and `dictId > 0` —
    /// matching upstream's `dictId > 0 && fileId == 0x16` guard exactly.
    public var dictId: Int32?

    public init(filename: String, fileType: FileDownload2CFileType, startTime: Int32, endTime: Int32, dictId: Int32? = nil) {
        self.filename = filename
        self.fileType = fileType
        self.startTime = startTime
        self.endTime = endTime
        self.dictId = dictId
    }

    public func serialize() -> HuaweiTLV {
        let tlv = HuaweiTLV()
            .put(0x01, filename)
            .put(0x02, fileType.rawValue)
            .put(0x05, startTime)
            .put(0x06, endTime)
        if fileType == .sequenceData, let dictId, dictId > 0 {
            tlv.put(0x0C, dictId)
        }
        return tlv
    }
}

public struct FileDownload2CInitResponse: Equatable {
    public var fileName: String
    /// `nil` when tag `0x02`'s byte doesn't match any known
    /// `FileDownload2CFileType` — matching upstream's `UNKNOWN` case,
    /// see that type's doc comment.
    public var fileType: FileDownload2CFileType?
    public var fileId: UInt8
    public var fileSize: Int32

    public init(tlv: HuaweiTLV) throws {
        fileName = try tlv.string(0x01)
        fileType = FileDownload2CFileType(rawValue: try tlv.byte(0x02))
        fileId = try tlv.byte(0x03)
        fileSize = try tlv.int32(0x04)
    }
}

// MARK: - FileRequestHash (command 0x02)

public struct FileDownload2CRequestHashRequest: Equatable {
    public var fileId: UInt8

    public init(fileId: UInt8) {
        self.fileId = fileId
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01, fileId)
            .put(0x02, UInt8(0x01))
    }
}

public struct FileDownload2CRequestHashResponse: Equatable {
    public var fileId: UInt8
    public var fileHash: [UInt8]

    public init(tlv: HuaweiTLV) throws {
        fileId = try tlv.byte(0x01)
        fileHash = try tlv.bytes(0x03)
    }
}

// MARK: - FileInfo (command 0x03)

public struct FileDownload2CFileInfoRequest: Equatable {
    public var fileId: UInt8

    public init(fileId: UInt8) {
        self.fileId = fileId
    }

    /// Tags `0x02`..`0x05` are sent bare (no value) — matching
    /// upstream's `.put(0x02).put(0x03).put(0x04).put(0x05)` exactly;
    /// nothing upstream explains what, if anything, the watch expects
    /// in them.
    public func serialize() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01, fileId)
            .put(0x02)
            .put(0x03)
            .put(0x04)
            .put(0x05)
    }
}

public struct FileDownload2CFileInfoResponse: Equatable {
    public var fileId: UInt8
    /// Unit not confirmed upstream (`// TODO: not sure about unit here
    /// - maybe seconds?`).
    public var timeout: UInt8
    /// How large each `blockResponse` (command `0x05`) will be.
    public var burstSize: Int16
    /// How much can be requested before needing another `requestBlock`
    /// (command `0x04`).
    public var maxBlockSize: Int32
    /// `true` if command `0x04` (`requestBlock`) cannot be encrypted
    /// for this file — upstream's own comment on this field.
    public var noEncrypt: Bool

    public init(tlv: HuaweiTLV) throws {
        fileId = try tlv.byte(0x01)
        timeout = try tlv.byte(0x02)
        burstSize = try tlv.int16(0x03)
        maxBlockSize = try tlv.int32(0x04)
        noEncrypt = try tlv.bool(0x05)
    }
}

// MARK: - RequestBlock (command 0x04)

/// Phone -> watch. Upstream sends this request encrypted unless the
/// file's own `FileInfo.Response.noEncrypt` said otherwise — modeled
/// here as `isEncrypted`, for a caller to act on, rather than this
/// project re-deciding encryption inline (that's `EncryptedEnvelope.swift`'s
/// job, same division of responsibility as `BlockResponse` above).
public struct FileDownload2CRequestBlockRequest: Equatable {
    public var fileId: UInt8
    public var offset: Int32
    public var size: Int32
    /// Only sent when `fileId` is `.sequenceData`'s raw value (`0x16`)
    /// and `dictId > 0` — matching upstream's guard exactly.
    public var dictId: Int32?
    public var isEncrypted: Bool

    public init(fileId: UInt8, offset: Int32, size: Int32, dictId: Int32? = nil, noEncrypt: Bool) {
        self.fileId = fileId
        self.offset = offset
        self.size = size
        self.dictId = dictId
        self.isEncrypted = !noEncrypt
    }

    public func serialize() -> HuaweiTLV {
        let tlv = HuaweiTLV()
            .put(0x01, fileId)
            .put(0x02, offset)
            .put(0x03, size)
        if fileId == FileDownload2CFileType.sequenceData.rawValue, let dictId, dictId > 0 {
            tlv.put(0x04, dictId)
        }
        return tlv
    }
}

// MARK: - BlockResponse (command 0x05)

/// Watch -> phone. **Not a TLV payload** — see this file's header.
/// `init(decryptedPayload:)` takes the bytes already past the
/// encrypted-envelope layer (identical to the plaintext bytes when the
/// block wasn't encrypted at all): a fixed binary layout, not tags.
public struct FileDownload2CBlockResponse: Equatable {
    public var fileId: UInt8
    public var offset: Int32
    /// Present on the wire (one byte, right after `offset`) but
    /// upstream's own field name for it is literally `unknown` — never
    /// read anywhere else in Gadgetbridge, so this project doesn't
    /// guess at its meaning either.
    public var unknown: UInt8
    public var data: [UInt8]

    public init(decryptedPayload: [UInt8]) throws {
        guard decryptedPayload.count >= 6 else {
            throw TLVParseError("FileDownload2C BlockResponse payload is \(decryptedPayload.count) bytes, need at least 6 (1 fileId + 4 offset + 1 unknown)")
        }
        fileId = decryptedPayload[0]
        // Same big-endian decode technique as TLV.swift's int32(_:) --
        // this field isn't a TLV tag, so it can't reuse that method
        // directly, but it must use the identical byte order.
        offset = Array(decryptedPayload[1...4]).withUnsafeBytes { $0.load(as: Int32.self) }.bigEndian
        unknown = decryptedPayload[5]
        data = Array(decryptedPayload[6...])
    }
}

// MARK: - FileDownloadCompleteRequest (command 0x06)

public struct FileDownload2CCompleteRequest: Equatable {
    public var fileId: UInt8
    public var status: UInt8

    public init(fileId: UInt8, status: UInt8) {
        self.fileId = fileId
        self.status = status
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01, fileId)
            .put(0x02, status)
    }
}

// MARK: - IncomingInitRequest (command 0x07)

/// Phone -> watch (despite the name — upstream's own `Request`/
/// `Response` naming is kept as-is for consistency with every other
/// command in this file, even though "incoming" here describes the
/// *file transfer* direction, not which side sends this particular
/// packet).
public struct FileDownload2CIncomingInitRequest: Equatable {
    public var filename: String
    public var fileType: UInt8
    public var fileId: UInt8
    public var fileSize: Int32
    /// `srcPackage`/`dstPackage`/`srcFingerprint`/`dstFingerprint` are
    /// only sent as a group, matching upstream's `if (srcPackage !=
    /// null && dstPackage != null)` guard — `nil` here omits all four,
    /// not just the two actually checked.
    public var routing: (srcPackage: String, dstPackage: String, srcFingerprint: String, dstFingerprint: String)?
    public var status: UInt8

    public init(filename: String, fileType: UInt8, fileId: UInt8, fileSize: Int32, routing: (srcPackage: String, dstPackage: String, srcFingerprint: String, dstFingerprint: String)? = nil, status: UInt8) {
        self.filename = filename
        self.fileType = fileType
        self.fileId = fileId
        self.fileSize = fileSize
        self.routing = routing
        self.status = status
    }

    public func serialize() -> HuaweiTLV {
        let tlv = HuaweiTLV()
            .put(0x01, filename)
            .put(0x02, fileType)
            .put(0x03, fileId)
            .put(0x04, fileSize)
        if let routing {
            tlv.put(0x08, routing.srcPackage)
                .put(0x09, routing.dstPackage)
                .put(0x0A, routing.srcFingerprint)
                .put(0x0B, routing.dstFingerprint)
        }
        tlv.put(0x0D, status)
        return tlv
    }

    public static func == (lhs: FileDownload2CIncomingInitRequest, rhs: FileDownload2CIncomingInitRequest) -> Bool {
        lhs.filename == rhs.filename
            && lhs.fileType == rhs.fileType
            && lhs.fileId == rhs.fileId
            && lhs.fileSize == rhs.fileSize
            && lhs.routing?.srcPackage == rhs.routing?.srcPackage
            && lhs.routing?.dstPackage == rhs.routing?.dstPackage
            && lhs.routing?.srcFingerprint == rhs.routing?.srcFingerprint
            && lhs.routing?.dstFingerprint == rhs.routing?.dstFingerprint
            && lhs.status == rhs.status
    }
}

public struct FileDownload2CIncomingInitResponse: Equatable {
    public var filename: String
    public var fileType: UInt8
    public var fileId: UInt8
    /// Upstream reads this with `getAsInteger` (flexible width), unlike
    /// `FileDownload2CInitResponse.fileSize` above which uses a fixed
    /// 4-byte `getInteger` — transcribed faithfully rather than
    /// unified, since that's a real difference in upstream's own code.
    public var fileSize: Int
    public var description: String
    public var srcPackage: String
    public var dstPackage: String
    public var srcFingerprint: String?
    public var dstFingerprint: String?

    public init(tlv: HuaweiTLV) throws {
        filename = try tlv.string(0x01)
        fileType = try tlv.byte(0x02)
        fileId = try tlv.byte(0x03)
        fileSize = try tlv.asInteger(0x04)
        description = try tlv.string(0x07)
        srcPackage = try tlv.string(0x08)
        dstPackage = try tlv.string(0x09)
        srcFingerprint = tlv.contains(0x0A) ? try tlv.string(0x0A) : nil
        dstFingerprint = tlv.contains(0x0B) ? try tlv.string(0x0B) : nil
    }
}
