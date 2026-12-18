// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiOTAManager.java`'s own state machine and step-order logic for
// the firmware OTA update dance that rides on top of `OTAPackets.swift`
// (service `0x09`): query/negotiate an update, check the downloaded
// firmware, upload it in chunks, and report the result. Same spirit as
// `FileUploadSequence.swift`/`EphemerisUploadSequence.swift`: a pure
// response -> next-action layer, with no I/O of its own.
//
// Like `HuaweiEphemerisManager.java`, this manager is heavily
// host-entangled: it downloads/unzips a firmware file from a content
// `Uri`, verifies its size/MD5/SHA-256 on a background thread, reads
// its own first 8 bytes to compute a file id, and reads arbitrary byte
// ranges out of it to build upload chunks -- all genuine
// filesystem/threading territory, out of scope the same way
// `ContactsP2PPackets.swift`'s contacts database is. Two pieces of
// that host logic are, however, themselves plain arithmetic over bytes
// the host already read -- not filesystem access -- and are ported
// directly below rather than treated as black boxes:
// `OTAUpdateSequence.calculateFileId` (the file-id checksum-ish
// computation `calculateFwFileId` performs once it already has the
// file's first 8 bytes) and `OTAUpdateSequence.decodeBitmap` (the
// per-bit unpacking `decodeBitmap` performs on an already-read bitmap
// byte array). Everything else -- the download, the hash
// verification, the chunk byte-range read, and the actual chunk-framing
// wire format (`OTA.NextChunkSend`/`serializeOTAChunk`, already flagged
// out of scope in `OTAPackets.swift`'s own header) -- stays out, the
// same way `FileUploadSequence.swift`'s `.sendNextChunk` only says
// *that* a chunk should go out, not how to frame it.
//
// Upstream's own `state` field is a bare, undocumented `int` (`0`-`3`,
// no named constants at all) threaded through half a dozen methods.
// Modeled here as a named `OTAUpdateState` enum for clarity -- it is
// never itself serialized to the wire, so there's no wire-fidelity
// reason to keep it a raw integer the way `tagVersion`/`fileType` are
// kept raw elsewhere in this project.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiOTAManager.java
//                    service/devices/huawei/requests/SendOTA*.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - State

/// Upstream's bare `int state` field (`0`-`3`), named here for clarity.
/// Never itself sent over the wire.
public enum OTAUpdateState: Equatable {
    /// Upstream's `0` -- no update in progress (`cleanup()`'s own reset
    /// value).
    case idle
    /// Upstream's `1` -- set at the very top of `startFwUpdate`, before
    /// any capability check; stays `1` only once `startFwUpdate` and
    /// `handleNotifyNewVersionResponse` both confirm the device
    /// actually supports the update.
    case queryPending
    /// Upstream's `2` -- set once `handleStartQueryResponse` (or
    /// `handleNotifyNewVersionResponse`) decides it's time to download
    /// and verify the firmware file. Also the state `handleDeviceRequest`
    /// reports as device-code `109021`, "downloading".
    case checkingFirmware
    /// Upstream's `3` -- set once `onFwCheckSuccess` confirms the
    /// firmware is good; covers the whole upload side of the dance
    /// (mode query, data-params negotiation, the chunk loop, and the
    /// final result). Also the state `handleDeviceRequest` reports as
    /// device-code `109022`, "uploading".
    case uploading
}

// MARK: - Actions

