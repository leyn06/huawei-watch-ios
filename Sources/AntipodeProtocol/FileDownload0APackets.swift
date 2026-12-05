// Antipode — an independent iOS client for Huawei wearables
//
// Ports `FileDownloadService0A` (service `0x0A`) itself — the older
// sibling of `FileDownloadService2C` (service `0x2C`, see
// FileDownload2CPackets.swift). Both upstream classes carry the
// identical doc comment ("for 'older' devices/implementations... newer
// ones might be using service id 0x2c... which one is used is reported
// by the band in 0x01 0x31") — see `DeviceCapabilityPackets.swift`'s
// `SettingRelatedResponse` for that capability bitmap. This project
// hasn't confirmed live which of the two the Watch Fit 4 actually uses
// for any given file type.
//
// Despite the shared naming convention with `FileDownload2CCommand`,
// the command shapes are genuinely different, not just renamed:
// `fileDownloadInit` here is **one command id shared by four different
// request shapes** (debug/sleep/GPS/RRI files, upstream as four
// separate `HuaweiPacket` subclasses under the same `FileDownloadInit.id`),
// modeled below as one enum rather than four structs so a caller can't
// accidentally send a shape that doesn't match its own `commandId`.
// There is also no `fileRequestHash` command on this side at all.
//
// `blockResponse` (command `0x05`) is, like its `0x2C` counterpart, one
// of this project's flagged non-TLV payloads. Unlike `0x2C`'s version,
// upstream's own parser here has a try/catch fallback: it first tries
// to parse+decrypt the payload as a TLV envelope starting at a fixed
// offset, and *if that throws*, falls back to treating the payload as
// already-plaintext starting two bytes further in. This project does
// not know what those two skipped bytes are in the fallback case (a
// slice/sequence marker specific to this one command? partial framing
// left over from a layer already stripped elsewhere in this project's
// own `Framing.swift`? upstream's own code doesn't say) — rather than
// guess, this port only models the post-decryption shape (`number` +
// `data`), leaving the encrypted-vs-plaintext branch, and especially
// the fallback offset, to whatever caller already has
// `EncryptedEnvelope.swift` wired in to make that call correctly.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/FileDownloadService0A.java
//     Copyright (C) 2024 Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - FileDownloadInit (command 0x01)

/// One of four request shapes sharing the same command id upstream.
/// `.debugFiles` is the odd one out: its upstream `Request` builds a
/// genuinely empty TLV (no discriminator tag at all) — there is no
/// `0x00` or similar byte for "debug" the way `0x01`/`0x02`/`0x04` mark
/// the other three, so this project doesn't invent one.
public enum FileDownload0AInitRequest: Equatable {
    case debugFiles
    case sleepFiles(startTime: Int32, endTime: Int32)
    /// `workoutId` is a `short` upstream.
    case gpsFile(workoutId: Int16)
    case rriFile(startTime: Int32, endTime: Int32)

    public func serialize() -> HuaweiTLV {
        switch self {
        case .debugFiles:
            return HuaweiTLV()
        case .sleepFiles(let startTime, let endTime):
            let inner = HuaweiTLV().put(0x04, startTime).put(0x05, endTime)
            return HuaweiTLV().put(0x02, UInt8(0x01)).put(0x83, object: inner)
        case .gpsFile(let workoutId):
            // Upstream's own comment on tag 0x07: "Might be type?" --
            // transcribed as the literal byte it always sends, not
            // given a more confident name.
            let innerWorkout = HuaweiTLV().put(0x09, workoutId)
            let inner = HuaweiTLV().put(0x07, UInt8(0x01)).put(0x88, object: innerWorkout)
            return HuaweiTLV().put(0x02, UInt8(0x02)).put(0x86, object: inner)
        case .rriFile(let startTime, let endTime):
            let inner = HuaweiTLV().put(0x10, startTime).put(0x11, endTime)
            return HuaweiTLV().put(0x02, UInt8(0x04)).put(0x8F, object: inner)
        }
    }
}

/// Shared by all four request shapes above.
public struct FileDownload0AInitResponse: Equatable {
    /// Upstream parses one string (tag `0x01`, or — for the GPS request
    /// specifically — a differently-nested string at `0x8B`/`0x8C`/
    /// `0x0D`) and splits it on `;`.
    public var fileNames: [String]

    public init(tlv: HuaweiTLV) throws {
        let possibleNames: String
        if tlv.contains(0x01) {
            possibleNames = try tlv.string(0x01)
        } else {
            // GPS path. Upstream's own comment: "also has workoutId
            // (0x09) and another tag (0x0e), not sure of the meaning" --
            // neither is read into anything, so neither is ported here.
            possibleNames = try tlv.object(0x8B).object(0x8C).string(0x0D)
        }
        fileNames = possibleNames.split(separator: ";").map(String.init)
    }
}

// MARK: - FileParameters (command 0x02)

public struct FileDownload0AFileParametersRequest: Equatable {
    /// `0x00` serializes to an empty TLV (upstream's own comment:
    /// "NOTE: empty for debug files"). `0x02` additionally sends tag
    /// `0x07 = 0x03` — upstream doesn't explain why `0x02` specifically
    /// gets this extra tag.
    public var fileType: UInt8

    public init(fileType: UInt8) {
        self.fileType = fileType
    }

