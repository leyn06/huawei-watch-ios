// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiEphemerisManager.java`'s own step-order/decision logic for the
// GPS ephemeris/almanac upload dance that rides on top of
// `EphemerisPackets.swift` (service `0x1F`, "does the watch need a
// file, and which one") and `EphemerisFileUploadPackets.swift` (service
// `0x1C`, the actual file transfer). Same spirit as
// `FileUploadSequence.swift`: a pure response -> next-action layer,
// with no I/O of its own.
//
// Unlike plain `FileUpload`'s manager (`AsynchronousResponse
// .handleFileUpload`, a single self-contained dispatcher this project
// already ported in full), Ephemeris's step-order logic lives in a
// much larger, far more host-entangled class,
// `HuaweiEphemerisManager.java` (592 lines): it reads an actual
// `ephemeris.zip` file from the device's external storage, parses a
// JSON config embedded in it (`ephemeris_config.json`), and checks
// real ZIP-entry existence -- all genuine host/filesystem territory,
// out of scope the same way `ContactsP2PPackets.swift`'s contacts
// database and `CalendarP2PPackets.swift`'s live calendar are. What
// this file ports instead is the *decision* logic threaded between
// those I/O calls: given whatever the host already looked up (a parsed
// config entry, a file's bytes, whether a zip entry exists), which
// message(s) to send next and how the per-upload state
// (`RequestInfo`/`UploadParameters` upstream) should change.
//
// Two genuine upstream null-dereference hazards surfaced while tracing
// this line by line -- one confirmed reachable on any single file-read
// failure, the other possible but not confirmed reachable from a real
// watch. Both are documented at the exact function where they live,
// below, and modeled as this project's own `throw` rather than
// silently producing a result upstream's own code never actually
// reaches on that path.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiEphemerisManager.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - State

/// Upstream's `HuaweiEphemerisManager.UploadParameters`: the watch's
/// own proposed transfer parameters from `FileConsultIncomingRequest`,
/// recorded once accepted by `afterFileConsultIncomingRequest` below.
public struct EphemerisUploadParameters: Equatable {
    public var protocolVersion: String?
    public var bitmapEnable: Int8
    public var transferSize: Int16
    public var maxDataSize: Int32
    public var timeOut: Int16
    public var fileType: Int8

    public init(
        protocolVersion: String?,
        bitmapEnable: Int8,
        transferSize: Int16,
        maxDataSize: Int32,
        timeOut: Int16,
        fileType: Int8
    ) {
        self.protocolVersion = protocolVersion
        self.bitmapEnable = bitmapEnable
        self.transferSize = transferSize
        self.maxDataSize = maxDataSize
        self.timeOut = timeOut
        self.fileType = fileType
    }
}

/// Upstream's `HuaweiEphemerisManager.RequestInfo`: per-upload state for
/// one accepted download tag (`tagVersion`/`tagUUID`/`tagFiles`, set
/// once by `afterParameterConsultResponse` below), threaded by the
/// caller through each subsequent step rather than mutated in place the
/// way upstream's own setters on a shared mutable object do.
public struct EphemerisUploadRequest: Equatable {
    public var tagVersion: Int8
    public var tagUUID: String
    public var tagFiles: [String]
    public var currentFileData: [UInt8]?
    public var currentFileName: String?
    public var uploadParameters: EphemerisUploadParameters?
    public var processedFiles: [String]

    public init(
        tagVersion: Int8,
        tagUUID: String,
        tagFiles: [String],
        currentFileData: [UInt8]? = nil,
        currentFileName: String? = nil,
        uploadParameters: EphemerisUploadParameters? = nil,
        processedFiles: [String] = []
    ) {
        self.tagVersion = tagVersion
        self.tagUUID = tagUUID
        self.tagFiles = tagFiles
        self.currentFileData = currentFileData
        self.currentFileName = currentFileName
        self.uploadParameters = uploadParameters
        self.processedFiles = processedFiles
    }