/// One outgoing message (or host-side trigger) this manager can decide
/// on, named after upstream's own `Send...` request classes -- one case
/// per class actually constructed somewhere in `HuaweiOTAManager.java`,
/// plus two non-wire cases (`beginFirmwareCheck`/`beginFirmwareUpload`)
/// standing in for the asynchronous, host-driven firmware-file work
/// upstream kicks off at the same two points.
public enum OTAUpdateAction: Equatable {
    /// `SendOTANotifyNewVersion`.
    case notifyNewVersion(version: String, fileSize: Int64, unkn1: UInt8, unkn2: UInt8)
    /// `SendOTAStartQuery`.
    case startQuery(version: String, fileId: Int16, operation: UInt8, add: Bool)
    /// `SendOTAProgress`.
    case progress(percent: UInt8, state: UInt8, mode: UInt8)
    /// `SendOTAGetMode`.
    case getMode
    /// `SendOTADataChunkRequestAck`. Upstream's own comment: "NOTE: send
    /// exactly same response back" -- confirmed from source that this
    /// literally re-serializes the *incoming* TLV bytes verbatim
    /// (`OTA.DataChunkRequest.Response` never overrides `serialize()`
    /// or builds its own `this.tlv`; the base `HuaweiPacket.serialize()`
    /// re-emits whatever `this.tlv` already held from parsing). The
    /// fields carried here are exactly what was parsed out of that same
    /// incoming TLV (`OTADataChunkResult.chunk`'s own payload), so a
    /// caller rebuilding the ack from these fields in the same tag
    /// order reproduces the same bytes -- but this project has no
    /// dedicated request-payload builder for it, since nothing other
    /// than this literal echo ever needs one.
    case dataChunkRequestAck(fileOffset: Int64, chunkLength: Int64, bitmap: [UInt8]?, wifiSend: Int64)
    /// `SendOTAFileChunk`. Carries only the inputs to upstream's
    /// `serializeOTAChunk` -- the actual chunk-framing/slicing algorithm
    /// is out of scope, the same way `FileUploadSequence.swift`'s
    /// `.sendNextChunk` and `OTAPackets.swift`'s own un-ported
    /// `NextChunkSend` already are. `bitmap` is `decodeBitmap`'s output
    /// (see that function below), not the raw wire bytes.
    case fileChunk(data: [UInt8], offset: Int64, unitSize: Int, addOffset: Bool, bitmap: [Int]?)
    /// `SendOTAUploadResultAck`.
    case uploadResultAck
    /// `SendOTADataParamsRequest`: a bare request, no payload of its own.
    case requestDataParams
    /// `SendOTASetStatus`. `useWifi` is **not** a manager-level decision
    /// upstream -- it's computed inside `SendOTASetStatus.createRequest`
    /// itself, from a device-capability check this project models as a
    /// caller-supplied flag (see `afterDataParamsResponse` below) rather
    /// than invent a second architectural layer for a one-line check.
    case setStatus(useWifi: UInt8?)
    /// `SendOTADeviceRequestReply`.
    case deviceRequestReply(code: Int32)

    /// Not a wire message. Upstream's `startFWCheck`: download the
    /// firmware from its `Uri`, verify its size/MD5/SHA-256 on a
    /// background thread, and call back into
    /// `afterFirmwareCheckFailed`/`afterFirmwareCheckSucceeded` with the
    /// result -- all genuine filesystem/network/crypto-library work,
    /// out of scope for this pure decision layer.
    case beginFirmwareCheck
    /// Not a wire message. Upstream's `startFWUpload`: read the
    /// firmware file's first 8 bytes to compute a file id
    /// (`calculateFwFileId`, ported below as `calculateFileId` once the
    /// host supplies those bytes), then call back into
    /// `afterFileIdComputed` with the result.
    case beginFirmwareUpload
}

// MARK: - Step functions

public enum OTAUpdateSequence {
    /// Upstream's `startFwUpdate`, minus its own `fwInfo`/`uri`
    /// null-checks (host-level argument validation, not protocol
    /// decision-making -- a caller here is assumed to already have a
    /// real firmware file in hand) and minus `setDeviceBusy()` (Android
    /// UI state).
    ///
    /// Upstream sets `state = 1` unconditionally, before even checking
    /// `supportsOTAUpdate()` -- but the unsupported path immediately
    /// calls `cleanup()`, which resets it to `0`. Net effect, matched
    /// here: `.idle` when unsupported, `.queryPending` otherwise.
    public static func afterStartRequested(
        firmwareVersion: String,
        fileSize: Int64,
        supportsOTAUpdate: Bool,
        supportsOTANotify: Bool
    ) -> (state: OTAUpdateState, action: OTAUpdateAction?) {
        guard supportsOTAUpdate else { return (.idle, nil) }
        if supportsOTANotify {
            return (.queryPending, .notifyNewVersion(version: firmwareVersion, fileSize: fileSize, unkn1: 1, unkn2: 2))
        }
        return (.queryPending, .startQuery(version: firmwareVersion, fileId: 256, operation: 2, add: false))
    }