    public func serialize() -> HuaweiTLV {
        guard fileType != 0x00 else { return HuaweiTLV() }
        let tlv = HuaweiTLV().put(0x06, fileType)
        if fileType == 0x02 {
            tlv.put(0x07, UInt8(0x03))
        }
        return tlv
    }
}

public struct FileDownload0AFileParametersResponse: Equatable {
    public var version: String
    public var unknown: Bool
    public var packetSize: Int16
    public var maxBlockSize: Int16
    public var timeout: Int16

    public init(tlv: HuaweiTLV) throws {
        version = try tlv.string(0x01)
        unknown = try tlv.bool(0x02)
        packetSize = try tlv.int16(0x03)
        maxBlockSize = try tlv.int16(0x04)
        timeout = try tlv.int16(0x05)
    }
}

// MARK: - FileInfo (command 0x03)

public struct FileDownload0AFileInfoRequest: Equatable {
    public var fileName: String

    public init(fileName: String) {
        self.fileName = fileName
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV().put(0x01, fileName)
    }
}

/// Every field is `nil` when its tag is absent, matching upstream's own
/// `if (this.tlv.contains(...))` guards around each one — rather than
/// upstream's own sentinel defaults (`0` for `fileLength`, `-1` for the
/// other three), which this project doesn't carry over (same reasoning
/// as `DeviceStatusResponse.status` in PairingPackets.swift: an
/// explicit `nil` keeps "absent" distinguishable from a real `0`/`-1`
/// value, which a sentinel can't).
public struct FileDownload0AFileInfoResponse: Equatable {
    public var fileLength: Int32?
    public var transferType: Int8?
    public var fileCreateTime: Int32?
    public var unknown: Int8?

    public init(tlv: HuaweiTLV) throws {
        fileLength = tlv.contains(0x02) ? try tlv.int32(0x02) : nil
        transferType = tlv.contains(0x04) ? Int8(bitPattern: try tlv.byte(0x04)) : nil
        fileCreateTime = tlv.contains(0x05) ? try tlv.int32(0x05) : nil
        unknown = tlv.contains(0x06) ? Int8(bitPattern: try tlv.byte(0x06)) : nil
    }
}

// MARK: - RequestBlock (command 0x04)

public struct FileDownload0ARequestBlockRequest: Equatable {
    public var fileName: String
    /// Upstream's own comment on both this and `size`: "TODO: not for
    /// AW70" — i.e. these two tags may not apply to every device type,
    /// unconfirmed further upstream.
    public var offset: Int32
    public var size: Int32

    public init(fileName: String, offset: Int32, size: Int32) {
        self.fileName = fileName
        self.offset = offset
        self.size = size
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01, fileName)
            .put(0x02, offset)
            .put(0x03, size)
    }
}

public struct FileDownload0ARequestBlockResponse: Equatable {
    /// Upstream calls `getInteger(0x7f)` with no `contains` guard at
    /// all, so a response missing tag `0x7F` entirely is a malformed
    /// packet, not a legitimate not-ok response — ported as a `throw`
    /// here to match, via the same tag `ResultCode.swift` names
    /// `huaweiResultCodeTag`. Checked against `HuaweiResultCode.success`
    /// specifically (exact equality, like upstream), not
    /// `isKnownSuccess` — this command's own source never mentions the
    /// `0x186A3` variant, so there's no reason to accept it here.
    public var isOk: Bool
    /// `nil` unless `isOk` and tag `0x01` is present — matching
    /// upstream's `if (isOk) { if (this.tlv.contains(0x01)) ... }`
    /// nesting exactly.
    public var filename: String?
    /// `0` unless `isOk` and tag `0x02` is present, matching upstream's
    /// own field initializer (`public int offset = 0;`) exactly — a
    /// real default, not a sentinel, so kept as a plain `Int32` rather
    /// than optional (unlike `FileDownload0AFileInfoResponse` above).
    public var offset: Int32

    public init(tlv: HuaweiTLV) throws {
        isOk = try tlv.int32(huaweiResultCodeTag) == HuaweiResultCode.success.rawValue
        if isOk {
            filename = tlv.contains(0x01) ? try tlv.string(0x01) : nil
            offset = tlv.contains(0x02) ? try tlv.int32(0x02) : 0
        } else {
            filename = nil
            offset = 0
        }
    }
}

// MARK: - BlockResponse (command 0x05)

/// Watch -> phone. **Not a TLV payload** — see this file's header for
/// the encrypted/plaintext fallback ambiguity this port deliberately
/// doesn't resolve. `init(decryptedPayload:)` takes the bytes already
/// past whichever of those two paths a caller determined applies.
public struct FileDownload0ABlockResponse: Equatable {
    /// Upstream's own field name: `number`, not `fileId` — unlike
    /// `0x2C`'s `BlockResponse`, this side has no `offset`/`unknown`
    /// fields at all, just this one byte and the data that follows.
    public var number: UInt8
    public var data: [UInt8]

    public init(decryptedPayload: [UInt8]) throws {
        guard let first = decryptedPayload.first else {
            throw TLVParseError("FileDownload0A BlockResponse payload is empty, need at least 1 byte for number")
        }
        number = first
        data = Array(decryptedPayload.dropFirst())
    }
}

// MARK: - FileDownloadCompleteRequest (command 0x06)

public struct FileDownload0ACompleteRequest: Equatable {
    public init() {}

    public func serialize() -> HuaweiTLV {
        HuaweiTLV().put(0x06, true)
    }
}
