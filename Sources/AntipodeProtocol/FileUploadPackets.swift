// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/FileUpload.java
//     Copyright (C) 2024 Vitalii Tomin
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x28): the generic file
// upload handshake used for watchfaces, music, background images,
// apps, and firmware -- announcing a file (name/size/type), hashing
// it, negotiating upload parameters (chunk size, timing, whether to
// skip encryption), and acknowledging completion.
//
// This file ports the wire shapes only -- which message leads to which
// next message (e.g. "a FileHashSend notification means send
// FileHashSendRequest back") is ported separately in
// `FileUploadSequence.swift`, the same split `Commands.swift`/
// `PairingSequence.swift` already use for the pairing handshake.
//
// One command in this service, `fileNextChunkSend` (0x06), is
// deliberately NOT given a request builder here. Upstream's own
// `FileUpload.FileNextChunkSend` class never assigns `this.tlv` at
// all in its constructor -- it only sets `serviceId`/`commandId` and
// `complete = true`. Its real wire content instead comes from a
// completely separate method, `HuaweiPacket.serializeFileChunk(...)`,
// a stateful raw-byte framer (confirmed by reading it directly) that
// builds a 6-byte sub-header (file id, a wrapping chunk-index byte,
// and a 4-byte big-endian upload-position offset) in front of each
// slice of the raw file bytes, encrypts each slice if requested, and
// hands the result to the same envelope-level packet-slicing method
// (`serializeSliced`) used for ordinary oversized TLV payloads -- all
// of it bypassing `HuaweiTLV`/the static payload-function shape every
// other packet in this project follows. Porting that raw chunking
// method is out of scope for this file; it's flagged here, rather
// than silently skipped or half-ported as if it were an empty-TLV
// request, as a deliberately deferred piece of future work (see
// RESEARCH.md).

import Foundation

/// `FileUpload.id` upstream.
public enum FileUploadService {
    public static let id: UInt8 = 0x28
}

/// `FileUpload.Filetype` upstream -- a non-exhaustive set of named byte
/// constants, not a closed enum. `0x04`/`0x05` are skipped upstream (a
/// real gap in its own numbering, transcribed as found rather than
/// silently closed). `fileType` parameters below take a plain `UInt8`
/// rather than one of these cases, since an unnamed value is still a
/// legal thing to send -- this project's own convention for a
/// non-exhaustive upstream constant set, same reasoning as
/// `HuaweiResultCode.isKnownSuccess` in `ResultCode.swift`.
public enum FileUploadFiletype {
    public static let watchface: UInt8 = 1
    public static let music: UInt8 = 2
    public static let backgroundImage: UInt8 = 3
    public static let app: UInt8 = 6
    public static let firmware: UInt8 = 7
}

/// `FileUpload.FileUploadParams` upstream -- every field defaults to
/// its Java-side value. `appWaitTime`/`bitmapEnable`/`unitSize`/
/// `maxApplyDataSize`/`interval` are all read via the variable-width
/// `getAsInteger` upstream, hence `Int` here (matching this project's
/// established fixed-vs-variable-width convention -- see
/// `DataSyncPackets.swift`'s `EventCommandResult` for the same
/// distinction spelled out at length); `receivedFileSize` is read via
/// the plain 4-byte `getInteger`, hence `Int32`.
public struct FileUploadParams: Equatable {
    public var fileId: UInt8
    public var protocolVersion: String
    public var appWaitTime: Int
    public var bitmapEnable: Int
    public var unitSize: Int
    public var maxApplyDataSize: Int
    public var interval: Int
    public var receivedFileSize: Int32
    /// "optional for older devices" per upstream's own comment on the
    /// response parser below -- defaults to `0`, same as upstream's own
    /// field initializer, when the device doesn't report it.
    public var noEncrypt: UInt8

    public init(
        fileId: UInt8 = 0,
        protocolVersion: String = "",
        appWaitTime: Int = 0,
        bitmapEnable: Int = 0,
        unitSize: Int = 0,
        maxApplyDataSize: Int = 0,
        interval: Int = 0,
        receivedFileSize: Int32 = 0,
        noEncrypt: UInt8 = 0
    ) {
        self.fileId = fileId
        self.protocolVersion = protocolVersion
        self.appWaitTime = appWaitTime
        self.bitmapEnable = bitmapEnable
        self.unitSize = unitSize
        self.maxApplyDataSize = maxApplyDataSize
        self.interval = interval
        self.receivedFileSize = receivedFileSize
        self.noEncrypt = noEncrypt
    }
}

// MARK: - FileInfoSend (command 0x02)

