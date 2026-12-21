// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiFileDownloadManager.java`'s own step-order/decision logic on
// top of the wire shapes already ported in `FileDownload0APackets.swift`
// (the older `0x0A` protocol) and `FileDownload2CPackets.swift` (the
// newer `0x2C` protocol, picked per-file-type via a capability query —
// see `FileDownload2CPackets.swift`'s own header). This manager is the
// *download* counterpart to `FileUploadSequence.swift`'s upload dance:
// sleep/RRI/GPS/PDR/sequence/ECG files the watch holds and the phone
// pulls down, queued one after another, each walked through init →
// (old sync only) parameters → (device-initiated only) hash → info →
// a block-request loop → completion, with an old-sync "shortcut" that
// skips straight back to info for a same-filename-list follow-up file.
//
// Every one of the many places upstream calls `reset()` is modeled
// here by a shared `resetThenStartDownload` helper, because `reset()`
// itself unconditionally tail-calls `startDownload()` again — confirmed
// directly from source, and easy to miss on a first read, since nothing
// about the name "reset" suggests it also starts the next download.
// That tail call can itself produce its own event (an empty queue) on
// top of whatever triggered the reset, so — the same reasoning that
// made `MusicSyncSequence.swift` the first port needing more than one
// host event per step — every function below that can reach a reset
// returns a plural `events: [FileDownloadEvent]`, used uniformly across
// every step in this file rather than mixed with singular-event
// functions, to avoid exactly the tuple-shape mismatch
// `WorkoutSyncSequence.swift` hit when two differently-shaped functions
// were tail-called into each other (see RESEARCH.md's write-up of that
// fix).
//
// What stays out of scope: the actual byte buffer a download
// accumulates (`FileRequest.buffer`, a `ByteBuffer`) is caller-owned —
// this project doesn't carry potentially-large binary payloads through
// its own pure state any more than `WorkoutSyncSequence.swift` carries
// a workout's raw samples through its state. `FileDownloadRequest`
// below tracks only `bufferPosition`, a plain running count the caller
// reports back after it appends newly-arrived bytes, the same "caller
// performs the write, tells this layer what happened" division used
// for `WorkoutSyncSequence.swift`'s own database writes. Saving the
// raw file to disk (`saveRawFileData`) and the final
// `FileDownloadCallback.downloadComplete` callback are host file-system
// I/O, likewise out of scope. The SHA-256 hash verification in
// `fileComplete`, by contrast, *is* computed for real here (via
// CryptoKit, already imported elsewhere in this project) rather than
// deferred to a caller, since hashing bytes already in memory is pure
// computation, not I/O — the same reasoning `Crypto.swift` already
// applies throughout.
//
// Also out of scope: `FileDataReceiver`, the always-on listener that
// routes an incoming block response to `handleFileData` and resets a
// timeout timer — Android `Handler`/`Looper` plumbing this project has
// no equivalent of, the same reasoning `OTAUpdateSequence.swift` and
// others already give for not modeling timeout scheduling. What IS
// portable from it is simply "which protocol variant responded, and
// what number/data did it carry" — already fully recoverable from
// `FileDownload0ABlockResponse`/`FileDownload2CBlockResponse`'s own
// already-ported fields, so no separate function is needed for it;
// `afterFileBlockData` below takes those two values directly.
//
// Several confirmed asymmetries, all transcribed rather than
// normalized — see each function's own doc comment for detail:
// `GetFileDownloadInitRequest`'s own response-parse-failure handler is
// the one step in this whole chain that does NOT reset afterward
// (`afterFileDownloadInitParseFailed`); `GetFileBlockRequest` provides
// no response-parse-failure handler at all, unlike every sibling step
// (nothing to port, so nothing is); the old-sync `GetFileDownloadInitRequest`
// only knows how to build a request for `DEBUG`/`SLEEP_STATE`/`GPS`/`RRI`
// (`downloadInitAction`'s own `nil` case for `SLEEP_DATA`/`PDR`/
// `SEQUENCE_DATA`/`ECG_ANALYSIS_DATA`); and `fileComplete`'s hash
// verification can only ever succeed for a device-initiated download,
// since `fileHash` is only ever populated by `getFileHash`, which is
// only ever called on that one path.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiFileDownloadManager.java
//                    service/devices/huawei/requests/GetFileDownloadInitRequest.java
//                    service/devices/huawei/requests/GetFileParametersRequest.java
//                    service/devices/huawei/requests/GetFileHashRequest.java
//                    service/devices/huawei/requests/GetFileInfoRequest.java
//                    service/devices/huawei/requests/GetFileBlockRequest.java
//                    service/devices/huawei/requests/GetFileDownloadCompleteRequest.java
//                    service/devices/huawei/requests/GetFileIncomingAck.java
//     Copyright (C) 2024 Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import CryptoKit