    /// Upstream's `isAllProcessed`: a count match (`processedFiles.size()
    /// == tagFiles.size()`) *and* a set-containment check -- not simply
    /// "every tag file has been processed at least once". Transcribed
    /// exactly, including the edge case this implies: upstream's own
    /// `addProcessedFile` never de-duplicates, so if the same file were
    /// ever recorded twice, `processedFiles.count` would overrun
    /// `tagFiles.count` and this would report `false` forever after,
    /// even once every distinct file has in fact been processed.
    public var isAllProcessed: Bool {
        processedFiles.count == tagFiles.count && Set(tagFiles).isSubset(of: Set(processedFiles))
    }

    /// Upstream's `cleanupUpload`: always clears the per-file fields;
    /// additionally clears the whole request (returns `nil`) when
    /// `force` is `true` *or* `isAllProcessed` is already `true`.
    /// Upstream guards its whole body with `if (currentRequest != null)`
    /// -- modeled here as a method on a non-optional `self`, so the
    /// caller applies it only where there's a request to clean up in
    /// the first place (`request?.cleaningUp(force:)`, an `Optional.map`
    /// rather than a special case inside this type).
    public func cleaningUp(force: Bool) -> EphemerisUploadRequest? {
        var cleared = self
        cleared.currentFileName = nil
        cleared.currentFileData = nil
        cleared.uploadParameters = nil
        return (cleared.isAllProcessed || force) ? nil : cleared
    }
}

/// What the host already looked up in `availableDataConfig` for a given
/// `downloadTag`, i.e. upstream's `conf.get("ver")`/`("uuid")`/
/// `("files")` already extracted from the JSON -- the JSON parsing
/// itself, like reading `ephemeris.zip` at all, is host territory, not
/// re-modeled here.
public struct EphemerisDownloadTagConfig: Equatable {
    public var version: Int8
    public var uuid: String
    public var files: [String]

    public init(version: Int8, uuid: String, files: [String]) {
        self.version = version
        self.uuid = uuid
        self.files = files
    }
}

// MARK: - Actions

/// One outgoing message this manager can decide to send, named after
/// upstream's own `Send...` request/response classes -- one case per
/// class actually constructed somewhere in `HuaweiEphemerisManager
/// .java`, in the same order those classes are first used there.
public enum EphemerisUploadAction: Equatable {
    /// `SendEphemerisOperatorResponse`.
    case operatorResponse(responseCode: Int32)
    /// `SendEphemerisParameterConsultRequest`: a bare request with no
    /// payload of its own (`EphemerisPackets.swift`'s
    /// `ParameterConsultRequest.payload()` takes no arguments).
    case parameterConsultRequest
    /// `SendEphemerisFileStatusRequest`.
    case fileStatusRequest(status: Int8)
    /// `SendEphemerisFileListResponse`.
    case fileListResponse(responseCode: Int32, files: String)
    /// `SendEphemerisFileConsultResponse`.
    case fileConsultResponse(responseCode: Int32)
    /// `SendEphemerisSingleFileInfoResponse`.
    case singleFileInfoResponse(responseCode: Int32, fileSize: Int32, crc: Int16)
    /// `SendEphemerisDataRequestResponse`.
    case dataRequestResponse(responseCode: Int32, filename: String, offset: Int32)
    /// `SendEphemerisFileUploadChunk`.
    case fileUploadChunk(chunk: [UInt8], transferSize: Int16, packetsCount: Int32)
    /// `SendEphemerisFileUploadDoneResponse`.
    case uploadDoneResponse(responseCode: Int32)
}

/// The one error code this manager actually sends on the wire --
/// `100001` -- distinct from the generic `HuaweiResultCode.success`
/// (`100000`) shared across many services. Kept local to this file
/// rather than added to `ResultCode.swift`, since nothing else in this
/// project has confirmed `100001` as a cross-service convention (the
/// way `ResultCode.swift`'s own header is careful to only claim
/// `100000`/`100003` are).
public enum EphemerisUploadError {
    public static let genericFailure: Int32 = 100_001
}

// MARK: - Step functions

