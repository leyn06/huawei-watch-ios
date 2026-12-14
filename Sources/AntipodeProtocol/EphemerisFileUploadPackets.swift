// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/EphemerisFileUpload.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// Negotiates and carries the actual transfer of a GPS ephemeris/almanac
// file to the watch, once `Ephemeris.java` (`EphemerisPackets.swift`,
// service `0x1F`) has decided one is needed -- nothing in either file
// names the other directly, so this link is this project's own
// inference from the two services' purposes, not a confirmed fact.
//
// Every class in this file is watch-initiated: the watch sends an
// "IncomingRequest" (parsed here, never built) and the phone answers
// with a "Response" (built here, never parsed) -- the reverse of which
// side a human might expect to call something a "request" from, but
// it's upstream's own naming (already seen the same way in
// `Ephemeris.java`/`EphemerisPackets.swift`) and kept as-is. Read as:
// "the phone received this incoming request" and "the phone sent this
// response", both named from the phone's own point of view.
//
// Notably, upstream declares *every* id in this file -- the top-level
// service id and all six command ids -- as Java `int` rather than the
// `byte` nearly every other service in this project uses. The same
// cosmetic "int instead of byte" quirk has come up three times before,
// each time scoped to a single command id within an otherwise
// byte-typed file (`MusicControl.UploadMusicFileInfo.id`,
// `Workout.WorkoutCapability.id`, `Workout.NotifyHeartRate.id`); this
// is the first time it's pervasive across an entire file, service id
// included. All of these ids fit comfortably in a `UInt8` regardless,
// so this port keeps the project's usual `UInt8` typing throughout and
// records the quirk here rather than threading `Int`/`Int32` ids
// through this one file for no behavioral difference.

import Foundation

/// `EphemerisFileUpload.id` upstream (declared Java `int`; see this
/// file's header on why it's still `UInt8` here).
public enum EphemerisFileUploadService {
    public static let id: UInt8 = 0x1C
}

// MARK: - FileList (command 0x01)

/// `EphemerisFileUpload.FileList.FileListIncomingRequest` upstream
/// (watch -> phone). Upstream's own comment above the parse logic
/// documents five tags:
///
///     // 0x1 - filenames
///     // 0x2 - fileType
///     // 0x3 - productId
///     // 0x4 - issuerId
///     // 0x5 - cardType
///
/// but the method body only ever reads two of them (`0x2`/`fileType`,
/// unguarded; `0x3`/`productId`, guarded, defaulting to `""` to match
/// upstream's own field initializer). `0x1`/`0x4`/`0x5` are documented
/// but never parsed — transcribed as shipped, not as the wider
/// aspiration the comment describes.
public struct FileListIncomingRequest: Equatable {
    public let fileType: Int8
    public let productId: String

    public static func parse(_ tlv: HuaweiTLV) throws -> FileListIncomingRequest {
        FileListIncomingRequest(
            fileType: Int8(bitPattern: try tlv.byte(0x02)),
            productId: tlv.contains(0x03) ? try tlv.string(0x03) : ""
        )
    }
}

/// `EphemerisFileUpload.FileList.FileListResponse` upstream (phone ->
/// watch): either an error code, or a `files` string whose own format
/// upstream never documents (presumably a delimited list of file
/// names, matching the sibling tag `0x1`'s "filenames" comment on the
/// incoming request above, but not confirmed).
public enum FileListResponse {
    public static let commandId: UInt8 = EphemerisFileUploadCommand.fileList.rawValue

    public static func payload(responseCode: Int32, files: String) -> [UInt8] {
        if responseCode != 0 {
            return HuaweiTLV().put(huaweiResultCodeTag, responseCode).serialize()
        }
        return HuaweiTLV().put(0x01, files).serialize()
    }
}

// MARK: - FileConsult (command 0x02)

/// `EphemerisFileUpload.FileConsult.FileConsultIncomingRequest`
/// upstream (watch -> phone): the watch proposing transfer parameters
/// for an upcoming file download. Every field is individually guarded
/// upstream and defaults to its own field initializer when absent —
/// mirrored here field-by-field rather than collapsed into one
/// all-or-nothing group (unlike `Stress.AutomaticStress`'s feature
/// vector, see `StressPackets.swift`).
public struct FileConsultIncomingRequest: Equatable {
    public let responseCode: Int32
    public let protocolVersion: String?
    public let bitmapEnable: Int8
    public let transferSize: Int16
    public let maxDataSize: Int32
    public let timeOut: Int16
    public let fileType: Int8