    /// Upstream's `handleStartQueryResponse`. Its own second parameter,
    /// `batteryThreshold`, is read into a method parameter but never
    /// referenced anywhere in the body -- dropped here entirely, the
    /// same treatment unused parameters got in
    /// `EphemerisUploadSequence.afterDataRequestIncomingRequest`.
    ///
    /// Upstream has no `else` for any `state` other than `1`/`3` -- a
    /// silent no-op, matched here by returning the state unchanged with
    /// no action.
    public static func afterStartQueryResponse(
        state: OTAUpdateState,
        respCode: Int32,
        firmwareVersion: String,
        fileSize: Int64,
        supportsOTANotify: Bool
    ) -> (state: OTAUpdateState, action: OTAUpdateAction?) {
        guard respCode == HuaweiResultCode.success.rawValue else { return (.idle, nil) }
        switch state {
        case .queryPending:
            if supportsOTANotify {
                // Note the different `unkn2` from `afterStartRequested`'s
                // own notify call (`0` here, `2` there) -- confirmed by
                // reading both call sites directly, not assumed to be
                // the same value reused.
                return (.checkingFirmware, .notifyNewVersion(version: firmwareVersion, fileSize: fileSize, unkn1: 1, unkn2: 0))
            }
            return (.checkingFirmware, .beginFirmwareCheck)
        case .uploading:
            return (.uploading, .requestDataParams)
        case .idle, .checkingFirmware:
            return (state, nil)
        }
    }

    /// Upstream's `onFwCheckFail`, minus `setCheckingFailed()` (Android
    /// UI progress callback). Always resets to `.idle`
    /// (`cleanup()` is called unconditionally on this path).
    public static func afterFirmwareCheckFailed(
        downloadProgress: UInt8,
        supportsOTADeviceRequest: Bool
    ) -> (state: OTAUpdateState, action: OTAUpdateAction?) {
        let action: OTAUpdateAction? = supportsOTADeviceRequest
            ? .progress(percent: downloadProgress, state: 2, mode: 0)
            : nil
        return (.idle, action)
    }

    /// Upstream's `onFwCheckSuccess`, minus `setCheckingProgress(100,
    /// false)` (Android UI) and storing `this.fwFile` (host file
    /// handle, not protocol state).
    public static func afterFirmwareCheckSucceeded(
        supportsOTADeviceRequest: Bool
    ) -> (state: OTAUpdateState, action: OTAUpdateAction) {
        (.uploading, supportsOTADeviceRequest ? .getMode : .beginFirmwareUpload)
    }

    /// Upstream's `calculateFwFileId`: given the firmware file's own
    /// first 8 bytes (genuine file I/O, supplied by the caller) compute
    /// the file id upstream sends in the follow-up `StartQuery`.
    ///
    /// `firmwareFileHead` being `nil` stands in for upstream's own
    /// `FileInputStream.read(buf)` returning a negative count -- which
    /// only happens when the stream is already at EOF with nothing left
    /// to read (an empty file) -- matching upstream's own `throw new
    /// Exception("invalid data")` on that path.
    ///
    /// A **nonnegative but short** read (`1`-`7` bytes, a file that
    /// exists but is implausibly tiny) does *not* throw upstream: Java
    /// zero-initializes the 8-byte buffer before the read, and a short
    /// read simply leaves its unread tail at that default `0` --
    /// `ByteBuffer.wrap(buf, 4, 4)` then reads whatever is in bytes
    /// `4..<8`, zeros included, with no error. Reproduced here the same
    /// way: `firmwareFileHead` is zero-padded up to 8 bytes rather than
    /// treated as a second failure case.
    ///
    /// The final `(short)` cast upstream is a narrowing Java cast --
    /// wraps silently on overflow, never traps -- mirrored with
    /// `Int16(truncatingIfNeeded:)`, not a checked/failable conversion.
    public static func calculateFileId(
        firmwareFileHead: [UInt8]?,
        supportsOTASignature: Bool,
        otaSignatureLength: Int
    ) throws -> Int16 {
        guard let firmwareFileHead else {
            throw TLVParseError(
                "calculateFileId: upstream's own calculateFwFileId() throws \"invalid data\" " +
                "when FileInputStream.read(buf) returns a negative count -- the firmware file " +
                "was already empty/at EOF"
            )
        }
        var head = firmwareFileHead
        if head.count < 8 {
            head.append(contentsOf: repeatElement(UInt8(0), count: 8 - head.count))
        } else if head.count > 8 {
            // Impossible from upstream's own fixed 8-byte buffer and a
            // `read` that can never return more bytes than requested --
            // guarded defensively only because this port's input type
            // doesn't itself enforce the 8-byte bound Java's array does.
            head = Array(head.prefix(8))
        }
        // Little-endian Int32 from bytes[4..<8], matching
        // `ByteBuffer.wrap(buf, 4, 4).order(LITTLE_ENDIAN).getInt()`.
        let data = Int32(head[4]) | (Int32(head[5]) << 8) | (Int32(head[6]) << 16) | (Int32(head[7]) << 24)
        let signature: Int32 = supportsOTASignature ? Int32(otaSignatureLength) : 256
        return Int16(truncatingIfNeeded: data &+ signature)
    }