// MARK: - File type

/// Upstream's `HuaweiFileDownloadManager.FileType`. `.unknown` is
/// upstream's own `UNKNOWN // Never for input!` case -- deliberately
/// left out here, the same reasoning `FileDownload2CFileType` already
/// gives for its own matching case, so this type can't be constructed
/// with it by accident.
public enum FileDownloadFileType: Equatable {
    case debug
    case sleepState
    case sleepData
    case rri
    case gps
    case pdr
    case sequenceData
    case ecgAnalysisData

    /// `GetFileDownloadInitRequest.convertFileTypeTo2C`. Every case
    /// maps directly except `.debug`, which has no `0x2C` equivalent at
    /// all (confirmed: upstream's own switch falls through to
    /// `FileDownloadService2C.FileType.UNKNOWN` for it, which
    /// `GetFileDownloadInitRequest.createRequest` then turns into a
    /// thrown `RequestCreationException` before ever reaching the wire)
    /// -- a debug file is never requested via new sync in practice.
    var asFileDownload2CFileType: FileDownload2CFileType? {
        switch self {
        case .debug: return nil
        case .sleepState: return .sleepState
        case .sleepData: return .sleepData
        case .rri: return .rri
        case .gps: return .gps
        case .pdr: return .pdr
        case .sequenceData: return .sequenceData
        case .ecgAnalysisData: return .ecgAnalysisData
        }
    }
}

// MARK: - Request record

/// Upstream's `HuaweiFileDownloadManager.FileRequest`, minus the raw
/// byte buffer and the `FileDownloadCallback` (host concerns, see this
/// file's header). Grouped the same way upstream's own field comments
/// group them: "Inputs" (set once, at construction, by whichever
/// caller decided a file needs downloading -- out of scope the same
/// way "who decides to start a workout sync" is for
/// `WorkoutSyncSequence.swift`) and "Retrieved" (filled in as the
/// download actually progresses).
public struct FileDownloadRequest: Equatable {
    // Inputs
    public var filename: String?
    public var fileType: FileDownloadFileType
    public var newSync: Bool
    public var startTime: Int32
    public var endTime: Int32
    public var dictId: Int32
    public var workoutId: Int16
    public var databaseId: Int64?
    public var initFromDevice: Bool

    // Inputs, incoming-P2P-request only
    public var inFileType: UInt8
    public var srcPackage: String?
    public var dstPackage: String?
    public var srcFingerprint: String?
    public var dstFingerprint: String?

    // Retrieved
    public var fileSize: Int32
    public var maxBlockSize: Int32
    public var timeoutSeconds: Int32
    /// Stands in for upstream's own `buffer.position()` -- see this
    /// file's header on why the buffer itself isn't carried here.
    public var bufferPosition: Int32
    public var startOfBlockOffset: Int32
    public var currentBlockSize: Int32

    // Retrieved, old sync only
    public var filenames: [String]
    /// A Java `byte` upstream (signed, default `-1`) -- kept as `Int8`
    /// rather than a wider type so the mismatch comparison in
    /// `afterFileBlockData` reproduces Java's own int-promotion
    /// semantics exactly rather than Swift's `Int8` wraparound (the two
    /// disagree at the `Int8` boundary values).
    public var lastPacketNumber: Int8

    // Retrieved, new sync only
    public var fileId: UInt8
    public var noEncrypt: Bool
    public var needVerify: Bool
    public var fileHash: [UInt8]?

    public init(
        filename: String? = nil,
        fileType: FileDownloadFileType,
        newSync: Bool,
        startTime: Int32 = 0,
        endTime: Int32 = 0,
        dictId: Int32 = 0,
        workoutId: Int16 = 0,
        databaseId: Int64? = nil,
        initFromDevice: Bool = false,
        inFileType: UInt8 = 0,
        srcPackage: String? = nil,
        dstPackage: String? = nil,
        srcFingerprint: String? = nil,
        dstFingerprint: String? = nil,
        needVerify: Bool = false,
        fileId: UInt8 = 0
    ) {
        self.filename = filename
        self.fileType = fileType
        self.newSync = newSync
        self.startTime = startTime
        self.endTime = endTime
        self.dictId = dictId
        self.workoutId = workoutId
        self.databaseId = databaseId
        self.initFromDevice = initFromDevice
        self.inFileType = inFileType
        self.srcPackage = srcPackage
        self.dstPackage = dstPackage
        self.srcFingerprint = srcFingerprint
        self.dstFingerprint = dstFingerprint
        self.fileSize = 0
        self.maxBlockSize = 0
        self.timeoutSeconds = 0
        self.bufferPosition = 0
        self.startOfBlockOffset = 0
        self.currentBlockSize = 0
        self.filenames = []
        self.lastPacketNumber = -1
        self.fileId = fileId
        self.noEncrypt = false
        self.needVerify = needVerify
        self.fileHash = nil
    }
}