    public static func parse(_ tlv: HuaweiTLV) throws -> FileConsultIncomingRequest {
        FileConsultIncomingRequest(
            responseCode: tlv.contains(huaweiResultCodeTag) ? try tlv.int32(huaweiResultCodeTag) : 0,
            protocolVersion: tlv.contains(0x01) ? try tlv.string(0x01) : nil,
            bitmapEnable: tlv.contains(0x02) ? Int8(bitPattern: try tlv.byte(0x02)) : 0,
            transferSize: tlv.contains(0x03) ? try tlv.int16(0x03) : 0,
            maxDataSize: tlv.contains(0x04) ? try tlv.int32(0x04) : 0,
            timeOut: tlv.contains(0x05) ? try tlv.int16(0x05) : 0,
            fileType: tlv.contains(0x06) ? Int8(bitPattern: try tlv.byte(0x06)) : 0
        )
    }
}

/// `EphemerisFileUpload.FileConsult.FileConsultResponse` upstream
/// (phone -> watch): always just a result code, no success-path
/// payload of its own.
public enum FileConsultResponse {
    public static let commandId: UInt8 = EphemerisFileUploadCommand.fileConsult.rawValue

    public static func payload(responseCode: Int32) -> [UInt8] {
        HuaweiTLV().put(huaweiResultCodeTag, responseCode).serialize()
    }
}

// MARK: - QuerySingleFileInfo (command 0x03)

/// `EphemerisFileUpload.QuerySingleFileInfo.QuerySingleFileInfoIncomingRequest`
/// upstream (watch -> phone): the watch asking about one named file.
public struct QuerySingleFileInfoIncomingRequest: Equatable {
    public let responseCode: Int32
    public let fileName: String?

    public static func parse(_ tlv: HuaweiTLV) throws -> QuerySingleFileInfoIncomingRequest {
        QuerySingleFileInfoIncomingRequest(
            responseCode: tlv.contains(huaweiResultCodeTag) ? try tlv.int32(huaweiResultCodeTag) : 0,
            fileName: tlv.contains(0x01) ? try tlv.string(0x01) : nil
        )
    }
}

/// `EphemerisFileUpload.QuerySingleFileInfo.QuerySingleFileInfoResponse`
/// upstream (phone -> watch): either an error code, or the file's size
/// and CRC.
public enum QuerySingleFileInfoResponse {
    public static let commandId: UInt8 = EphemerisFileUploadCommand.querySingleFileInfo.rawValue

    public static func payload(responseCode: Int32, fileSize: Int32, crc: Int16) -> [UInt8] {
        if responseCode != 0 {
            return HuaweiTLV().put(huaweiResultCodeTag, responseCode).serialize()
        }
        return HuaweiTLV().put(0x02, fileSize).put(0x03, crc).serialize()
    }
}

// MARK: - DataRequest (command 0x04)

/// `EphemerisFileUpload.DataRequest.DataRequestIncomingRequest`
/// upstream (watch -> phone): the watch asking for a specific byte
/// range of a specific file. `bitmap`'s upstream default is the
/// nonzero sentinel `(byte) 0xff` (`-1` as a signed Java `byte`) when
/// the tag is absent, not `0` like this file's other guarded
/// defaults — kept exactly, as `Int8(bitPattern: 0xFF)`.
public struct DataRequestIncomingRequest: Equatable {
    public let responseCode: Int32
    public let fileName: String?
    public let offset: Int32
    public let len: Int32
    public let bitmap: Int8

    public static func parse(_ tlv: HuaweiTLV) throws -> DataRequestIncomingRequest {
        DataRequestIncomingRequest(
            responseCode: tlv.contains(huaweiResultCodeTag) ? try tlv.int32(huaweiResultCodeTag) : 0,
            fileName: tlv.contains(0x01) ? try tlv.string(0x01) : nil,
            offset: tlv.contains(0x02) ? try tlv.int32(0x02) : -1,
            len: tlv.contains(0x03) ? try tlv.int32(0x03) : -1,
            bitmap: tlv.contains(0x04) ? Int8(bitPattern: try tlv.byte(0x04)) : Int8(bitPattern: 0xFF)
        )
    }
}