public enum EphemerisUploadSequence {
    /// Upstream's `handleOperatorRequest`. Only `operationInfo == 1`
    /// ("new sync request") does anything; `operationInfo == 2` ("send
    /// file download progress") is upstream's own unimplemented `//
    /// TODO` -- "Currently we do not need this code" -- and produces no
    /// action here either, matching upstream exactly rather than adding
    /// a gap of this port's own.
    ///
    /// `configAvailable` stands in for the whole host-side ZIP + JSON +
    /// file-freshness check upstream performs inline (reading
    /// `ephemeris.zip`, extracting `time`/`ephemeris_config.json`, and
    /// rejecting the file if its own recorded time is more than 30
    /// minutes old) -- all genuine filesystem/clock territory, not
    /// modeled here. Upstream silently ignores the request on any
    /// failure in that check (no response sent at all, not even an
    /// error) -- matched here by `resetState: true, actions: []`.
    ///
    /// Upstream clears `currentRequest` unconditionally at the very top
    /// of the `operationInfo == 1` branch, *before* the config check
    /// even runs -- so `resetState` is `true` whenever `operationInfo ==
    /// 1`, success or failure, and the caller should drop any
    /// `EphemerisUploadRequest` it was holding either way.
    public static func afterOperatorRequest(
        operationInfo: Int8,
        configAvailable: Bool
    ) -> (resetState: Bool, actions: [EphemerisUploadAction]) {
        guard operationInfo == 1 else { return (false, []) }
        guard configAvailable else { return (true, []) }
        // Upstream's local `responseCode` is always `100000` on this
        // path (the only other value it ever assigns, `100007`, sits
        // behind a commented-out line) -- so the `if (responseCode ==
        // 100000)` guard around sending `ParameterConsultRequest` is
        // dead code today, not a live branch; both messages are always
        // sent together here.
        return (true, [
            .operatorResponse(responseCode: HuaweiResultCode.success.rawValue),
            .parameterConsultRequest,
        ])
    }

    /// Upstream's `handleParameterConsultResponse`. `consultDeviceTime`
    /// is read by upstream only to log it -- never compared against
    /// anything or stored -- so it isn't threaded through this function
    /// at all.
    ///
    /// `config` stands in for the host's lookup of `availableDataConfig`
    /// under `downloadTag` (`nil` covering every one of upstream's
    /// several "missing" cases it otherwise treats identically: no
    /// `ephemeris.zip` on disk, no config loaded at all, no entry for
    /// this tag, or an empty `uuid`/`files` list inside it -- all folded
    /// into one `nil` here, since upstream's own `catch (Exception e)`
    /// doesn't distinguish between them either, only ever producing the
    /// single status `0x5`). `allFilesExistInZip` stands in for
    /// upstream's own per-file `checkZIPFileExists` loop -- genuine
    /// filesystem I/O, so supplied by the caller as one pre-computed
    /// answer rather than modeled file by file.
    public static func afterParameterConsultResponse(
        downloadVersion: Int8,
        config: EphemerisDownloadTagConfig?,
        allFilesExistInZip: Bool
    ) -> (status: Int8, startedRequest: EphemerisUploadRequest?, action: EphemerisUploadAction) {
        guard
            let config,
            config.version == downloadVersion,
            !config.uuid.isEmpty,
            !config.files.isEmpty,
            allFilesExistInZip
        else {
            return (0x5, nil, .fileStatusRequest(status: 0x5))
        }
        let request = EphemerisUploadRequest(tagVersion: downloadVersion, tagUUID: config.uuid, tagFiles: config.files)
        return (0x3, request, .fileStatusRequest(status: 0x3))
    }

