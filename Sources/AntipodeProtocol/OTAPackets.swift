// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/OTA.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x09): the firmware OTA
// update handshake -- query/negotiate an update, upload its data in
// chunks, report progress, and fetch its change log. Upstream marks
// every request in this file `this.isEncrypted = false`, each time
// with the identical comment: "NOTE: not sure but looks like
// unencrypted" -- a genuine, unresolved uncertainty upstream itself
// flags, not a settled fact. Not re-ported as an actual `isEncrypted`
// property here (this project's `HuaweiPacketSerializer`/
// `HuaweiEnvelope` pair, not individual packet-payload functions,
// is where that flag would apply -- see `Framing.swift`), but worth
// recording here since it's the same unresolved note on every single
// request type below.
//
// One command, `NextChunkSend` (0x04), has no request builder here --
// see that section's comment for why (the same out-of-architecture
// raw-chunk-framing situation already documented for
// `FileUploadPackets.swift`'s `fileNextChunkSend`).

import Foundation

/// `OTA.id` upstream.
public enum OTAService {
    public static let id: UInt8 = 0x09
}

// MARK: - StartQuery (command 0x01)

/// `OTA.StartQuery.Request` upstream.
public enum OTAStartQueryRequest {
    public static let commandId: UInt8 = OTACommand.startQuery.rawValue

    /// `add` controls whether a fixed, hardcoded value (`5`) is
    /// written at tag `0x05` -- `add` itself is never written to the
    /// wire, only used as a gate, matching upstream's own `if (add)
    /// this.tlv.put(0x05, (byte) 5);`.
    public static func payload(
        firmwareVersion: String,
        fileId: Int16,
        operation: UInt8,
        add: Bool
    ) -> [UInt8] {
        let tlv = HuaweiTLV()
            .put(0x01, firmwareVersion)
            .put(0x02, fileId)
            .put(0x03, operation)
        if add {
            tlv.put(0x05, UInt8(5))
        }
        return tlv.serialize()
    }
}

/// Parses `OTA.StartQuery.Response` upstream. Both fields are guarded
/// by `contains()` upstream, left at their Java zero-initialized
/// defaults (`0`) when absent -- the same "contains-guarded manual
/// default" shape used throughout this project.
public struct OTAStartQueryResult: Equatable {
    public var batteryThreshold: UInt8
    public var respCode: Int32

    public static func parse(_ tlv: HuaweiTLV) throws -> OTAStartQueryResult {
        var result = OTAStartQueryResult(batteryThreshold: 0, respCode: 0)
        if tlv.contains(0x04) {
            result.batteryThreshold = try tlv.byte(0x04)
        }
        if tlv.contains(huaweiResultCodeTag) {
            result.respCode = try tlv.int32(huaweiResultCodeTag)
        }
        return result
    }
}

// MARK: - DataParams (command 0x02)

/// `OTA.DataParams.Request` upstream: a bare query, no parameters.
/// Unlike `Earphones.GetAudioModeRequest.Request`, this one *does*
/// explicitly initialize `this.tlv = new HuaweiTLV();`.
public enum OTADataParamsRequest {
    public static let commandId: UInt8 = OTACommand.dataParams.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().serialize()
    }
}

/// Parses `OTA.DataParams.Response` upstream into
/// `HuaweiOTAManager.UploadInfo`. `maxUnitSize` is read **unguarded**
/// (`this.tlv.getAsInteger(0x3)`, no `contains()` check), unlike every
/// other field here -- confirmed by reading the source directly, not
/// assumed from the surrounding guarded fields' shape.
public struct OTAUploadInfo: Equatable {
    public var waitTimeout: Int
    public var restartTimeout: Int
    public var maxUnitSize: Int
    public var interval: Int64
    public var ack: Bool
    /// Upstream's own field name, `offset` -- despite being a `Bool`,
    /// not an actual byte offset or position. Transcribed as named;
    /// no other documented meaning exists upstream.
    public var offset: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> OTAUploadInfo {
        var info = OTAUploadInfo(
            waitTimeout: 0,
            restartTimeout: 0,
            maxUnitSize: 0,
            interval: 0,
            ack: false,
            offset: false
        )
        if tlv.contains(0x01) {
            info.waitTimeout = try tlv.asInteger(0x01)
        }
        if tlv.contains(0x02) {
            info.restartTimeout = try tlv.asInteger(0x02)
        }
        // Unguarded upstream -- see this type's own doc comment above.
        info.maxUnitSize = try tlv.asInteger(0x03)
        if tlv.contains(0x04) {
            info.interval = try tlv.asLong(0x04)
        }
        if tlv.contains(0x05) {
            info.ack = try tlv.asLong(0x05) == 1
        }
        if tlv.contains(0x06) {
            info.offset = try tlv.asLong(0x06) == 1
        }
        return info
    }
}