/// `EphemerisFileUpload.DataRequest.DataRequestResponse` upstream
/// (phone -> watch): always writes the result code, and *additionally*
/// writes `filename`/`offset` when, and only when, `responseCode` is
/// exactly the literal decimal `100000` upstream hardcodes inline —
/// confirmed to be `HuaweiResultCode.success.rawValue` (`0x000186A0`)
/// from `ResultCode.swift`, so this port compares against that shared
/// constant instead of repeating the bare literal a second time.
public enum DataRequestResponse {
    public static let commandId: UInt8 = EphemerisFileUploadCommand.dataRequest.rawValue

    public static func payload(responseCode: Int32, filename: String, offset: Int32) -> [UInt8] {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, responseCode)
        if responseCode == HuaweiResultCode.success.rawValue {
            tlv.put(0x02, filename).put(0x03, offset)
        }
        return tlv.serialize()
    }
}

// MARK: - UploadData (command 0x05)

/// `EphemerisFileUpload.UploadData.FileNextChunkSend` upstream (phone
/// -> watch): a bare "send the next chunk" signal with no TLV content
/// at all -- upstream's constructor never assigns `this.tlv`, leaving
/// it unset, so this port's payload is simply empty bytes rather than
/// an empty-but-present `HuaweiTLV()` (there's no observable
/// difference on the wire either way; this is the more literal
/// reading of "never touched").
public enum FileNextChunkSend {
    public static let commandId: UInt8 = EphemerisFileUploadCommand.uploadData.rawValue

    public static func payload() -> [UInt8] {
        []
    }
}

/// `EphemerisFileUpload.UploadData.UploadDataResponse` upstream (watch
/// -> phone): unique across this entire project. Every other
/// `parseTlv()` ported so far reads fields directly from an
/// already-populated `this.tlv` that the framing layer (this project's
/// `Framing.swift`) is responsible for producing. This one instead
/// re-parses the packet's own raw `payload` bytes from scratch,
/// skipping the first two of them:
///
///     this.tlv = new HuaweiTLV();
///     this.tlv.parse(payload, 2, payload.length - 2);
///     this.responseCode = this.tlv.getInteger(0x7f);
///
/// Nothing in this file (or `HuaweiPacket`'s shared base class, not
/// mirrored in this project) explains why exactly two header bytes
/// are skipped here and nowhere else — this project's architecture
/// deliberately keeps payload/framing extraction separate from
/// TLV-level parsing (see `Framing.swift`), so rather than guessing at
/// the two-byte skip's meaning or reimplementing raw-payload handling
/// inside this file, `parse(_:)` below takes an already-parsed
/// `HuaweiTLV` like every other parse function in this project. The
/// two-byte skip itself is flagged here as an open question for
/// whichever layer eventually wires up this command's real framing.
public struct UploadDataResponse: Equatable {
    public let responseCode: Int32

    public static func parse(_ tlv: HuaweiTLV) throws -> UploadDataResponse {
        UploadDataResponse(responseCode: try tlv.int32(huaweiResultCodeTag))
    }
}

// MARK: - UploadDone (command 0x06)

/// `EphemerisFileUpload.UploadDone.UploadDoneIncomingRequest` upstream
/// (watch -> phone): the watch reporting the final result of the
/// whole upload it just finished. `uploadResult`'s meaning (an error
/// code? a simple success/failure flag?) is not documented upstream.
public struct UploadDoneIncomingRequest: Equatable {
    public let uploadResult: Int8

    public static func parse(_ tlv: HuaweiTLV) throws -> UploadDoneIncomingRequest {
        UploadDoneIncomingRequest(uploadResult: Int8(bitPattern: try tlv.byte(0x01)))
    }
}

/// `EphemerisFileUpload.UploadDone.UploadDoneResponse` upstream (phone
/// -> watch): always just a result code, acknowledging the report
/// above.
public enum UploadDoneResponse {
    public static let commandId: UInt8 = EphemerisFileUploadCommand.uploadDone.rawValue

    public static func payload(responseCode: Int32) -> [UInt8] {
        HuaweiTLV().put(huaweiResultCodeTag, responseCode).serialize()
    }
}
