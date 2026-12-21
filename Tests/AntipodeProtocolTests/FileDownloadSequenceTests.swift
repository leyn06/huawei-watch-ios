// Antipode — an independent iOS client for Huawei wearables
//
// Tests for `FileDownloadSequence.swift`, verifying each pure function
// against `HuaweiFileDownloadManager.java`'s own behavior: the shared
// reset/send-failure/parse-failure helpers (including the one
// confirmed non-resetting handler), the uniform plural `events` shape
// and its recursive reset-cascade behavior, the GPS multi-file
// reversed-insertion-order quirk and its empty-queue hazard guard, the
// old-sync/new-sync init and info branches (including every documented
// mismatch and fidelity asymmetry), the Java-int-promotion-faithful
// old-sync packet-number comparison, and the real SHA-256 verification
// in `fileComplete` (including the device-initiated-only-success
// asymmetry and the old-sync same-filename-list completion shortcut).
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
import CryptoKit
@testable import AntipodeProtocol

final class FileDownloadSequenceTests: XCTestCase {

    // MARK: - addToQueue

    func testAddToQueuePlainRequestProducesNoIncomingAck() {
        let state = FileDownloadState()
        let request = FileDownloadRequest(fileType: .sleepState, newSync: true)
        let (nextState, incomingAck) = FileDownloadSequence.addToQueue(state, request: request, needSync: false)
        XCTAssertNil(incomingAck)
        XCTAssertEqual(nextState.queue, [request])
        XCTAssertFalse(nextState.needSync)
    }

    func testAddToQueueNeedSyncTrueSetsStateNeedSync() {
        let state = FileDownloadState()
        let request = FileDownloadRequest(fileType: .rri, newSync: false)
        let (nextState, _) = FileDownloadSequence.addToQueue(state, request: request, needSync: true)
        XCTAssertTrue(nextState.needSync)
    }

    func testAddToQueueDeviceInitiatedWithFullRoutingBuildsIncomingAck() {
        let state = FileDownloadState()
        let request = FileDownloadRequest(
            filename: "incoming.bin",
            fileType: .sleepData,
            newSync: true,
            initFromDevice: true,
            inFileType: 0x0F,
            srcPackage: "com.watch.app",
            dstPackage: "com.phone.app",
            srcFingerprint: "src-fp",
            dstFingerprint: "dst-fp",
            fileId: 9
        )
        var request2 = request
        request2.fileSize = 2048
        let (_, incomingAck) = FileDownloadSequence.addToQueue(state, request: request2, needSync: false)
        XCTAssertEqual(
            incomingAck,
            FileDownload2CIncomingInitRequest(
                filename: "incoming.bin",
                fileType: 0x0F,
                fileId: 9,
                fileSize: 2048,
                routing: ("com.watch.app", "com.phone.app", "src-fp", "dst-fp"),
                status: 0
            )
        )
    }

    func testAddToQueueDeviceInitiatedWithOnlyOnePackageOmitsRoutingButStillAcks() {
        // Upstream's own guard is `srcPackage != null && dstPackage !=
        // null` -- only one present omits the whole routing group, but
        // the incoming-ack action itself is still built (it isn't
        // gated on routing at all, only on `initFromDevice`).
        let state = FileDownloadState()
        let request = FileDownloadRequest(
            filename: "incoming.bin",
            fileType: .sleepData,
            newSync: true,
            initFromDevice: true,
            srcPackage: "com.watch.app",
            dstPackage: nil
        )
        let (_, incomingAck) = FileDownloadSequence.addToQueue(state, request: request, needSync: false)
        XCTAssertNotNil(incomingAck)
        XCTAssertNil(incomingAck?.routing)
    }

    // MARK: - startDownload: busy guard / empty queue