// MARK: - Queue state

/// Upstream's own manager fields: `isBusy`, `fileRequests`,
/// `currentFileRequest`, `needSync`.
public struct FileDownloadState: Equatable {
    public var isBusy: Bool = false
    public var queue: [FileDownloadRequest] = []
    public var current: FileDownloadRequest?
    public var needSync: Bool = false

    public init() {}
}

// MARK: - Outgoing actions

/// Every outgoing request this manager can decide to send, each
/// wrapping an already-ported wire-shape type from
/// `FileDownload0APackets.swift`/`FileDownload2CPackets.swift`.
public enum FileDownloadAction: Equatable {
    case sendIncomingAck(FileDownload2CIncomingInitRequest)
    case sendDownloadInitOldSync(FileDownload0AInitRequest)
    case sendDownloadInitNewSync(FileDownload2CInitRequest)
    case sendFileParameters(FileDownload0AFileParametersRequest)
    case sendFileHash(FileDownload2CRequestHashRequest)
    case sendFileInfoOldSync(FileDownload0AFileInfoRequest)
    case sendFileInfoNewSync(FileDownload2CFileInfoRequest)
    case sendFileBlockOldSync(FileDownload0ARequestBlockRequest)
    case sendFileBlockNewSync(FileDownload2CRequestBlockRequest)
    case sendDownloadCompleteOldSync(FileDownload0ACompleteRequest)
    case sendDownloadCompleteNewSync(FileDownload2CCompleteRequest)
}

// MARK: - Events

/// The distinct "wrong file/wrong id" shapes upstream's own
/// `HuaweiFileDownloadFileMismatchException` collapses into one class
/// with four constructors -- kept as four cases here so a caller
/// inspecting *why* a download failed doesn't have to reconstruct
/// which constructor was used from a formatted message string.
public enum FileDownloadMismatch: Equatable {
    /// New-sync init: the response's filename didn't match the
    /// request's.
    case filename(got: String)
    /// New-sync init: the response's file type didn't match the
    /// request's.
    case fileType
    /// Old-sync init, non-GPS: the response's own filename list didn't
    /// contain the requested filename at all.
    case filenameNotInList(available: [String])
    /// Hash/info/block response: an id (new sync) or packet number (old
    /// sync) that didn't match what was expected.
    case numberOrId(got: Int, newSync: Bool)
}

public enum FileDownloadFailure: Equatable {
    case send
    case requestParse
    case verifyFailed
    case mismatch(FileDownloadMismatch)
    /// `getDownloadParameters`'s own "Unknown download type" branch --
    /// reached only if a caller ever queues a non-DEBUG/SLEEP_STATE/
    /// SLEEP_DATA/GPS/RRI old-sync request this project's own
    /// `downloadInitAction` would already have refused to build an
    /// action for (see that function's own doc comment).
    case unknownFileType
}

public enum FileDownloadEvent: Equatable {
    /// Upstream's `supportProvider.downloadQueueEmpty(needSync)`.
    case queueEmpty(needSync: Bool)
    /// The pure equivalent of upstream calling `fileComplete()`
    /// directly inline (a zero-byte file needs no further data) --
    /// signals the caller to invoke `FileDownloadSequence.fileComplete`
    /// with whatever bytes it has accumulated so far (empty, on this
    /// path) rather than this file computing that call's result itself
    /// and risking a differently-shaped return type from its sibling
    /// branches (the exact trap `WorkoutSyncSequence.swift` hit once
    /// already -- see this file's header).
    case readyToComplete
    /// Upstream's `FileDownloadCallback.downloadComplete` (the actual
    /// file-saving and callback invocation are host I/O, out of scope).
    case downloadComplete
    case downloadException(FileDownloadFailure, request: FileDownloadRequest?)
}

public enum FileDownloadSequence {
    // MARK: - Queueing