// MARK: - DataChunkRequest (command 0x03)

/// `OTA.DataChunkRequest.Response` upstream: watch -> phone-only, so
/// this file has no request builder for it, only a parser. Upstream's
/// own early-return on an error code -- `fileOffset`/`chunkLength`/
/// `bitmap`/`wifiSend` are left unset whenever tag `0x7F` is present --
/// modeled here as a two-case enum rather than a flat struct with
/// sentinel-default fields, the same reasoning already used for
/// `DataSyncPackets.swift`'s early-returning `ConfigCommandResponse`.
public enum OTADataChunkResult: Equatable {
    case error(Int32)
    case chunk(fileOffset: Int64, chunkLength: Int64, bitmap: [UInt8]?, wifiSend: Int64)

    public static func parse(_ tlv: HuaweiTLV) throws -> OTADataChunkResult {
        if tlv.contains(huaweiResultCodeTag) {
            return .error(try tlv.int32(huaweiResultCodeTag))
        }
        let fileOffset = try tlv.asLong(0x01)
        let chunkLength = try tlv.asLong(0x02)
        var bitmap: [UInt8]?
        if tlv.contains(0x03) {
            bitmap = try tlv.bytes(0x03)
        }
        var wifiSend: Int64 = 0
        if tlv.contains(0x04) {
            wifiSend = try tlv.asLong(0x04)
        }
        return .chunk(fileOffset: fileOffset, chunkLength: chunkLength, bitmap: bitmap, wifiSend: wifiSend)
    }
}

// MARK: - NextChunkSend (command 0x04)
//
// Deliberately not ported here. Upstream's `OTA.NextChunkSend`
// constructor never assigns `this.tlv` at all -- its real wire content
// instead comes from a completely separate method,
// `HuaweiPacket.serializeOTAChunk(fileChunk, offset, unitSize,
// addOffset, bitmap)`, confirmed by reading it directly to be a
// stateful raw-byte framer with its own bitmap-based already-delivered
// -chunk-skipping logic -- a materially different kind of logic from a
// static TLV-payload function, and out of scope for this file's
// architecture, the same reasoning already applied to
// `FileUploadPackets.swift`'s `fileNextChunkSend`.

// MARK: - SizeReport (command 0x05)

/// `OTA.SizeReport.Response` upstream: watch -> phone-only parse-only.
public struct OTASizeReport: Equatable {
    public var size: Int64
    public var current: Int64

    public static func parse(_ tlv: HuaweiTLV) throws -> OTASizeReport {
        var report = OTASizeReport(size: 0, current: 0)
        if tlv.contains(0x01) {
            report.size = try tlv.asLong(0x01)
        }
        if tlv.contains(0x02) {
            report.current = try tlv.asLong(0x02)
        }
        return report
    }
}

// MARK: - UpdateResult (command 0x06)

/// `OTA.UpdateResult.Request` upstream: a bare acknowledgment, no
/// parameters, with an explicitly-initialized empty TLV.
public enum OTAUpdateResultRequest {
    public static let commandId: UInt8 = OTACommand.updateResult.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().serialize()
    }
}

/// Parses `OTA.UpdateResult.Response` -- upstream's own comment,
/// verbatim: "0 fail, 1 -success". Guarded; defaults to `0` (fail) when
/// absent, matching upstream's own Java zero-initialized default.
public enum OTAUpdateResultResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int {
        guard tlv.contains(0x01) else { return 0 }
        return try tlv.asInteger(0x01)
    }
}

// MARK: - DeviceError (command 0x07)