    /// Upstream's `handleFileSendRequest`. Returns `nil` when there's no
    /// request in progress at all (`currentRequest == null` upstream)
    /// -- matching upstream's own bare `return;` with *no* response
    /// sent, not even an error.
    ///
    /// The success sentinel for `FileListResponse` is the literal `0`,
    /// not `HuaweiResultCode.success.rawValue` (`100000`) -- upstream's
    /// own local `responseCode` starts at `0` and is only ever
    /// reassigned to `100001`, never to `100000`. This matches
    /// `EphemerisFileUploadPackets.swift`'s own
    /// `FileListResponse.payload`, which branches on `responseCode !=
    /// 0`, not on the generic success constant.
    public static func afterFileSendRequest(
        fileType: Int8,
        request: EphemerisUploadRequest?
    ) -> (action: EphemerisUploadAction, updatedRequest: EphemerisUploadRequest?)? {
        guard let request else { return nil }

        var files = ""
        switch fileType {
        case 0:
            break // upstream: "TODO: find all files that name contain productId and send"
        case 1:
            switch request.tagVersion {
            case 0:
                break // upstream: another "TODO: implement this type"
            case 1, 2, 3:
                files = request.tagFiles.joined(separator: ";")
            default:
                break // upstream: "Unknown version", logged
            }
        default:
            break // upstream: "Unknown file id", logged
        }

        guard !files.isEmpty else {
            return (.fileListResponse(responseCode: EphemerisUploadError.genericFailure, files: ""), request.cleaningUp(force: true))
        }
        return (.fileListResponse(responseCode: 0, files: files), request)
    }

    /// Upstream's `handleFileConsultIncomingRequest`. Returns `nil` when
    /// `currentRequest == null` upstream -- a bare `return;` with *no*
    /// cleanup call and *no* message, unlike every other "no request in
    /// progress" guard in this file.
    ///
    /// Both the `responseCode != 0` and `transferSize == 0` failure
    /// paths are also silent -- `cleanupUpload(true)` only, no message
    /// at all -- as is the final "unrecognized protocolVersion/fileType
    /// combination" path ("I don't know how to properly process error
    /// in this case. Just cleanup.", upstream's own comment). The only
    /// path that sends anything is the single success case,
    /// `FileConsultResponse(100000)`.
    public static func afterFileConsultIncomingRequest(
        request: EphemerisUploadRequest?,
        responseCode: Int32,
        protocolVersion: String?,
        bitmapEnable: Int8,
        transferSize: Int16,
        maxDataSize: Int32,
        timeOut: Int16,
        fileType: Int8
    ) -> (action: EphemerisUploadAction?, updatedRequest: EphemerisUploadRequest?)? {
        guard var request else { return nil }

        guard responseCode == 0 else {
            return (nil, request.cleaningUp(force: true))
        }
        guard transferSize != 0 else {
            return (nil, request.cleaningUp(force: true))
        }

        request.uploadParameters = EphemerisUploadParameters(
            protocolVersion: protocolVersion,
            bitmapEnable: bitmapEnable,
            transferSize: transferSize,
            maxDataSize: maxDataSize,
            timeOut: timeOut,
            fileType: fileType
        )

        let accepted = (!(protocolVersion?.isEmpty ?? true) && fileType == 0) || fileType == 1
        guard accepted else {
            return (nil, request.cleaningUp(force: true))
        }
        return (.fileConsultResponse(responseCode: HuaweiResultCode.success.rawValue), request)
    }