/// `FileUpload.FileInfoSend` upstream (command 0x02): announces a new
/// file upload (name, size, type). For `fileType ==
/// FileUploadFiletype.watchface` specifically, upstream additionally
/// splits `fileName` into a name/version pair by `"_"` -- unguarded,
/// the exact same shape as `WatchfaceOperationRequest.payload`
/// elsewhere in this project (see that function's and
/// `InvalidWatchfaceFileNameError`'s doc comments): a `fileName` with
/// no `"_"` throws rather than silently defaulting, matching
/// upstream's own unguarded `fileName.split("_")[1]`. This file reuses
/// that same error type rather than declaring a second one, since it's
/// the identical failure mode on the identical input shape.
///
/// The `srcPackage`/`dstPackage`/fingerprint block (tags `0x08`-`0x0c`)
/// is only written when *both* `srcPackage` and `dstPackage` are
/// non-nil, matching upstream's own `if (srcPackage != null &&
/// dstPackage != null)` guard. Upstream's `srcFingerprint`/
/// `dstFingerprint` constructor parameters are plain (non-null-checked)
/// `String`s written unconditionally once inside that guard; this port
/// gives them non-optional `String` parameters defaulting to `""`
/// rather than mirroring Java's unchecked-nullability gap with Swift
/// optionals and a force-unwrap, since the two are only ever written
/// together with the package names and a caller not supplying the
/// package names has no need to supply real fingerprints either.
public enum FileInfoSendRequest {
    public static let commandId: UInt8 = FileUploadCommand.fileInfoSend.rawValue

    public static func payload(
        fileName: String,
        fileSize: Int32,
        fileType: UInt8,
        srcPackage: String? = nil,
        dstPackage: String? = nil,
        srcFingerprint: String = "",
        dstFingerprint: String = ""
    ) throws -> [UInt8] {
        let tlv = HuaweiTLV()
            .put(0x01, fileName)
            .put(0x02, fileSize)
            .put(0x03, fileType)

        if fileType == FileUploadFiletype.watchface {
            let parts = fileName.split(separator: "_", omittingEmptySubsequences: false)
            guard parts.count > 1 else {
                throw InvalidWatchfaceFileNameError(fileName: fileName)
            }
            tlv.put(0x05, String(parts[0]))
                .put(0x06, String(parts[1]))
        }

        if let srcPackage, let dstPackage {
            tlv.put(0x08, srcPackage)
                .put(0x09, dstPackage)
                .put(0x0a)
                .put(0x0b, srcFingerprint)
                .put(0x0c, dstFingerprint)
        }

        return tlv.serialize()
    }
}

/// Parses `FileUpload.FileInfoSend.Response` -- a bare, unguarded
/// `0x7F` result-code read (`getInteger(0x7f)`, stored raw, not
/// compared against success), the same convention already used for
/// `EphemerisPackets.swift`'s `FileStatusResponse`.
public enum FileInfoSendResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int32 {
        try tlv.int32(huaweiResultCodeTag)
    }
}

// MARK: - FileHashSend (command 0x03)

/// `FileUpload.FileHashSend` upstream (command 0x03): uploads a hash of
/// the file being sent, keyed to the file id established by a prior
/// `FileInfoSend` round trip.
public enum FileHashSendRequest {
    public static let commandId: UInt8 = FileUploadCommand.fileHashSend.rawValue

    public static func payload(fileId: UInt8, hash: [UInt8]) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, fileId)
            .put(0x03, hash)
            .serialize()
    }
}

/// Parses `FileUpload.FileHashSend.Response` -- an unguarded
/// `getByte(0x01)`.
public enum FileHashSendResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> UInt8 {
        try tlv.byte(0x01)
    }
}

// MARK: - FileUploadConsultAck (command 0x04)

/// `FileUpload.FileUploadConsultAck` upstream (command 0x04): the
/// phone's acknowledgment that it's ready to receive the watch's
/// upload-parameter consultation. Always writes a hardcoded "ok" result
/// code (tag `0x7F`, value `HuaweiResultCode.success`) rather than a
/// caller-supplied status -- the same hardcoded-ok pattern already seen
/// in `WatchfaceConfirmRequest.payload` elsewhere in this project,
/// expressed the same way here rather than as the raw literal
/// `0x000186A0` upstream itself uses.
public enum FileUploadConsultAckRequest {
    public static let commandId: UInt8 = FileUploadCommand.fileUploadConsultAck.rawValue