    /// Upstream's `startFWUpload`'s own message-sending tail, once
    /// `calculateFileId` above has already produced `fileId`.
    public static func afterFileIdComputed(firmwareVersion: String, fileId: Int16) -> OTAUpdateAction {
        .startQuery(version: firmwareVersion, fileId: fileId, operation: 0, add: true)
    }

    /// Upstream's `decodeBitmap`: unpacks a bitmap byte array into one
    /// `0`/`1` entry per bit, least-significant bit first within each
    /// byte -- matching `(c >> i) & 1` for `i` in `0..<8`. Upstream's
    /// `c` is a signed Java `byte` promoted to `int` before the shift
    /// (an arithmetic, sign-extending shift for a negative `c`); this
    /// is confirmed equivalent to a zero-extending shift on an unsigned
    /// `UInt8` for this specific expression -- masking with `& 1`
    /// after the shift discards every sign-extended bit except the one
    /// genuinely being extracted, for every `i` in range, so the choice
    /// of signed vs. unsigned byte representation cannot change the
    /// result. Returns `nil` exactly when upstream does: a `nil` or
    /// empty input (not simply "every bit is zero", which still
    /// produces a non-nil array of zeros).
    public static func decodeBitmap(_ bitmap: [UInt8]?) -> [Int]? {
        guard let bitmap, !bitmap.isEmpty else { return nil }
        var result: [Int] = []
        result.reserveCapacity(bitmap.count * 8)
        for byte in bitmap {
            for i in 0..<8 {
                result.append(Int((byte >> i) & 1))
            }
        }
        return result
    }

    /// Upstream's `handleDataChunkRequest`.
    ///
    /// **The one error path in this entire manager that does *not*
    /// call `cleanup()`**: when the incoming message itself carries an
    /// error code (`OTADataChunkResult.error`), upstream only logs and
    /// returns -- no cleanup, no response, the in-progress upload state
    /// left untouched. Every other failure branch below (`currentUploadInfo
    /// == nil`, `wifiSend > 0`, no file data) does call `cleanup()`.
    /// This asymmetry is confirmed directly from source, not assumed
    /// from the surrounding branches' shape, and transcribed as found
    /// rather than normalized to "always clean up on any error."
    ///
    /// `currentUploadInfo` being `nil` stands in for upstream's own
    /// `this.currentUploadInfo == null` guard. `chunkData` stands in
    /// for `getFileChunk(offset, length)` -- genuine file-range I/O,
    /// `nil` covering both "no file open" and a read error, the same
    /// way upstream's own `null` return from `getFileChunk` does.
    public static func afterDataChunkRequest(
        result: OTADataChunkResult,
        currentUploadInfo: OTAUploadInfo?,
        chunkData: [UInt8]?
    ) -> (resetState: Bool, ackAction: OTAUpdateAction?, chunkAction: OTAUpdateAction?) {
        guard case let .chunk(fileOffset, chunkLength, bitmap, wifiSend) = result else {
            return (false, nil, nil)
        }
        guard let currentUploadInfo else {
            return (true, nil, nil)
        }
        let ack: OTAUpdateAction? = currentUploadInfo.ack
            ? .dataChunkRequestAck(fileOffset: fileOffset, chunkLength: chunkLength, bitmap: bitmap, wifiSend: wifiSend)
            : nil
        guard wifiSend <= 0 else {
            // Upstream: "Device reports that firmware send by WIFI. But
            // it is not possible as not supported." No chunk follows;
            // the ack above, if any, is all that's already been sent.
            return (true, ack, nil)
        }
        guard let chunkData else {
            return (true, ack, nil)
        }
        let chunk = OTAUpdateAction.fileChunk(
            data: chunkData,
            offset: fileOffset,
            unitSize: currentUploadInfo.maxUnitSize,
            addOffset: currentUploadInfo.offset,
            bitmap: decodeBitmap(bitmap)
        )
        return (false, ack, chunk)
    }