    /// Upstream's `handleSingleFileIncomingRequest`.
    ///
    /// `fileData` stands in for the host's attempt to read
    /// `tagUUID/filename` out of `ephemeris.zip` -- `nil` covers every
    /// failure upstream's own `catch (Exception e)` folds together (the
    /// zip missing, the entry missing, a zero-length read).
    ///
    /// **A confirmed upstream bug lives on this exact failure path.**
    /// When the read fails, upstream calls `cleanupUpload(true)`
    /// *before* going on, a few lines later, to read
    /// `currentRequest.getUploadParameters().getFileType()` -- with no
    /// further null check in between. `force: true` unconditionally
    /// nulls the whole `currentRequest` field (not just the per-file
    /// sub-fields), so that later dereference throws a
    /// `NullPointerException` in the live app, and the `responseCode =
    /// 100001` / `SendEphemerisSingleFileInfoResponse` call this code
    /// visibly intends to reach on this path is never actually sent:
    /// the method crashes first, silently stalling the upload instead
    /// of gracefully erroring out. This project doesn't produce the
    /// error response upstream's own code never reaches -- it throws
    /// here instead, surfacing the hazard rather than quietly fixing
    /// it.
    public static func afterSingleFileIncomingRequest(
        request: EphemerisUploadRequest?,
        filename: String?,
        fileData: [UInt8]?
    ) throws -> (action: EphemerisUploadAction?, updatedRequest: EphemerisUploadRequest?) {
        guard let request, request.uploadParameters != nil else {
            return (nil, request?.cleaningUp(force: true))
        }

        guard let filename, !filename.isEmpty, request.tagFiles.contains(filename) else {
            return (
                .singleFileInfoResponse(responseCode: EphemerisUploadError.genericFailure, fileSize: 0, crc: 0),
                request.cleaningUp(force: true)
            )
        }

        var updated = request
        updated.processedFiles.append(filename)

        guard let fileData, !fileData.isEmpty else {
            throw TLVParseError(
                "afterSingleFileIncomingRequest: upstream's own cleanupUpload(true) here nulls " +
                "currentRequest entirely, then immediately dereferences " +
                "currentRequest.getUploadParameters() with no null check -- a confirmed upstream " +
                "NullPointerException, not a result this project can produce"
            )
        }
        updated.currentFileData = fileData
        updated.currentFileName = filename

        // Unreachable in practice (the first guard above already
        // confirmed `uploadParameters != nil`, and nothing on this path
        // clears it) -- kept only because `updated.uploadParameters` is
        // still typed as an `Optional`.
        guard let params = updated.uploadParameters else {
            throw TLVParseError("afterSingleFileIncomingRequest: uploadParameters unexpectedly nil after the initial guard")
        }

        var responseCode: Int32 = 0
        var crc: Int16 = 0
        if params.fileType == 0 {
            responseCode = EphemerisUploadError.genericFailure // upstream: "TODO: implement this type"
        } else if params.fileType == 1 {
            crc = Int16(bitPattern: HuaweiCRC16.compute(fileData, initial: 0x0000))
        }
        // Any other `fileType` value: upstream has no `else` branch,
        // `crc` simply stays `0`, which the check below then turns into
        // `responseCode = 100001` anyway.

        var size: Int32 = 0
        if crc == 0 {
            responseCode = EphemerisUploadError.genericFailure
        } else {
            size = Int32(fileData.count)
        }

        return (.singleFileInfoResponse(responseCode: responseCode, fileSize: size, crc: crc), updated)
    }