    /// Upstream's `addToQueue`. Upstream always calls `startDownload()`
    /// immediately after this, regardless of whether the incoming-ack
    /// send below was needed or succeeded -- callers here must do the
    /// same (call `startDownload` right after, unconditionally).
    public static func addToQueue(
        _ state: FileDownloadState,
        request: FileDownloadRequest,
        needSync: Bool
    ) -> (state: FileDownloadState, incomingAckAction: FileDownload2CIncomingInitRequest?) {
        var state = state
        state.queue.append(request)
        if needSync {
            state.needSync = true
        }
        var incomingAckAction: FileDownload2CIncomingInitRequest?
        if request.initFromDevice {
            let routing: (srcPackage: String, dstPackage: String, srcFingerprint: String, dstFingerprint: String)?
            if let srcPackage = request.srcPackage, let dstPackage = request.dstPackage {
                routing = (srcPackage, dstPackage, request.srcFingerprint ?? "", request.dstFingerprint ?? "")
            } else {
                routing = nil
            }
            incomingAckAction = FileDownload2CIncomingInitRequest(
                filename: request.filename ?? "",
                fileType: request.inFileType,
                fileId: request.fileId,
                fileSize: request.fileSize,
                routing: routing,
                status: 0
            )
        } else {
            incomingAckAction = nil
        }
        return (state, incomingAckAction)
    }

    // MARK: - Shared reset/send-failure/parse-failure handling

    /// Upstream's `reset()`. **Confirmed directly from source and easy
    /// to miss**: `reset()` doesn't just clear state, it unconditionally
    /// tail-calls `startDownload()` again, which can itself produce its
    /// own event (an empty queue) on top of whatever triggered this
    /// reset in the first place -- folded together here into one
    /// `events` array rather than losing one or the other.
    private static func resetThenStartDownload(
        _ state: FileDownloadState,
        priorEvents: [FileDownloadEvent]
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        var state = state
        state.current = nil
        state.isBusy = false
        let (nextState, startEvents, action) = startDownload(state)
        return (nextState, priorEvents + startEvents, action)
    }