    /// Upstream's `handleUploadResult`, minus `setUploadComplete()`/
    /// `setUploadFailed()` (Android UI progress callbacks). Upstream's
    /// own comment, verbatim: "0 - fail, 1 - success" -- any other
    /// value sends no ack at all, but still unconditionally cleans up.
    public static func afterUploadResult(resultCode: Int) -> (state: OTAUpdateState, action: OTAUpdateAction?) {
        let action: OTAUpdateAction? = (resultCode == 0 || resultCode == 1) ? .uploadResultAck : nil
        return (.idle, action)
    }

    /// Upstream's `handleDeviceError`, minus `setUploadFailed()`
    /// (Android UI). Never sends anything -- only decides whether to
    /// abandon the whole update.
    public static func afterDeviceError(errorCode: Int32) -> Bool {
        errorCode != HuaweiResultCode.success.rawValue
    }

    /// Upstream's `handleNotifyNewVersionResponse`. As with
    /// `afterStartQueryResponse` above, states other than `1`/`2` are a
    /// silent no-op upstream, matched the same way.
    public static func afterNotifyNewVersionResponse(
        state: OTAUpdateState,
        respCode: Int32,
        firmwareVersion: String,
        supportsOTAUpdate: Bool
    ) -> (state: OTAUpdateState, action: OTAUpdateAction?) {
        guard respCode == HuaweiResultCode.success.rawValue else { return (.idle, nil) }
        switch state {
        case .queryPending:
            guard supportsOTAUpdate else {
                // Upstream: logs "OTA not supported" and simply returns
                // -- no cleanup, no message; state is left exactly as
                // it was.
                return (.queryPending, nil)
            }
            return (.queryPending, .startQuery(version: firmwareVersion, fileId: 256, operation: 2, add: false))
        case .checkingFirmware:
            return (.checkingFirmware, .beginFirmwareCheck)
        case .idle, .uploading:
            return (state, nil)
        }
    }

    /// Upstream's `handleGetModeResponse`. Its own `mode` parameter is
    /// logged but never used in any decision -- `startFWUpload()` is
    /// called unconditionally regardless of what `mode` the watch
    /// reported. Dropped from this function's signature entirely, the
    /// same treatment `batteryThreshold` got above.
    public static func afterGetModeResponse() -> OTAUpdateAction {
        .beginFirmwareUpload
    }

    /// Upstream's `handleDataParamsResponse`, minus the logging.
    ///
    /// `useWifi` is not actually decided in `HuaweiOTAManager` at all --
    /// reading `SendOTASetStatus.createRequest()` directly shows it's
    /// computed there, from `supportsWiFiDirect()`: `0` ("do not use
    /// wifi") when the device supports WiFi Direct, `nil` (omit the
    /// field entirely) otherwise. Folded into this step rather than
    /// modeled as a separate function, since nothing else in this
    /// manager ever calls `SendOTASetStatus`.
    public static func afterDataParamsResponse(
        info: OTAUploadInfo,
        supportsWiFiDirect: Bool
    ) -> (uploadInfo: OTAUploadInfo, action: OTAUpdateAction) {
        (info, .setStatus(useWifi: supportsWiFiDirect ? 0 : nil))
    }

    /// Upstream's `handleDeviceRequest`. Its own `unkn1` parameter is
    /// never referenced in the body at all -- dropped here, the same
    /// treatment as `batteryThreshold`/`mode` above. Maps the manager's
    /// *current* state to one of three fixed codes; any state other
    /// than `.checkingFirmware`/`.uploading` (i.e. `.idle`/
    /// `.queryPending`) reports plain success.
    public static func afterDeviceRequest(state: OTAUpdateState) -> OTAUpdateAction {
        let code: Int32
        switch state {
        case .checkingFirmware:
            code = 109_021 // upstream's own comment: "downloading"
        case .uploading:
            code = 109_022 // upstream's own comment: "uploading"
        case .idle, .queryPending:
            code = HuaweiResultCode.success.rawValue
        }
        return .deviceRequestReply(code: code)
    }
}