/// `OTA.DeviceError.Response` upstream: watch -> phone-only, response
/// only. Guarded; defaults to `0` when absent.
public enum OTADeviceErrorResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int32 {
        guard tlv.contains(huaweiResultCodeTag) else { return 0 }
        return try tlv.int32(huaweiResultCodeTag)
    }
}

// MARK: - SetStatus (command 0x09)

/// `OTA.SetStatus` upstream -- note this command id (`0x09`) happens to
/// numerically match the OTA *service* id itself; see this project's
/// own `OTACommand` doc comment for why that's coincidence, not a
/// mistake. Tag `0x01` is always the hardcoded value `1` upstream
/// (`new HuaweiTLV().put(0x01, (byte) 0x01)`), not a caller-supplied
/// parameter; `useWifi` (tag `0x02`) is upstream's own boxed, nullable
/// `Byte` parameter, written only when non-nil.
public enum OTASetStatusRequest {
    public static let commandId: UInt8 = OTACommand.setStatus.rawValue

    public static func payload(useWifi: UInt8? = nil) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x01))
        if let useWifi {
            tlv.put(0x02, useWifi)
        }
        return tlv.serialize()
    }
}

// MARK: - SetAutoUpdate (command 0x0C)

/// `OTA.SetAutoUpdate` upstream: a plain on/off toggle.
public enum OTASetAutoUpdateRequest {
    public static let commandId: UInt8 = OTACommand.setAutoUpdate.rawValue

    public static func payload(state: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, state).serialize()
    }
}

/// Parses `OTA.SetAutoUpdate.Response` -- guarded; defaults to `0` when
/// absent.
public enum OTASetAutoUpdateResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int32 {
        guard tlv.contains(huaweiResultCodeTag) else { return 0 }
        return try tlv.int32(huaweiResultCodeTag)
    }
}

// MARK: - NotifyNewVersion (command 0x0E)

/// `OTA.NotifyNewVersion` upstream. Upstream's own two parameter
/// comments, kept verbatim rather than resolved into clearer names,
/// since this project has no further source to resolve them with:
/// `unkn1` -- "1, 2 or 3. If not 1 do not add 0x01 and 0x02 tlv" --
/// and `unkn2` -- "2 or 0. I don't understand meaning of this byte".
/// **The `unkn1` comment describes behavior upstream never actually
/// implements**: all five `.put(...)` calls in the Java constructor
/// happen unconditionally in one chain, with no `if` around tags
/// `0x01`/`0x02` despite what the comment says -- confirmed by reading
/// the constructor directly. Transcribed as shipped (an unconditional
/// write every time), not as the comment describes.
public enum OTANotifyNewVersionRequest {
    public static let commandId: UInt8 = OTACommand.notifyNewVersion.rawValue

    /// - Parameters:
    ///   - timestampSeconds: what upstream computes inline as
    ///     `System.currentTimeMillis() / 1000` at send time, taken here
    ///     as an explicit parameter instead (this project's existing
    ///     convention -- see `NotificationActionRequest.payload` in
    ///     `NotificationsPackets.swift` -- of not reading the clock
    ///     from inside a pure packet-building function).
    public static func payload(
        newSoftwareVersion: String,
        fileSize: Int64,
        unkn1: UInt8,
        unkn2: UInt8,
        timestampSeconds: Int64 = Int64(Date().timeIntervalSince1970)
    ) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, newSoftwareVersion)
            .put(0x02, fileSize)
            .put(0x03, timestampSeconds)
            .put(0x04, unkn1)
            .put(0x05, unkn2)
            .serialize()
    }
}

/// Parses `OTA.NotifyNewVersion.Response` -- guarded; defaults to `0`
/// when absent.
public enum OTANotifyNewVersionResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int32 {
        guard tlv.contains(huaweiResultCodeTag) else { return 0 }
        return try tlv.int32(huaweiResultCodeTag)
    }
}

// MARK: - DeviceRequest (command 0x0F)