    /// Upstream's `handleDataRequestIncomingRequest`.
    ///
    /// Three of this handler's five incoming fields -- the watch's own
    /// `responseCode`, `len`, and `bitmap` -- are read into parameters
    /// but never referenced anywhere in the method body; dropped from
    /// this function's signature entirely rather than threaded through
    /// for no effect (the same treatment `consultDeviceTime` got in
    /// `afterParameterConsultResponse` above).
    ///
    /// `deviceMacAddress` stands in for `support.deviceMac`, a host/BLE
    /// identifier this project doesn't generate; the hex-digest
    /// construction itself (`getHexDigest`: strip `:`, SHA-256, uppercase
    /// hex) is ported here via `HuaweiCrypto.sha256`/`.hexdump`, since
    /// it's genuine wire-format content, not host policy.
    ///
    /// **A second possible upstream null-dereference, less certain than
    /// `afterSingleFileIncomingRequest`'s confirmed one:** upstream
    /// calls `currentRequest.getCurrentFileName().equals(fileName)` with
    /// no null check on the receiver. `currentFileName` is only ever
    /// set by `handleSingleFileIncomingRequest`'s success path, so this
    /// would crash if the watch ever sent a `DataRequest` before a
    /// `QuerySingleFileInfo` had completed for *some* file -- whether
    /// that ordering is actually reachable from a real watch isn't
    /// something this project can confirm, so this is flagged as a
    /// possible hazard, not a confirmed one the way the other bug is.
    /// Modeled the same way regardless: this throws rather than
    /// silently treating a `nil` `currentFileName` as a non-match.
    public static func afterDataRequestIncomingRequest(
        request: EphemerisUploadRequest?,
        fileName: String?,
        offset: Int32,
        deviceMacAddress: String
    ) throws -> (dataRequestAction: EphemerisUploadAction, chunkAction: EphemerisUploadAction?, updatedRequest: EphemerisUploadRequest?)? {
        guard let request, let params = request.uploadParameters else {
            return nil // upstream: cleanupUpload(true), bare return, no message
        }
        guard offset != -1, let fileName, !fileName.isEmpty else {
            return nil // same: cleanup(true), no message
        }
        guard let currentFileName = request.currentFileName else {
            throw TLVParseError(
                "afterDataRequestIncomingRequest: upstream's own " +
                "currentRequest.getCurrentFileName().equals(fileName) has no null guard here -- " +
                "a possible (not confirmed reachable) NullPointerException if the watch sends a " +
                "DataRequest before any file has been queried"
            )
        }
        guard currentFileName == fileName else {
            return nil // cleanup(true), no message
        }

        var responseCode = HuaweiResultCode.success.rawValue
        var localFilename = ""
        if params.fileType == 0 {
            responseCode = EphemerisUploadError.genericFailure // upstream: "TODO: implement this type"
        } else if params.fileType == 1 {
            let strippedMac = deviceMacAddress.replacingOccurrences(of: ":", with: "")
            let digest = HuaweiCrypto.hexdump(HuaweiCrypto.sha256(Array(strippedMac.utf8)))
            localFilename = digest + fileName
        } else {
            responseCode = EphemerisUploadError.genericFailure // upstream: "Unsupported type", logged
        }

        let dataRequestAction = EphemerisUploadAction.dataRequestResponse(
            responseCode: responseCode,
            filename: localFilename,
            offset: offset
        )

        guard responseCode == HuaweiResultCode.success.rawValue else {
            return (dataRequestAction, nil, request)
        }
        guard let fileData = request.currentFileData else {
            // `currentFileName`/`currentFileData` are always set together
            // by `afterSingleFileIncomingRequest`'s success path and
            // cleared together by `cleaningUp`, so reaching this with one
            // present and the other absent signals a caller bug, not a
            // wire-format case -- upstream's own
            // `currentRequest.getCurrentFileData().length` would
            // NullPointerException here too.
            throw TLVParseError("afterDataRequestIncomingRequest: currentFileData was nil despite currentFileName matching")
        }

        let dataSize = min(Int32(fileData.count) - offset, params.maxDataSize)
        let packetsCount = Int32((Double(dataSize) / Double(params.transferSize)).rounded(.up))
        let chunk = Array(fileData[Int(offset)..<Int(offset + dataSize)])
        let chunkAction = EphemerisUploadAction.fileUploadChunk(
            chunk: chunk,
            transferSize: params.transferSize,
            packetsCount: packetsCount
        )

        return (dataRequestAction, chunkAction, request)
    }

    /// Upstream's `handleFileUploadResponse`: never sends anything --
    /// only decides whether to abandon the whole upload
    /// (`cleanupUpload(true)`) when the watch's ack code isn't success.
    /// The next chunk, if any, is driven by the watch's own next
    /// `DataRequest`, not from here.
    public static func afterFileUploadResponse(
        request: EphemerisUploadRequest?,
        responseCode: Int32
    ) -> EphemerisUploadRequest? {
        guard responseCode != HuaweiResultCode.success.rawValue else { return request }
        return request?.cleaningUp(force: true)
    }

    /// Upstream's `handleFileDoneRequest`: `uploadResult` (the watch's
    /// own reported result for the file transfer that just finished) is
    /// logged but never branched on -- the ack sent back is
    /// unconditionally `100000`/success regardless of what the watch
    /// reported. Cleans up with `force: false` (not `true`, unlike every
    /// other cleanup call in this file) -- so the whole
    /// `EphemerisUploadRequest` is only dropped once every tag file has
    /// actually been processed; otherwise just the per-file fields are
    /// cleared, leaving the request ready for the next file in the same
    /// batch.
    public static func afterFileDoneRequest(
        request: EphemerisUploadRequest?
    ) -> (action: EphemerisUploadAction, updatedRequest: EphemerisUploadRequest?) {
        (.uploadDoneResponse(responseCode: HuaweiResultCode.success.rawValue), request?.cleaningUp(force: false))
    }
}