    /// `noEncryption` upstream is a `byte` compared against the literal
    /// `1` (`if (noEncryption == 1)`) -- modeled here as `Bool` since no
    /// other value upstream's own check treats specially.
    public static func payload(fileId: UInt8, noEncryption: Bool) -> [UInt8] {
        let tlv = HuaweiTLV()
            .put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue)
            .put(0x01, fileId)
        if noEncryption {
            // Upstream's own comment: "need on devices which generally
            // encrypted, but files" [sic] -- transcribed as written,
            // not smoothed into grammatical English.
            tlv.put(0x09, UInt8(0x01))
        }
        return tlv.serialize()
    }
}

/// Parses `FileUpload.FileUploadConsultAck.Response` into a
/// `FileUploadParams`. `noEncrypt` (tag `0x09`) is read only when
/// present -- upstream's own comment: "optional for older devices" --
/// leaving `FileUploadParams.noEncrypt` at its default `0` otherwise,
/// the same guarded-vs-default convention used throughout this
/// project.
public enum FileUploadConsultAckResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> FileUploadParams {
        var params = FileUploadParams()
        params.fileId = try tlv.byte(0x01)
        params.protocolVersion = try tlv.string(0x02)
        params.appWaitTime = try tlv.asInteger(0x03)
        params.bitmapEnable = try tlv.asInteger(0x04)
        params.unitSize = try tlv.asInteger(0x05)
        params.maxApplyDataSize = try tlv.asInteger(0x06)
        params.interval = try tlv.asInteger(0x07)
        params.receivedFileSize = try tlv.int32(0x08)
        if tlv.contains(0x09) {
            params.noEncrypt = try tlv.byte(0x09)
        }
        return params
    }
}

// MARK: - FileNextChunkParams (command 0x05)

/// `FileUpload.FileNextChunkParams` upstream (command 0x05): the
/// watch's request for the next chunk of the file being uploaded --
/// watch -> phone-only, so this file has no request builder for it,
/// only a parser, the same shape as `EphemerisPackets.swift`'s
/// `OperatorIncomingRequest`.
public struct FileNextChunkParams: Equatable {
    public var bytesUploaded: Int32
    public var nextChunkSize: Int32

    public static func parse(_ tlv: HuaweiTLV) throws -> FileNextChunkParams {
        FileNextChunkParams(
            bytesUploaded: try tlv.int32(0x02),
            nextChunkSize: try tlv.int32(0x03)
        )
    }
}

// MARK: - FileNextChunkSend (command 0x06)
//
// Deliberately not ported here -- see this file's header comment for
// why `FileUpload.FileNextChunkSend` has no corresponding Swift type.

// MARK: - FileUploadResult (command 0x07)

/// `FileUpload.FileUploadResult` upstream (command 0x07): the phone's
/// final acknowledgment that it has finished receiving the upload.
/// Like `FileUploadConsultAckRequest` above, always writes the same
/// hardcoded "ok" result code rather than a caller-supplied status.
public enum FileUploadResultRequest {
    public static let commandId: UInt8 = FileUploadCommand.fileUploadResult.rawValue

    public static func payload(fileId: UInt8) -> [UInt8] {
        HuaweiTLV()
            .put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue)
            .put(0x01, fileId)
            .serialize()
    }
}

/// Parses `FileUpload.FileUploadResult.Response` -- an unguarded
/// `getByte(0x02)`. Upstream's own `status` field carries no `public`
/// modifier (package-private), unlike nearly every other parsed field
/// in this file -- transcribed as a visibility quirk, not a sign the
/// field itself means anything different.
public enum FileUploadResultResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> UInt8 {
        try tlv.byte(0x02)
    }
}

// MARK: - FileUploadDeviceResponse (command 0x08)

/// `FileUpload.FileUploadDeviceResponse` upstream (command 0x08):
/// response-only, so this file has no request builder for it. The
/// first port in this project to exercise either of `TLV.swift`'s new
/// two-argument default-returning methods, `byte(_:default:)` and
/// `asInteger(_:default:)` -- see those methods' own doc comments for
/// why they are NOT simply their single-argument siblings wrapped in
/// try/catch. Because both underlying reads already default rather
/// than throw, `parse` below is non-throwing too, unlike nearly every
/// other parser in this project.
public struct FileUploadDeviceResponse: Equatable {
    public var fileId: UInt8
    public var code: Int

    public static func parse(_ tlv: HuaweiTLV) -> FileUploadDeviceResponse {
        FileUploadDeviceResponse(
            fileId: tlv.byte(0x01, default: 0),
            code: tlv.asInteger(huaweiResultCodeTag, default: 0)
        )
    }
}