    func testStartDownloadBusyGuardReturnsNoEventsNoAction() {
        var state = FileDownloadState()
        state.isBusy = true
        let (nextState, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(nextState, state)
        XCTAssertEqual(events, [])
        XCTAssertNil(action)
    }

    func testStartDownloadEmptyQueueProducesQueueEmptyEventAndResetsNeedSync() {
        var state = FileDownloadState()
        state.needSync = true
        let (nextState, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(events, [.queueEmpty(needSync: true)])
        XCTAssertNil(action)
        XCTAssertFalse(nextState.needSync)
    }

    // MARK: - startDownload: device-initiated tail call into getFileHash

    func testStartDownloadDeviceInitiatedWithoutVerificationSkipsHashGoesToInfo() {
        var state = FileDownloadState()
        let request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false, initFromDevice: true)
        state.queue = [request]
        let (_, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "f.bin")))
    }

    func testStartDownloadDeviceInitiatedWithVerificationRequestsHash() {
        var state = FileDownloadState()
        let request = FileDownloadRequest(
            filename: "f.bin", fileType: .sleepData, newSync: true,
            initFromDevice: true, needVerify: true, fileId: 3
        )
        state.queue = [request]
        let (_, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .sendFileHash(FileDownload2CRequestHashRequest(fileId: 3)))
    }

    // MARK: - startDownload: normal init actions (downloadInitAction)

    func testStartDownloadOldSyncDebugFiles() {
        var state = FileDownloadState()
        state.queue = [FileDownloadRequest(fileType: .debug, newSync: false)]
        let (_, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .sendDownloadInitOldSync(.debugFiles))
    }

    func testStartDownloadOldSyncSleepStateIncludesTimes() {
        var state = FileDownloadState()
        state.queue = [FileDownloadRequest(fileType: .sleepState, newSync: false, startTime: 10, endTime: 20)]
        let (_, _, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(action, .sendDownloadInitOldSync(.sleepFiles(startTime: 10, endTime: 20)))
    }

    func testStartDownloadOldSyncGpsIncludesWorkoutId() {
        var state = FileDownloadState()
        state.queue = [FileDownloadRequest(fileType: .gps, newSync: false, workoutId: 77)]
        let (_, _, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(action, .sendDownloadInitOldSync(.gpsFile(workoutId: 77)))
    }

    func testStartDownloadOldSyncRriIncludesTimes() {
        var state = FileDownloadState()
        state.queue = [FileDownloadRequest(fileType: .rri, newSync: false, startTime: 5, endTime: 6)]
        let (_, _, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(action, .sendDownloadInitOldSync(.rriFile(startTime: 5, endTime: 6)))
    }

    func testStartDownloadNewSyncIncludesDictIdOnlyForSequenceDataWhenPositive() {
        var state = FileDownloadState()
        state.queue = [FileDownloadRequest(filename: "s.bin", fileType: .sequenceData, newSync: true, dictId: 42)]
        let (_, _, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(
            action,
            .sendDownloadInitNewSync(FileDownload2CInitRequest(filename: "s.bin", fileType: .sequenceData, startTime: 0, endTime: 0, dictId: 42))
        )
    }

    func testStartDownloadNewSyncOmitsDictIdForNonSequenceData() {
        var state = FileDownloadState()
        state.queue = [FileDownloadRequest(filename: "g.bin", fileType: .gps, newSync: true, dictId: 42)]
        let (_, _, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(
            action,
            .sendDownloadInitNewSync(FileDownload2CInitRequest(filename: "g.bin", fileType: .gps, startTime: 0, endTime: 0, dictId: nil))
        )
    }

    // MARK: - startDownload: unsupported-file-type gaps

    func testStartDownloadOldSyncUnsupportedTypeResetsWithUnknownFileTypeException() {
        // `.sleepData`/`.pdr`/`.sequenceData`/`.ecgAnalysisData` have no
        // `0x0A` wire shape at all -- confirmed old-sync gap.
        var state = FileDownloadState()
        let request = FileDownloadRequest(fileType: .sleepData, newSync: false)
        state.queue = [request]
        let (nextState, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(events, [.downloadException(.unknownFileType, request: request), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
        XCTAssertNil(nextState.current)
        XCTAssertFalse(nextState.isBusy)
    }

    func testStartDownloadNewSyncDebugIsAlsoUnsupported() {
        // `.debug` has no `0x2C` equivalent -- the mirror-image gap on
        // the new-sync side.
        var state = FileDownloadState()
        let request = FileDownloadRequest(fileType: .debug, newSync: true)
        state.queue = [request]
        let (_, events, action) = FileDownloadSequence.startDownload(state)
        XCTAssertEqual(events, [.downloadException(.unknownFileType, request: request), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    // MARK: - Recursive reset cascade: the core design point of this file

    func testDoubleResetCascadeAcrossTwoQueuedUnsupportedFilesProducesThreeEvents() {
        // Demonstrates the exact reasoning in this file's own header:
        // `reset()` unconditionally tail-calls `startDownload()` again,
        // which can itself hit a SECOND unsupported-file-type reset,
        // cascading into a THIRD event (the eventual queueEmpty) -- all
        // folded into one flat `events` array by the uniform plural
        // shape used throughout this file.
        let itemA = FileDownloadRequest(filename: "a.bin", fileType: .sleepState, newSync: false)
        let itemB = FileDownloadRequest(fileType: .pdr, newSync: false) // also unsupported old-sync
        var state = FileDownloadState()
        state.isBusy = true
        state.current = itemA
        state.queue = [itemB]

        // Trigger itemA's own reset via a non-GPS filename-not-in-list
        // mismatch, which itself cascades into itemB's unsupported-type
        // reset, which itself cascades into the final empty-queue event.
        let response = try! FileDownload0AInitResponse(tlv: HuaweiTLV().put(0x01, "other.bin"))
        let (nextState, events, action) = FileDownloadSequence.afterFileDownloadInitOldSync(state, response: response)

        XCTAssertEqual(events, [
            .downloadException(.mismatch(.filenameNotInList(available: ["other.bin"])), request: itemA),
            .downloadException(.unknownFileType, request: itemB),
            .queueEmpty(needSync: false),
        ])
        XCTAssertNil(action)
        XCTAssertNil(nextState.current)
        XCTAssertFalse(nextState.isBusy)
        XCTAssertTrue(nextState.queue.isEmpty)
    }

    // MARK: - afterSendFailed / afterRequestParseFailed / afterFileDownloadInitParseFailed

    func testAfterSendFailedResetsAndCascadesIntoNextQueuedDownload() {
        let current = FileDownloadRequest(fileType: .debug, newSync: false)
        let next = FileDownloadRequest(fileType: .rri, newSync: false, startTime: 1, endTime: 2)
        var state = FileDownloadState()
        state.isBusy = true
        state.current = current
        state.queue = [next]
        let (nextState, events, action) = FileDownloadSequence.afterSendFailed(state)
        XCTAssertEqual(events, [.downloadException(.send, request: current)])
        XCTAssertEqual(action, .sendDownloadInitOldSync(.rriFile(startTime: 1, endTime: 2)))
        XCTAssertEqual(nextState.current, next)
    }

    func testAfterRequestParseFailedResetsIntoEmptyQueue() {
        let current = FileDownloadRequest(fileType: .debug, newSync: false)
        var state = FileDownloadState()
        state.isBusy = true
        state.current = current
        let (_, events, action) = FileDownloadSequence.afterRequestParseFailed(state)
        XCTAssertEqual(events, [.downloadException(.requestParse, request: current), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileDownloadInitParseFailedDoesNotReset() {
        // The one confirmed non-resetting handler in this whole chain:
        // no cascade into startDownload, isBusy stays exactly as it was.
        let current = FileDownloadRequest(fileType: .debug, newSync: false)
        var state = FileDownloadState()
        state.isBusy = true
        state.current = current
        let (nextState, events) = FileDownloadSequence.afterFileDownloadInitParseFailed(state)
        XCTAssertEqual(events, [.downloadException(.requestParse, request: current)])
        XCTAssertEqual(nextState, state)
        XCTAssertTrue(nextState.isBusy)
        XCTAssertNotNil(nextState.current)
    }

    // MARK: - getFileHash

    func testGetFileHashSkipsToFileInfoWhenNotNewSyncVerified() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false, needVerify: true)
        let (_, action) = FileDownloadSequence.getFileHash(state)
        XCTAssertEqual(action, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "f.bin")))
    }

    func testGetFileHashRequestsHashWhenNewSyncAndVerifyNeeded() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .sleepData, newSync: true, needVerify: true, fileId: 11)
        let (_, action) = FileDownloadSequence.getFileHash(state)
        XCTAssertEqual(action, .sendFileHash(FileDownload2CRequestHashRequest(fileId: 11)))
    }

    // MARK: - afterFileHash

    func testAfterFileHashMismatchResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 11)
        state.current = current
        let response = try! FileDownload2CRequestHashResponse(tlv: HuaweiTLV().put(0x01, UInt8(99)).put(0x03, [0xAA]))
        let (_, events, action) = FileDownloadSequence.afterFileHash(state, response: response)
        XCTAssertEqual(events, [.downloadException(.mismatch(.numberOrId(got: 99, newSync: true)), request: current), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileHashMatchStoresHashAndMovesToFileInfo() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 11)
        let response = try! FileDownload2CRequestHashResponse(tlv: HuaweiTLV().put(0x01, UInt8(11)).put(0x03, [0xAA, 0xBB]))
        let (nextState, events, action) = FileDownloadSequence.afterFileHash(state, response: response)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .sendFileInfoNewSync(FileDownload2CFileInfoRequest(fileId: 11)))
        XCTAssertEqual(nextState.current?.fileHash, [0xAA, 0xBB])
    }

    // MARK: - afterFileDownloadInitOldSync: GPS branch

    func testAfterFileDownloadInitOldSyncGpsEmptyFilenamesResetsSilentlyNoException() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .gps, newSync: false, workoutId: 1)
        let response = try! FileDownload0AInitResponse(tlv: HuaweiTLV().put(0x01, ""))
        let (_, events, action) = FileDownloadSequence.afterFileDownloadInitOldSync(state, response: response)
        // Upstream: silent reset, no exception event at all -- just
        // whatever startDownload's own empty-queue path produces.
        XCTAssertEqual(events, [.queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileDownloadInitOldSyncGpsReversedInsertionOrderPicksLastMatchFirst() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .gps, newSync: false, workoutId: 1)
        let response = try! FileDownload0AInitResponse(
            tlv: HuaweiTLV().put(0x01, "a_gps.bin;b_gps.bin;c.bin")
        )
        let (nextState, events, action) = FileDownloadSequence.afterFileDownloadInitOldSync(state, response: response)
        XCTAssertEqual(events, [])
        // Each matching name is inserted at the front one at a time, so
        // the LAST one processed ("b_gps.bin") ends up frontmost and is
        // popped as the new current -- not "a_gps.bin".
        XCTAssertEqual(nextState.current?.filename, "b_gps.bin")
        XCTAssertEqual(nextState.current?.fileType, .gps)
        XCTAssertEqual(nextState.queue.first?.filename, "a_gps.bin")
        // getDownloadParameters was reached for the new current (.gps -> 0x02).
        XCTAssertEqual(action, .sendFileParameters(FileDownload0AFileParametersRequest(fileType: 0x02)))
    }

    func testAfterFileDownloadInitOldSyncGpsNoMatchesAndEmptyQueueGuardsAgainstCrash() {
        // Upstream's own `fileRequests.remove(0)` would throw an
        // unchecked IndexOutOfBoundsException here (no GPS match AND
        // nothing else queued) -- this port resets instead of
        // reproducing the crash.
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .gps, newSync: false, workoutId: 1)
        let response = try! FileDownload0AInitResponse(tlv: HuaweiTLV().put(0x01, "not_a_match.bin"))
        let (nextState, events, action) = FileDownloadSequence.afterFileDownloadInitOldSync(state, response: response)
        XCTAssertEqual(events, [.queueEmpty(needSync: false)])
        XCTAssertNil(action)
        XCTAssertNil(nextState.current)
    }

    // MARK: - afterFileDownloadInitOldSync: non-GPS branch

    func testAfterFileDownloadInitOldSyncNonGpsMismatchResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(filename: "wanted.bin", fileType: .sleepState, newSync: false)
        state.current = current
        let response = try! FileDownload0AInitResponse(tlv: HuaweiTLV().put(0x01, "other1.bin;other2.bin"))
        let (_, events, action) = FileDownloadSequence.afterFileDownloadInitOldSync(state, response: response)
        XCTAssertEqual(events, [
            .downloadException(.mismatch(.filenameNotInList(available: ["other1.bin", "other2.bin"])), request: current),
            .queueEmpty(needSync: false),
        ])
        XCTAssertNil(action)
    }

    func testAfterFileDownloadInitOldSyncNonGpsSuccessMovesToDownloadParameters() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "wanted.bin", fileType: .sleepState, newSync: false)
        let response = try! FileDownload0AInitResponse(tlv: HuaweiTLV().put(0x01, "wanted.bin"))
        let (nextState, events, action) = FileDownloadSequence.afterFileDownloadInitOldSync(state, response: response)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .sendFileParameters(FileDownload0AFileParametersRequest(fileType: 0x01)))
        XCTAssertEqual(nextState.current?.filenames, ["wanted.bin"])
    }

    // MARK: - afterFileDownloadInitNewSync

    func testAfterFileDownloadInitNewSyncFilenameMismatchResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(filename: "expected.bin", fileType: .sleepData, newSync: true)
        state.current = current
        let response = try! FileDownload2CInitResponse(tlv: HuaweiTLV()
            .put(0x01, "other.bin")
            .put(0x02, FileDownload2CFileType.sleepData.rawValue)
            .put(0x03, UInt8(1))
            .put(0x04, Int32(10)))
        let (_, events, action) = FileDownloadSequence.afterFileDownloadInitNewSync(state, response: response)
        XCTAssertEqual(events, [
            .downloadException(.mismatch(.filename(got: "other.bin")), request: current),
            .queueEmpty(needSync: false),
        ])
        XCTAssertNil(action)
    }

    func testAfterFileDownloadInitNewSyncFileTypeMismatchResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(filename: "f.bin", fileType: .sleepData, newSync: true)
        state.current = current
        let response = try! FileDownload2CInitResponse(tlv: HuaweiTLV()
            .put(0x01, "f.bin")
            .put(0x02, FileDownload2CFileType.rri.rawValue)
            .put(0x03, UInt8(1))
            .put(0x04, Int32(10)))
        let (_, events, action) = FileDownloadSequence.afterFileDownloadInitNewSync(state, response: response)
        XCTAssertEqual(events, [
            .downloadException(.mismatch(.fileType), request: current),
            .queueEmpty(needSync: false),
        ])
        XCTAssertNil(action)
    }

    func testAfterFileDownloadInitNewSyncUnrecognizedFileTypeByteIsAlsoAMismatch() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepData, newSync: true)
        let response = try! FileDownload2CInitResponse(tlv: HuaweiTLV()
            .put(0x01, "f.bin")
            .put(0x02, UInt8(0xFF))
            .put(0x03, UInt8(1))
            .put(0x04, Int32(10)))
        let (_, events, _) = FileDownloadSequence.afterFileDownloadInitNewSync(state, response: response)
        guard case .downloadException(.mismatch(.fileType), _) = events.first else {
            return XCTFail("expected a fileType mismatch for an unrecognized response byte")
        }
    }

    func testAfterFileDownloadInitNewSyncZeroSizeSignalsReadyToComplete() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepData, newSync: true)
        let response = try! FileDownload2CInitResponse(tlv: HuaweiTLV()
            .put(0x01, "f.bin")
            .put(0x02, FileDownload2CFileType.sleepData.rawValue)
            .put(0x03, UInt8(5))
            .put(0x04, Int32(0)))
        let (nextState, events, action) = FileDownloadSequence.afterFileDownloadInitNewSync(state, response: response)
        XCTAssertEqual(events, [.readyToComplete])
        XCTAssertNil(action)
        XCTAssertEqual(nextState.current?.fileId, 5)
    }

    func testAfterFileDownloadInitNewSyncNonZeroSizeMovesToFileInfo() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepData, newSync: true)
        let response = try! FileDownload2CInitResponse(tlv: HuaweiTLV()
            .put(0x01, "f.bin")
            .put(0x02, FileDownload2CFileType.sleepData.rawValue)
            .put(0x03, UInt8(5))
            .put(0x04, Int32(4096)))
        let (_, events, action) = FileDownloadSequence.afterFileDownloadInitNewSync(state, response: response)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .sendFileInfoNewSync(FileDownload2CFileInfoRequest(fileId: 5)))
    }

    // MARK: - getDownloadParameters (old sync only)

    func testGetDownloadParametersMapsFileTypeToByte() {
        func byteFor(_ fileType: FileDownloadFileType) -> UInt8? {
            var state = FileDownloadState()
            state.current = FileDownloadRequest(fileType: fileType, newSync: false)
            let (_, events, action) = FileDownloadSequence.getDownloadParameters(state)
            XCTAssertEqual(events, [])
            guard case let .sendFileParameters(request)? = action else { return nil }
            return request.fileType
        }
        XCTAssertEqual(byteFor(.debug), 0x00)
        XCTAssertEqual(byteFor(.sleepState), 0x01)
        // Confirmed asymmetry: sleepState and sleepData share one byte.
        XCTAssertEqual(byteFor(.sleepData), 0x01)
        XCTAssertEqual(byteFor(.gps), 0x02)
        XCTAssertEqual(byteFor(.rri), 0x04)
    }

    func testGetDownloadParametersUnknownTypeResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(fileType: .pdr, newSync: false)
        state.current = current
        let (_, events, action) = FileDownloadSequence.getDownloadParameters(state)
        XCTAssertEqual(events, [.downloadException(.unknownFileType, request: current), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    // MARK: - afterFileParameters

    func testAfterFileParametersStoresValuesAndMovesToFileInfo() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        let response = try! FileDownload0AFileParametersResponse(tlv: HuaweiTLV()
            .put(0x01, "1.0")
            .put(0x02, true)
            .put(0x03, Int16(512))
            .put(0x04, Int16(1024))
            .put(0x05, Int16(30)))
        let (nextState, action) = FileDownloadSequence.afterFileParameters(state, response: response)
        XCTAssertEqual(action, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "f.bin")))
        XCTAssertEqual(nextState.current?.maxBlockSize, 1024)
        XCTAssertEqual(nextState.current?.timeoutSeconds, 30)
    }

    // MARK: - getFileInfo

    func testGetFileInfoOldSyncUsesFilename() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        let (_, action) = FileDownloadSequence.getFileInfo(state)
        XCTAssertEqual(action, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "f.bin")))
    }

    func testGetFileInfoNewSyncUsesFileId() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        let (_, action) = FileDownloadSequence.getFileInfo(state)
        XCTAssertEqual(action, .sendFileInfoNewSync(FileDownload2CFileInfoRequest(fileId: 6)))
    }

    // MARK: - afterFileInfoOldSync

    func testAfterFileInfoOldSyncNilFileLengthFoldsToZeroAndSignalsReadyToComplete() {
        // response.fileLength nil (tag absent) folds to upstream's own
        // sentinel-default-0 int field -- not this project's more
        // precise wire-level "absent" model.
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        let response = try! FileDownload0AFileInfoResponse(tlv: HuaweiTLV())
        let (nextState, events, action) = FileDownloadSequence.afterFileInfoOldSync(state, response: response)
        XCTAssertEqual(events, [.readyToComplete])
        XCTAssertNil(action)
        XCTAssertEqual(nextState.current?.fileSize, 0)
    }

    func testAfterFileInfoOldSyncNonZeroLengthMovesToBlockDownload() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        let response = try! FileDownload0AFileInfoResponse(tlv: HuaweiTLV().put(0x02, Int32(100)))
        let (nextState, events, action) = FileDownloadSequence.afterFileInfoOldSync(state, response: response)
        XCTAssertEqual(events, [])
        XCTAssertNotNil(action)
        XCTAssertEqual(nextState.current?.fileSize, 100)
    }

    // MARK: - afterFileInfoNewSync

    func testAfterFileInfoNewSyncIdMismatchResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        state.current = current
        let response = try! FileDownload2CFileInfoResponse(tlv: HuaweiTLV()
            .put(0x01, UInt8(9))
            .put(0x02, UInt8(1))
            .put(0x03, Int16(100))
            .put(0x04, Int32(200))
            .put(0x05, true))
        let (_, events, action) = FileDownloadSequence.afterFileInfoNewSync(state, response: response)
        XCTAssertEqual(events, [.downloadException(.mismatch(.numberOrId(got: 9, newSync: true)), request: current), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileInfoNewSyncMatchStoresParamsAndMovesToBlockDownload() {
        var state = FileDownloadState()
        state.current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        let response = try! FileDownload2CFileInfoResponse(tlv: HuaweiTLV()
            .put(0x01, UInt8(6))
            .put(0x02, UInt8(1))
            .put(0x03, Int16(100))
            .put(0x04, Int32(2000))
            .put(0x05, true))
        let (nextState, events, action) = FileDownloadSequence.afterFileInfoNewSync(state, response: response)
        XCTAssertEqual(events, [])
        XCTAssertNotNil(action)
        XCTAssertEqual(nextState.current?.maxBlockSize, 2000)
        XCTAssertEqual(nextState.current?.timeoutSeconds, 1)
        XCTAssertTrue(nextState.current?.noEncrypt ?? false)
    }

    // MARK: - downloadNextFileBlock

    func testDownloadNextFileBlockOldSyncCapsSizeAtMaxBlockSize() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        request.fileSize = 10_000
        request.bufferPosition = 100
        request.maxBlockSize = 500
        state.current = request
        let (nextState, action) = FileDownloadSequence.downloadNextFileBlock(state)
        XCTAssertEqual(action, .sendFileBlockOldSync(FileDownload0ARequestBlockRequest(fileName: "f.bin", offset: 100, size: 500)))
        XCTAssertEqual(nextState.current?.startOfBlockOffset, 100)
        XCTAssertEqual(nextState.current?.lastPacketNumber, -1)
    }

    func testDownloadNextFileBlockOldSyncUsesRemainingSizeNearEndOfFile() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        request.fileSize = 1000
        request.bufferPosition = 900
        request.maxBlockSize = 500
        state.current = request
        let (_, action) = FileDownloadSequence.downloadNextFileBlock(state)
        XCTAssertEqual(action, .sendFileBlockOldSync(FileDownload0ARequestBlockRequest(fileName: "f.bin", offset: 900, size: 100)))
    }

    func testDownloadNextFileBlockNewSyncIncludesDictIdOnlyForSequenceData() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sequenceData, newSync: true, dictId: 7, fileId: 2)
        request.fileSize = 1000
        request.bufferPosition = 0
        request.maxBlockSize = 200
        request.noEncrypt = true
        state.current = request
        let (_, action) = FileDownloadSequence.downloadNextFileBlock(state)
        XCTAssertEqual(
            action,
            .sendFileBlockNewSync(FileDownload2CRequestBlockRequest(fileId: 2, offset: 0, size: 200, dictId: 7, noEncrypt: true))
        )
    }

    func testDownloadNextFileBlockNewSyncOmitsDictIdForNonSequenceData() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .gps, newSync: true, dictId: 7, fileId: 2)
        request.fileSize = 1000
        request.bufferPosition = 0
        request.maxBlockSize = 200
        state.current = request
        let (_, action) = FileDownloadSequence.downloadNextFileBlock(state)
        guard case let .sendFileBlockNewSync(blockRequest)? = action else {
            return XCTFail("expected .sendFileBlockNewSync")
        }
        XCTAssertNil(blockRequest.dictId)
    }

    // MARK: - afterFileBlockData: new sync

    func testAfterFileBlockDataNewSyncIdMismatchResets() {
        var state = FileDownloadState()
        let current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        state.current = current
        let (_, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: true, number: 9, bufferPositionAfterAppending: 0)
        XCTAssertEqual(events, [.downloadException(.mismatch(.numberOrId(got: 9, newSync: true)), request: current), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileBlockDataNewSyncMatchUpdatesBufferPosition() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        request.fileSize = 1000
        request.bufferPosition = 0
        request.startOfBlockOffset = 0
        request.maxBlockSize = 500
        state.current = request
        let (nextState, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: true, number: 6, bufferPositionAfterAppending: 100)
        XCTAssertEqual(events, [])
        XCTAssertNil(action)
        XCTAssertEqual(nextState.current?.bufferPosition, 100)
    }

    // MARK: - afterFileBlockData: old sync, Java-int-promotion-faithful comparison

    func testAfterFileBlockDataOldSyncNormalIncrementMatches() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        request.lastPacketNumber = 5
        request.fileSize = 1000
        request.bufferPosition = 0
        request.startOfBlockOffset = 0
        request.maxBlockSize = 500
        state.current = request
        let (nextState, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: false, number: 6, bufferPositionAfterAppending: 10)
        XCTAssertEqual(events, [])
        XCTAssertNil(action)
        XCTAssertEqual(nextState.current?.lastPacketNumber, 6)
    }

    func testAfterFileBlockDataOldSyncInt8BoundaryDoesNotWrapLikeJava() {
        // The specific regression target for this file's documented
        // design choice: Java promotes both `byte` operands to `int`
        // before `-`/`!=`, so `127 == (-128 - 1)` is `127 == -129`,
        // i.e. FALSE (a mismatch) -- a literal Swift `Int8` wraparound
        // (`-128 &- 1 == 127`) would have wrongly reported a match
        // here instead.
        var state = FileDownloadState()
        var request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        request.lastPacketNumber = 127
        request.fileSize = 1000
        request.bufferPosition = 0
        state.current = request
        let (_, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: false, number: -128, bufferPositionAfterAppending: 10)
        guard case .downloadException(.mismatch(.numberOrId(got: -128, newSync: false)), _)? = events.first else {
            return XCTFail("expected a packet-number mismatch at the Int8 boundary, got \(events)")
        }
        XCTAssertNil(action)
    }

    func testAfterFileBlockDataOldSyncMismatchResets() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false)
        request.lastPacketNumber = 2
        state.current = request
        let (_, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: false, number: 9, bufferPositionAfterAppending: 10)
        guard case .downloadException(.mismatch(.numberOrId(got: 9, newSync: false)), _)? = events.first else {
            return XCTFail("expected a packet-number mismatch, got \(events)")
        }
        XCTAssertNil(action)
    }

    // MARK: - afterFileBlockData: completion / next-block signals

    func testAfterFileBlockDataBufferAtFileSizeSignalsReadyToComplete() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        request.fileSize = 100
        request.bufferPosition = 0
        state.current = request
        let (_, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: true, number: 6, bufferPositionAfterAppending: 100)
        XCTAssertEqual(events, [.readyToComplete])
        XCTAssertNil(action)
    }

    func testAfterFileBlockDataBlockBoundaryReachedRequestsNextBlock() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        request.fileSize = 10_000
        request.bufferPosition = 0
        request.startOfBlockOffset = 0
        request.maxBlockSize = 500
        state.current = request
        let (_, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: true, number: 6, bufferPositionAfterAppending: 500)
        XCTAssertEqual(events, [])
        XCTAssertNotNil(action)
    }

    func testAfterFileBlockDataMoreDataExpectedProducesNoAction() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 6)
        request.fileSize = 10_000
        request.bufferPosition = 0
        request.startOfBlockOffset = 0
        request.maxBlockSize = 500
        state.current = request
        let (_, events, action) = FileDownloadSequence.afterFileBlockData(state, newSync: true, number: 6, bufferPositionAfterAppending: 100)
        XCTAssertEqual(events, [])
        XCTAssertNil(action)
    }

    // MARK: - fileComplete: real SHA-256 verification

    func testFileCompleteOldSyncAlwaysSucceedsRegardlessOfNeedVerify() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(filename: "f.bin", fileType: .sleepState, newSync: false, needVerify: true)
        request.fileSize = 3
        state.current = request
        let (_, status, action) = FileDownloadSequence.fileComplete(state, downloadedData: [0, 0, 0])
        XCTAssertEqual(status, 1)
        XCTAssertEqual(action, .sendDownloadCompleteOldSync(FileDownload0ACompleteRequest()))
    }

    func testFileCompleteNewSyncWithoutVerifySkipsHashCheck() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, needVerify: false, fileId: 4)
        request.fileSize = 3
        state.current = request
        let (_, status, action) = FileDownloadSequence.fileComplete(state, downloadedData: [1, 2, 3])
        XCTAssertEqual(status, 1)
        XCTAssertEqual(action, .sendDownloadCompleteNewSync(FileDownload2CCompleteRequest(fileId: 4, status: 1)))
    }

    func testFileCompleteNewSyncVerifiedWithoutStoredHashCanOnlyEverFail() {
        // The documented asymmetry: `fileHash` is only ever populated
        // via `getFileHash`, itself only ever called on the
        // device-initiated path -- an ordinary phone-initiated download
        // with `needVerify` set has `fileHash == nil` forever, so
        // `status` can never become 1 here.
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, needVerify: true, fileId: 4)
        request.fileSize = 3
        request.fileHash = nil
        state.current = request
        let (_, status, _) = FileDownloadSequence.fileComplete(state, downloadedData: [1, 2, 3])
        XCTAssertEqual(status, 2)
    }

    func testFileCompleteNewSyncVerifiedWithMatchingHashSucceeds() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, needVerify: true, fileId: 4)
        let bytes: [UInt8] = [1, 2, 3, 4, 5]
        request.fileSize = Int32(bytes.count)
        request.fileHash = Array(SHA256.hash(data: bytes))
        state.current = request
        let (_, status, action) = FileDownloadSequence.fileComplete(state, downloadedData: bytes)
        XCTAssertEqual(status, 1)
        XCTAssertEqual(action, .sendDownloadCompleteNewSync(FileDownload2CCompleteRequest(fileId: 4, status: 1)))
    }

    func testFileCompleteNewSyncVerifiedWithMismatchedHashFails() {
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, needVerify: true, fileId: 4)
        let bytes: [UInt8] = [1, 2, 3, 4, 5]
        request.fileSize = Int32(bytes.count)
        request.fileHash = Array(SHA256.hash(data: [9, 9, 9, 9, 9]))
        state.current = request
        let (_, status, _) = FileDownloadSequence.fileComplete(state, downloadedData: bytes)
        XCTAssertEqual(status, 2)
    }

    func testFileCompleteHashVerificationIgnoresTrailingBytesPastFileSize() {
        // Only the first `fileSize` bytes are hashed, matching upstream
        // reading exactly `fileSize` bytes off its own buffer -- extra
        // trailing bytes a caller might still be holding must not
        // affect the verification.
        var state = FileDownloadState()
        var request = FileDownloadRequest(fileType: .sleepData, newSync: true, needVerify: true, fileId: 4)
        let realBytes: [UInt8] = [1, 2, 3, 4, 5]
        request.fileSize = Int32(realBytes.count)
        request.fileHash = Array(SHA256.hash(data: realBytes))
        state.current = request
        let withTrailingGarbage = realBytes + [255, 254, 253]
        let (_, status, _) = FileDownloadSequence.fileComplete(state, downloadedData: withTrailingGarbage)
        XCTAssertEqual(status, 1)
    }

    // MARK: - afterFileCompleteSent

    func testAfterFileCompleteSentVerifyFailureResets() {
        let current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 4)
        var state = FileDownloadState()
        state.current = current
        let (_, events, action) = FileDownloadSequence.afterFileCompleteSent(state, status: 2)
        XCTAssertEqual(events, [.downloadException(.verifyFailed, request: current), .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileCompleteSentOldSyncSameFilenameListShortcutsToFileInfo() {
        var current = FileDownloadRequest(filename: "first.bin", fileType: .sleepState, newSync: false)
        current.filenames = ["first.bin", "second.bin"]
        current.maxBlockSize = 999
        current.timeoutSeconds = 42
        let next = FileDownloadRequest(filename: "second.bin", fileType: .sleepState, newSync: false)
        var state = FileDownloadState()
        state.current = current
        state.queue = [next]

        let (nextState, events, action) = FileDownloadSequence.afterFileCompleteSent(state, status: 1)
        // No cascade into startDownload at all on this shortcut path --
        // just .downloadComplete, nothing further.
        XCTAssertEqual(events, [.downloadComplete])
        XCTAssertEqual(action, .sendFileInfoOldSync(FileDownload0AFileInfoRequest(fileName: "second.bin")))
        XCTAssertEqual(nextState.current?.filenames, ["first.bin", "second.bin"])
        XCTAssertEqual(nextState.current?.maxBlockSize, 999)
        XCTAssertEqual(nextState.current?.timeoutSeconds, 42)
    }

    func testAfterFileCompleteSentOrdinaryResetWhenNewSync() {
        let current = FileDownloadRequest(fileType: .sleepData, newSync: true, fileId: 4)
        var state = FileDownloadState()
        state.current = current
        let (_, events, action) = FileDownloadSequence.afterFileCompleteSent(state, status: 1)
        XCTAssertEqual(events, [.downloadComplete, .queueEmpty(needSync: false)])
        XCTAssertNil(action)
    }

    func testAfterFileCompleteSentOrdinaryResetWhenNextFilenameNotInSameList() {
        // The shortcut's own guard fails here (next's filename isn't in
        // current's filenames list), so this falls through to the
        // ordinary `resetThenStartDownload` path -- which, since the
        // queue isn't actually empty, cascades into a full re-init of
        // the next queued file (a *different* action shape than the
        // shortcut's own direct-to-`getFileInfo` jump), not a
        // `.queueEmpty` event.
        var current = FileDownloadRequest(filename: "first.bin", fileType: .sleepState, newSync: false)
        current.filenames = ["first.bin"]
        let next = FileDownloadRequest(filename: "unrelated.bin", fileType: .sleepState, newSync: false)
        var state = FileDownloadState()
        state.current = current
        state.queue = [next]
        let (nextState, events, action) = FileDownloadSequence.afterFileCompleteSent(state, status: 1)
        XCTAssertEqual(events, [.downloadComplete])
        XCTAssertEqual(action, .sendDownloadInitOldSync(.sleepFiles(startTime: 0, endTime: 0)))
        XCTAssertEqual(nextState.current, next)
        XCTAssertTrue(nextState.isBusy)
    }
}