/// `OTA.DeviceRequest.Request` upstream. Note this request writes to
/// the generic result-code tag (`0x7F`) despite being phone -> watch,
/// not watch -> phone -- the usual direction `0x7F` appears in
/// throughout this project is as a response's own result/error code;
/// here it's instead a caller-supplied `code` the phone sends outbound.
public enum OTADeviceRequestRequest {
    public static let commandId: UInt8 = OTACommand.deviceRequest.rawValue

    public static func payload(code: Int32) -> [UInt8] {
        HuaweiTLV().put(huaweiResultCodeTag, code).serialize()
    }
}

/// Parses `OTA.DeviceRequest.Response` -- upstream's own field name,
/// `unkn1`, kept as-is (no documented meaning upstream). Guarded;
/// defaults to `0` when absent.
public enum OTADeviceRequestResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> UInt8 {
        guard tlv.contains(0x01) else { return 0 }
        return try tlv.byte(0x01)
    }
}

// MARK: - Progress (command 0x12)

/// `OTA.Progress` upstream: a one-way progress report; upstream itself
/// has no response type for it.
public enum OTAProgressRequest {
    public static let commandId: UInt8 = OTACommand.progress.rawValue

    public static func payload(percent: UInt8, state: UInt8, mode: UInt8) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, percent)
            .put(0x02, state)
            .put(0x03, mode)
            .serialize()
    }
}

// MARK: - GetMode (command 0x13)

/// `OTA.GetMode.Request` upstream bypasses the normal TLV path with an
/// `@Override serialize()` calling `HuaweiPacket.serializeOTAGetMode()`,
/// which hardcodes a fixed 2-byte payload, `{0x01, 0x01}` -- confirmed
/// by reading that method directly. Unlike `NextChunkSend`'s raw-chunk
/// framer above, this one is simple and stateless enough to port
/// directly as a literal rather than leaving unported.
public enum OTAGetModeRequest {
    public static let commandId: UInt8 = OTACommand.getMode.rawValue

    public static func payload() -> [UInt8] {
        [0x01, 0x01]
    }
}

/// Parses `OTA.GetMode.Response` -- defaults to `255` (`(byte) 255`
/// upstream) when the tag is missing, an explicit "unknown mode"
/// sentinel, distinct from this project's more common `0`/absent
/// default seen elsewhere in this same file.
public enum OTAGetModeResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> UInt8 {
        guard tlv.contains(0x01) else { return 0xFF }
        return try tlv.byte(0x01)
    }
}

// MARK: - SetChangeLog (command 0x14)

/// `OTA.SetChangeLog` upstream. Upstream's own comment, verbatim:
/// "TODO: discover how to proper encode changelog -- result = 0 - no
/// changelog data".
public enum OTASetChangeLogRequest {
    public static let commandId: UInt8 = OTACommand.setChangeLog.rawValue

    public static func payload(version: String, result: UInt8) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, version)
            .put(0x02, result)
            .serialize()
    }
}

/// Parses `OTA.SetChangeLog.Response` -- guarded; defaults to `0` when
/// absent.
public enum OTASetChangeLogResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Int32 {
        guard tlv.contains(huaweiResultCodeTag) else { return 0 }
        return try tlv.int32(huaweiResultCodeTag)
    }
}

// MARK: - GetChangeLog (command 0x15)

/// `OTA.GetChangeLog.Request` upstream.
public enum OTAGetChangeLogRequest {
    public static let commandId: UInt8 = OTACommand.getChangeLog.rawValue

    public static func payload(version: String, language: String) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, version)
            .put(0x02, language)
            .serialize()
    }
}

/// Parses `OTA.GetChangeLog.Response` -- upstream's own `result`/`uri`
/// fields carry no `public` modifier (package-private), unlike nearly
/// every other parsed field in this project -- the same visibility
/// quirk already noted for `FileUploadPackets.swift`'s
/// `FileUploadResult.Response.status`.
public struct OTAChangeLog: Equatable {
    public var result: UInt8
    public var uri: String

    public static func parse(_ tlv: HuaweiTLV) throws -> OTAChangeLog {
        var log = OTAChangeLog(result: 0, uri: "")
        if tlv.contains(0x03) {
            log.result = try tlv.byte(0x03)
        }
        if tlv.contains(0x04) {
            log.uri = try tlv.string(0x04)
        }
        return log
    }
}
