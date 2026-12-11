// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Ephemeris.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// GPS ephemeris/almanac data assists the watch's own GPS in getting a
// faster fix. This service is about negotiating *when* and *what*
// ephemeris file to download, not the download itself -- the file
// transfer is presumably one of the already-ported FileDownload
// services (`FileDownload2CPackets.swift`/`FileDownload0APackets.swift`),
// though nothing in this file names which one, so no claim is made
// about that link.

import Foundation

/// `Ephemeris.id` upstream.
public enum EphemerisService {
    public static let id: UInt8 = 0x1F
}

// MARK: - OperatorData (command 0x01)

/// `Ephemeris.OperatorData.OperatorIncomingRequest` upstream: a watch ->
/// phone-only packet, so this file has no payload builder for it, only
/// a parser.
public struct OperatorIncomingRequest: Equatable {
    /// Declared `byte` upstream -- kept as `Int8` to match.
    public var operationInfo: Int8
    /// Declared `int` upstream, read via the plain 4-byte `getInteger`.
    public var operationTime: Int32

    /// Upstream's own comment, left exactly as confusing as it reads
    /// there: `//TODO: can contain many elements.` followed by a
    /// commented-out `getObjects(0x81)` call -- but the *shipped* code
    /// below it uses the singular `getObject(0x81)` and only ever reads
    /// the first such container, silently ignoring any sibling `0x81`
    /// entries a real packet might contain. Transcribed as shipped, not
    /// as upstream's own commented-out aspiration.
    public static func parse(_ tlv: HuaweiTLV) throws -> OperatorIncomingRequest {
        let subTlv = try tlv.object(0x81)
        return OperatorIncomingRequest(
            operationInfo: Int8(bitPattern: try subTlv.byte(0x02)),
            operationTime: try subTlv.int32(0x03)
        )
    }
}

/// `Ephemeris.OperatorData.OperatorResponse` upstream: a phone -> watch
/// acknowledgement the phone sends in reply to `OperatorIncomingRequest`,
/// carrying a response code the caller supplies rather than always the
/// generic success value `ResultCode.swift` documents (upstream's own
/// constructor takes `responseCode` as a plain parameter, not hardcoded).
public enum OperatorResponse {
    public static let commandId: UInt8 = EphemerisCommand.operatorData.rawValue

    /// Upstream's own `.put(0x7f, responseCode)` where `responseCode` is
    /// a plain `int` parameter -- the 4-byte big-endian overload, same
    /// tag `ResultCode.swift`'s `huaweiResultCodeTag` already documents,
    /// but not necessarily `HuaweiResultCode.success`'s value here.
    public static func payload(responseCode: Int32) -> [UInt8] {
        HuaweiTLV().put(0x7F, responseCode).serialize()
    }
}

// MARK: - ParameterConsult (command 0x02)

/// `Ephemeris.ParameterConsult.Request` upstream (command `0x02`): asks
/// the watch what ephemeris file it needs, if any.
public enum ParameterConsultRequest {
    public static let commandId: UInt8 = EphemerisCommand.parameterConsult.rawValue

    /// Upstream: a single bare tag, `new HuaweiTLV().put(0x81)`.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x81).serialize()
    }
}

/// `Ephemeris.ParameterConsult.Response` upstream.
public struct ParameterConsultResult: Equatable {
    /// Declared `int` upstream, but computed as `subTlv.getByte(0x04) *
    /// 1000` -- a *single byte*, sign-extended to `int` by Java's usual
    /// widening, multiplied by 1000. Named like a full device
    /// timestamp but, read literally, can only ever represent one of
    /// 256 distinct values (and a negative one for any byte with its
    /// top bit set) -- confirmed directly from source and transcribed
    /// exactly as shipped; this project makes no claim about whether
    /// that's upstream's intent or a latent bug, since nothing here
    /// resolves which.
    public var consultDeviceTime: Int32
    /// Declared `byte` upstream.
    public var downloadVersion: Int8
    public var downloadTag: String

    /// Same singular-vs-plural `getObject(0x81)` note as
    /// `OperatorIncomingRequest.parse` above applies here too --
    /// upstream's own commented-out `getObjects(0x81)` TODO, shipped
    /// code reads only the first.
    public static func parse(_ tlv: HuaweiTLV) throws -> ParameterConsultResult {
        let subTlv = try tlv.object(0x81)
        let rawByte = try subTlv.byte(0x04)
        let signedByte = Int8(bitPattern: rawByte)
        return ParameterConsultResult(
            consultDeviceTime: Int32(signedByte) * 1000,
            downloadVersion: Int8(bitPattern: try subTlv.byte(0x05)),
            downloadTag: try subTlv.string(0x06)
        )
    }
}

// MARK: - FileStatus (command 0x03)

/// `Ephemeris.FileStatus.Request` upstream (command `0x03`): reports
/// the ephemeris file's on-phone download/processing status to the
/// watch. Upstream's own `status` parameter is declared `byte`, kept
/// as `Int8` here to match (it's a status code, not a count or
/// magnitude, so there's no ergonomic reason to widen it to `UInt8`
/// the way this project does for plain thresholds elsewhere).
public enum FileStatusRequest {
    public static let commandId: UInt8 = EphemerisCommand.fileStatus.rawValue

    public static func payload(status: Int8) -> [UInt8] {
        HuaweiTLV().put(0x01, UInt8(bitPattern: status)).serialize()
    }
}

/// `Ephemeris.FileStatus.Response` upstream: a bare generic-result-code
/// ack read via the plain 4-byte `getInteger` (same tag
/// `ResultCode.swift` documents), stored as-is rather than compared
/// against `HuaweiResultCode.success` -- upstream's own `parseTlv` just
/// assigns it to a field, it doesn't branch on it.
public enum FileStatusResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int32 {
        try tlv.int32(0x7F)
    }
}