    /// Shared by all seven wire-sending steps' identical `catch
    /// (IOException e)` behavior: `downloadException(SendException)`
    /// then `reset()` -- confirmed by reading all seven call sites
    /// directly, not assumed from the first, the same diligence
    /// `WorkoutSyncSequence.swift`'s own `afterSendException` doc
    /// comment describes.
    public static func afterSendFailed(_ state: FileDownloadState) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard let current = state.current else { return (state, [], nil) }
        return resetThenStartDownload(state, priorEvents: [.downloadException(.send, request: current)])
    }

    /// Shared by `getDownloadParameters`/`getFileHash`/`getFileInfo`'s
    /// own `handleException` overrides, all three of which call
    /// `downloadException(RequestException)` then `reset()` --
    /// confirmed identical across all three. **Not** shared by
    /// `GetFileDownloadInitRequest`'s own handler (see
    /// `afterFileDownloadInitParseFailed` below, which does NOT reset)
    /// or `GetFileBlockRequest` (which provides no handler at all, so
    /// there is nothing to port for it).
    public static func afterRequestParseFailed(_ state: FileDownloadState) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard let current = state.current else { return (state, [], nil) }
        return resetThenStartDownload(state, priorEvents: [.downloadException(.requestParse, request: current)])
    }

    /// `GetFileDownloadInitRequest`'s own `handleException`. **A
    /// confirmed asymmetry, not a simplification**: unlike every other
    /// step's own response-parse-failure handler (see
    /// `afterRequestParseFailed` above), this one does NOT call
    /// `reset()` afterward -- read directly from source, where every
    /// sibling handler's body ends with an explicit `reset();` this one
    /// simply lacks. Left as the apparent oversight it looks like,
    /// rather than silently given the reset the rest of this file's
    /// steps get: `state.isBusy` stays `true` and no further download
    /// (even a later `addToQueue`) will ever call `startDownload`'s
    /// busy-guard past `return` again until something external resets
    /// it. Matched here by returning no action at all.
    public static func afterFileDownloadInitParseFailed(_ state: FileDownloadState) -> (state: FileDownloadState, events: [FileDownloadEvent]) {
        guard let current = state.current else { return (state, []) }
        return (state, [.downloadException(.requestParse, request: current)])
    }

    // MARK: - startDownload

    /// Upstream's `startDownload`. Uses the same plural `events` shape
    /// as every other function in this file (rather than the single
    /// `FileDownloadEvent?` its own body would otherwise only ever need
    /// on its own) because its "unknown file type" branch below
    /// tail-calls `resetThenStartDownload`, which can itself recurse
    /// back into this very function and surface a *second* event (an
    /// empty queue) on top of the first -- the exact shape mismatch
    /// `WorkoutSyncSequence.swift` hit once already (see this file's
    /// header) if this function tried to stay singular-shaped while
    /// calling something plural-shaped.
    public static func startDownload(_ state: FileDownloadState) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard !state.isBusy else {
            return (state, [], nil)
        }
        guard !state.queue.isEmpty else {
            var state = state
            let needSync = state.needSync
            state.needSync = false
            return (state, [.queueEmpty(needSync: needSync)], nil)
        }
        var state = state
        state.isBusy = true
        let current = state.queue.removeFirst()
        state.current = current

        if current.initFromDevice {
            let (nextState, action) = getFileHash(state)
            return (nextState, [], action)
        }

        guard let action = downloadInitAction(for: current) else {
            // "Unknown file type" -- upstream throws this from
            // GetFileDownloadInitRequest.createRequest() itself (a
            // RequestCreationException, not this manager's own
            // getDownloadParameters guard, but the same user-visible
            // outcome: nothing is ever sent for this file). Reset
            // immediately rather than attempt a send this project
            // already knows has no wire shape to build.
            return resetThenStartDownload(state, priorEvents: [.downloadException(.unknownFileType, request: current)])
        }
        return (state, [], action)
    }

    /// `GetFileDownloadInitRequest.createRequest`'s own old-sync/new-sync
    /// branch. `nil` for an old-sync request whose file type has no
    /// `0x0A` wire shape at all (`SLEEP_DATA`/`PDR`/`SEQUENCE_DATA`/
    /// `ECG_ANALYSIS_DATA`, confirmed from source: upstream's own
    /// if/else chain only covers `DEBUG`/`SLEEP_STATE`/`GPS`/`RRI`,
    /// falling through to a thrown `RequestCreationException` for
    /// anything else) or a `.debug` request sent new-sync (no `0x2C`
    /// equivalent -- see `FileDownloadFileType.asFileDownload2CFileType`).
    private static func downloadInitAction(for request: FileDownloadRequest) -> FileDownloadAction? {
        if request.newSync {
            guard let fileType2C = request.fileType.asFileDownload2CFileType else { return nil }
            let dictId = request.fileType == .sequenceData ? request.dictId : nil
            return .sendDownloadInitNewSync(FileDownload2CInitRequest(
                filename: request.filename ?? "",
                fileType: fileType2C,
                startTime: request.startTime,
                endTime: request.endTime,
                dictId: dictId
            ))
        }
        switch request.fileType {
        case .debug:
            return .sendDownloadInitOldSync(.debugFiles)
        case .sleepState:
            return .sendDownloadInitOldSync(.sleepFiles(startTime: request.startTime, endTime: request.endTime))
        case .gps:
            return .sendDownloadInitOldSync(.gpsFile(workoutId: request.workoutId))
        case .rri:
            return .sendDownloadInitOldSync(.rriFile(startTime: request.startTime, endTime: request.endTime))
        case .sleepData, .pdr, .sequenceData, .ecgAnalysisData:
            return nil
        }
    }

    // MARK: - getFileHash

    /// Upstream's `getFileHash`. Only ever reached from `startDownload`
    /// when `initFromDevice` is set.
    public static func getFileHash(_ state: FileDownloadState) -> (state: FileDownloadState, action: FileDownloadAction) {
        guard let current = state.current else {
            return (state, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "")))
        }
        guard current.needVerify, current.newSync else {
            return getFileInfo(state)
        }
        return (state, .sendFileHash(FileDownload2CRequestHashRequest(fileId: current.fileId)))
    }

    /// Upstream's `getFileHash`'s own `setFinalizeReq` callback.
    public static func afterFileHash(
        _ state: FileDownloadState,
        response: FileDownload2CRequestHashResponse
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard var current = state.current else { return (state, [], nil) }
        guard current.fileId == response.fileId else {
            return resetThenStartDownload(
                state,
                priorEvents: [.downloadException(.mismatch(.numberOrId(got: Int(response.fileId), newSync: true)), request: current)]
            )
        }
        var state = state
        current.fileHash = response.fileHash
        state.current = current
        let (nextState, action) = getFileInfo(state)
        return (nextState, [], action)
    }

    // MARK: - Download init responses

    /// Upstream's old-sync branch of `startDownload`'s own
    /// `setFinalizeReq` callback.
    public static func afterFileDownloadInitOldSync(
        _ state: FileDownloadState,
        response: FileDownload0AInitResponse
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard var current = state.current else { return (state, [], nil) }
        var state = state

        if current.fileType == .gps {
            guard !response.fileNames.isEmpty else {
                // Upstream: `if (r.filenames.length == 0) { reset();
                // return; }` -- a silent reset, no exception at all.
                return resetThenStartDownload(state, priorEvents: [])
            }
            // Upstream inserts one new request per matching filename at
            // the FRONT of the queue, one at a time -- so the *last*
            // filename processed ends up frontmost, and is the one
            // `fileRequests.remove(0)` pops next. Confirmed directly
            // from source and reproduced literally (not with a single
            // `.reversed()` that would be easy to mis-derive) so this
            // reversed processing order is visible in the code, not
            // just asserted in a comment.
            for filename in response.fileNames where filename.contains("_gps.bin") {
                let gpsRequest = FileDownloadRequest(
                    filename: filename,
                    fileType: .gps,
                    newSync: current.newSync,
                    workoutId: current.workoutId,
                    databaseId: current.databaseId
                )
                state.queue.insert(gpsRequest, at: 0)
            }
            // Upstream pops index 0 unconditionally here, whether or
            // not any "_gps.bin" filename was actually found above --
            // if the queue was otherwise empty too, upstream's own
            // `fileRequests.remove(0)` throws an unchecked
            // IndexOutOfBoundsException. This port has no equivalent to
            // crash into, so it resets instead of reproducing the
            // crash -- a hazard flagged, not a crash copied, the same
            // choice `EphemerisUploadSequence.swift` made for its own
            // null-dereference hazards.
            guard !state.queue.isEmpty else {
                return resetThenStartDownload(state, priorEvents: [])
            }
            current = state.queue.removeFirst()
        } else {
            guard response.fileNames.contains(where: { $0 == current.filename }) else {
                return resetThenStartDownload(
                    state,
                    priorEvents: [.downloadException(.mismatch(.filenameNotInList(available: response.fileNames)), request: current)]
                )
            }
        }

        current.filenames = response.fileNames
        state.current = current
        let (nextState, events, action) = getDownloadParameters(state)
        return (nextState, events, action)
    }

    /// Upstream's new-sync branch of the same callback.
    public static func afterFileDownloadInitNewSync(
        _ state: FileDownloadState,
        response: FileDownload2CInitResponse
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard var current = state.current else { return (state, [], nil) }
        var state = state

        guard current.filename == response.fileName else {
            return resetThenStartDownload(
                state,
                priorEvents: [.downloadException(.mismatch(.filename(got: response.fileName)), request: current)]
            )
        }
        guard let responseFileType = response.fileType, responseFileType == current.fileType.asFileDownload2CFileType else {
            return resetThenStartDownload(
                state,
                priorEvents: [.downloadException(.mismatch(.fileType), request: current)]
            )
        }

        current.fileId = response.fileId
        current.fileSize = response.fileSize
        state.current = current

        guard response.fileSize != 0 else {
            return (state, [.readyToComplete], nil)
        }
        let (nextState, action) = getFileInfo(state)
        return (nextState, [], action)
    }

    // MARK: - getDownloadParameters (old sync only)

    /// Upstream's `getDownloadParameters`.
    public static func getDownloadParameters(_ state: FileDownloadState) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard let current = state.current else { return (state, [], nil) }
        let fileTypeByte: UInt8
        switch current.fileType {
        case .debug: fileTypeByte = 0x00
        case .sleepState, .sleepData: fileTypeByte = 0x01
        case .gps: fileTypeByte = 0x02
        case .rri: fileTypeByte = 0x04
        case .pdr, .sequenceData, .ecgAnalysisData:
            return resetThenStartDownload(state, priorEvents: [.downloadException(.unknownFileType, request: current)])
        }
        return (state, [], .sendFileParameters(FileDownload0AFileParametersRequest(fileType: fileTypeByte)))
    }

    /// Upstream's `getDownloadParameters`'s own `setFinalizeReq` callback.
    public static func afterFileParameters(
        _ state: FileDownloadState,
        response: FileDownload0AFileParametersResponse
    ) -> (state: FileDownloadState, action: FileDownloadAction) {
        guard var current = state.current else {
            return (state, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "")))
        }
        var state = state
        current.maxBlockSize = Int32(response.maxBlockSize)
        current.timeoutSeconds = Int32(response.timeout)
        state.current = current
        return getFileInfo(state)
    }

    // MARK: - getFileInfo

    /// Upstream's `getFileInfo`.
    public static func getFileInfo(_ state: FileDownloadState) -> (state: FileDownloadState, action: FileDownloadAction) {
        guard let current = state.current else {
            return (state, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "")))
        }
        if current.newSync {
            return (state, .sendFileInfoNewSync(FileDownload2CFileInfoRequest(fileId: current.fileId)))
        }
        return (state, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: current.filename ?? "")))
    }

    /// Upstream's old-sync branch of `getFileInfo`'s own callback.
    public static func afterFileInfoOldSync(
        _ state: FileDownloadState,
        response: FileDownload0AFileInfoResponse
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard var current = state.current else { return (state, [], nil) }
        var state = state
        // response.fileLength is nil when the tag is absent -- this
        // project's own FileDownload0AFileInfoResponse models it that
        // way deliberately (see that type's doc comment), but upstream
        // itself just assigns its own sentinel-default-0 `int` field
        // directly with no absence check, so nil folds back into 0
        // here to match upstream's actual assignment, not this
        // project's more precise wire-level model.
        current.fileSize = response.fileLength ?? 0
        state.current = current
        guard current.fileSize != 0 else {
            return (state, [.readyToComplete], nil)
        }
        let (nextState, action) = downloadNextFileBlock(state)
        return (nextState, [], action)
    }

    /// Upstream's new-sync branch of the same callback.
    public static func afterFileInfoNewSync(
        _ state: FileDownloadState,
        response: FileDownload2CFileInfoResponse
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard var current = state.current else { return (state, [], nil) }
        guard current.fileId == response.fileId else {
            return resetThenStartDownload(
                state,
                priorEvents: [.downloadException(.mismatch(.numberOrId(got: Int(response.fileId), newSync: true)), request: current)]
            )
        }
        var state = state
        current.timeoutSeconds = Int32(response.timeout)
        current.maxBlockSize = response.maxBlockSize
        current.noEncrypt = response.noEncrypt
        state.current = current
        let (nextState, action) = downloadNextFileBlock(state)
        return (nextState, [], action)
    }

    // MARK: - Block transfer

    /// Upstream's `downloadNextFileBlock`, minus the timeout
    /// (re)scheduling and `addInProgressRequest` call -- host timer/
    /// listener plumbing, out of scope (see this file's header).
    public static func downloadNextFileBlock(_ state: FileDownloadState) -> (state: FileDownloadState, action: FileDownloadAction) {
        guard var current = state.current else {
            return (state, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "")))
        }
        var state = state
        current.lastPacketNumber = -1
        current.startOfBlockOffset = current.bufferPosition
        current.currentBlockSize = min(current.fileSize - current.bufferPosition, current.maxBlockSize)
        state.current = current

        if current.newSync {
            let dictId = current.fileType == .sequenceData ? current.dictId : nil
            return (state, .sendFileBlockNewSync(FileDownload2CRequestBlockRequest(
                fileId: current.fileId,
                offset: current.bufferPosition,
                size: current.currentBlockSize,
                dictId: dictId,
                noEncrypt: current.noEncrypt
            )))
        }
        return (state, .sendFileBlockOldSync(FileDownload0ARequestBlockRequest(
            fileName: current.filename ?? "",
            offset: current.bufferPosition,
            size: current.currentBlockSize
        )))
    }

    /// Upstream's `handleFileData`. `number` is `FileDownload0ABlockResponse.number`
    /// (old sync) or `FileDownload2CBlockResponse.fileId` (new sync) --
    /// whichever protocol's `BlockResponse` the caller actually
    /// received, confirmed directly from `FileDataReceiver.processResponse`'s
    /// own two branches. `bufferPositionAfterAppending` is the caller's
    /// own report of `buffer.position()` after it appended this
    /// response's data (see this file's header on why the buffer
    /// itself isn't carried in `FileDownloadRequest`).
    public static func afterFileBlockData(
        _ state: FileDownloadState,
        newSync: Bool,
        number: Int8,
        bufferPositionAfterAppending: Int32
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard var current = state.current else { return (state, [], nil) }

        if newSync {
            guard UInt8(bitPattern: number) == current.fileId else {
                return resetThenStartDownload(
                    state,
                    priorEvents: [.downloadException(.mismatch(.numberOrId(got: Int(UInt8(bitPattern: number)), newSync: true)), request: current)]
                )
            }
        } else {
            // Compared as full Ints, not Int8 wraparound: Java promotes
            // both `byte` operands to `int` before `!=`/`-`, so
            // `number - 1` never wraps at the Int8 boundary the way a
            // literal `number &- 1` would in Swift.
            guard Int(current.lastPacketNumber) == Int(number) - 1 else {
                return resetThenStartDownload(
                    state,
                    priorEvents: [.downloadException(.mismatch(.numberOrId(got: Int(number), newSync: false)), request: current)]
                )
            }
            current.lastPacketNumber = number
        }

        var state = state
        current.bufferPosition = bufferPositionAfterAppending
        state.current = current

        if current.bufferPosition >= current.fileSize {
            return (state, [.readyToComplete], nil)
        }
        if current.bufferPosition - current.startOfBlockOffset >= current.maxBlockSize {
            let (nextState, action) = downloadNextFileBlock(state)
            return (nextState, [], action)
        }
        // Else more data for this same block is expected to arrive
        // automatically -- no action.
        return (state, [], nil)
    }

    // MARK: - Completion

    /// Upstream's `fileComplete`, up to (not including) sending the
    /// completion request -- split out so the caller can report a send
    /// failure through the shared `afterSendFailed` above, the same
    /// division every other wire-sending step in this file uses.
    ///
    /// **A confirmed asymmetry, not a limitation of this port**:
    /// `fileHash` is only ever populated by `getFileHash`, which is
    /// only ever called for a device-initiated download
    /// (`startDownload`'s `initFromDevice` branch) -- so for an
    /// ordinary, phone-initiated download with `needVerify` set,
    /// `fileHash` stays `nil` forever and `status` below can only ever
    /// end up `2` (verify-failed), never `1`. Read directly from
    /// source: upstream's own `status = 2` is set unconditionally
    /// first, and only reset to `1` inside the `fileHash != null`
    /// guard.
    public static func fileComplete(
        _ state: FileDownloadState,
        downloadedData: [UInt8]
    ) -> (state: FileDownloadState, status: UInt8, action: FileDownloadAction) {
        guard let current = state.current else {
            return (state, 1, .sendDownloadCompleteOldSync(FileDownload0ACompleteRequest()))
        }
        var status: UInt8 = 1
        if current.needVerify, current.newSync {
            status = 2
            if let fileHash = current.fileHash {
                let verifiedLength = min(downloadedData.count, Int(current.fileSize))
                let sha256 = Array(SHA256.hash(data: Array(downloadedData.prefix(verifiedLength))))
                if sha256 == fileHash {
                    status = 1
                }
            }
        }
        let action: FileDownloadAction = current.newSync
            ? .sendDownloadCompleteNewSync(FileDownload2CCompleteRequest(fileId: current.fileId, status: status))
            : .sendDownloadCompleteOldSync(FileDownload0ACompleteRequest())
        return (state, status, action)
    }

    /// Continues `fileComplete` once the caller reports the completion
    /// request was sent successfully. Upstream's own code right after
    /// `getFileDownloadCompleteRequest.doPerform()` returns normally:
    /// a `status != 1` verify failure resets; otherwise the host saves
    /// the raw file and invokes its own callback (out of scope -- see
    /// this file's header), and an old-sync "shortcut" either begins
    /// the next queued file straight from `getFileInfo` (skipping init
    /// and parameters entirely, reusing this file's own `filenames`/
    /// `maxBlockSize`/`timeoutSeconds`) when it shares the same
    /// filename list, or falls through to an ordinary reset.
    public static func afterFileCompleteSent(
        _ state: FileDownloadState,
        status: UInt8
    ) -> (state: FileDownloadState, events: [FileDownloadEvent], action: FileDownloadAction?) {
        guard let current = state.current else { return (state, [], nil) }

        guard status == 1 else {
            return resetThenStartDownload(state, priorEvents: [.downloadException(.verifyFailed, request: current)])
        }

        var state = state
        if !current.newSync,
            let next = state.queue.first,
            !next.newSync,
            current.filenames.contains(next.filename ?? "")
        {
            var nextRequest = state.queue.removeFirst()
            nextRequest.filenames = current.filenames
            nextRequest.maxBlockSize = current.maxBlockSize
            nextRequest.timeoutSeconds = current.timeoutSeconds
            state.current = nextRequest
            let (nextState, action) = getFileInfo(state)
            return (nextState, [.downloadComplete], action)
        }

        let (nextState, events, action) = resetThenStartDownload(state, priorEvents: [.downloadComplete])
        return (nextState, events, action)
    }
}
