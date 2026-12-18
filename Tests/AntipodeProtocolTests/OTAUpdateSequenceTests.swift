// Antipode — an independent iOS client for Huawei wearables
//
// Tests for `OTAUpdateSequence.swift`, verifying each step function
// against `HuaweiOTAManager.java`'s own behavior, including the one
// error path confirmed to skip cleanup and the two confirmed-unused
// parameters dropped from this port's signatures.

import XCTest
@testable import AntipodeProtocol

final class OTAUpdateSequenceTests: XCTestCase {

    // MARK: - afterStartRequested

    func testStartRequestedUnsupportedResetsToIdle() {
        let result = OTAUpdateSequence.afterStartRequested(
            firmwareVersion: "1.0", fileSize: 100,
            supportsOTAUpdate: false, supportsOTANotify: true
        )
        XCTAssertEqual(result.state, .idle)
        XCTAssertNil(result.action)
    }

    func testStartRequestedPrefersNotifyWhenSupported() {
        let result = OTAUpdateSequence.afterStartRequested(
            firmwareVersion: "1.0", fileSize: 100,
            supportsOTAUpdate: true, supportsOTANotify: true
        )
        XCTAssertEqual(result.state, .queryPending)
        XCTAssertEqual(result.action, .notifyNewVersion(version: "1.0", fileSize: 100, unkn1: 1, unkn2: 2))
    }

    func testStartRequestedFallsBackToStartQueryWithoutNotify() {
        let result = OTAUpdateSequence.afterStartRequested(
            firmwareVersion: "1.0", fileSize: 100,
            supportsOTAUpdate: true, supportsOTANotify: false
        )
        XCTAssertEqual(result.state, .queryPending)
        XCTAssertEqual(result.action, .startQuery(version: "1.0", fileId: 256, operation: 2, add: false))
    }

    // MARK: - afterStartQueryResponse

    func testStartQueryResponseErrorAlwaysResetsToIdle() {
        let result = OTAUpdateSequence.afterStartQueryResponse(
            state: .uploading, respCode: 109_000,
            firmwareVersion: "1.0", fileSize: 100, supportsOTANotify: true
        )
        XCTAssertEqual(result.state, .idle)
        XCTAssertNil(result.action)
    }

    func testStartQueryResponseFromQueryPendingWithNotifySendsSecondNotify() {
        let result = OTAUpdateSequence.afterStartQueryResponse(
            state: .queryPending, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", fileSize: 100, supportsOTANotify: true
        )
        XCTAssertEqual(result.state, .checkingFirmware)
        // unkn2 is 0 here, distinct from afterStartRequested's own 2.
        XCTAssertEqual(result.action, .notifyNewVersion(version: "1.0", fileSize: 100, unkn1: 1, unkn2: 0))
    }

    func testStartQueryResponseFromQueryPendingWithoutNotifyBeginsFirmwareCheck() {
        let result = OTAUpdateSequence.afterStartQueryResponse(
            state: .queryPending, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", fileSize: 100, supportsOTANotify: false
        )
        XCTAssertEqual(result.state, .checkingFirmware)
        XCTAssertEqual(result.action, .beginFirmwareCheck)
    }

    func testStartQueryResponseFromUploadingRequestsDataParams() {
        let result = OTAUpdateSequence.afterStartQueryResponse(
            state: .uploading, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", fileSize: 100, supportsOTANotify: true
        )
        XCTAssertEqual(result.state, .uploading)
        XCTAssertEqual(result.action, .requestDataParams)
    }

    func testStartQueryResponseFromOtherStatesIsANoOp() {
        let idleResult = OTAUpdateSequence.afterStartQueryResponse(
            state: .idle, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", fileSize: 100, supportsOTANotify: true
        )
        XCTAssertEqual(idleResult.state, .idle)
        XCTAssertNil(idleResult.action)

        let checkingResult = OTAUpdateSequence.afterStartQueryResponse(
            state: .checkingFirmware, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", fileSize: 100, supportsOTANotify: true
        )
        XCTAssertEqual(checkingResult.state, .checkingFirmware)
        XCTAssertNil(checkingResult.action)
    }

    // MARK: - afterFirmwareCheckFailed / afterFirmwareCheckSucceeded

    func testFirmwareCheckFailedSendsProgressWhenSupported() {
        let result = OTAUpdateSequence.afterFirmwareCheckFailed(downloadProgress: 37, supportsOTADeviceRequest: true)
        XCTAssertEqual(result.state, .idle)
        XCTAssertEqual(result.action, .progress(percent: 37, state: 2, mode: 0))
    }

    func testFirmwareCheckFailedSendsNothingWithoutDeviceRequestSupport() {
        let result = OTAUpdateSequence.afterFirmwareCheckFailed(downloadProgress: 37, supportsOTADeviceRequest: false)
        XCTAssertEqual(result.state, .idle)
        XCTAssertNil(result.action)
    }

    func testFirmwareCheckSucceededRequestsModeWhenSupported() {
        let result = OTAUpdateSequence.afterFirmwareCheckSucceeded(supportsOTADeviceRequest: true)
        XCTAssertEqual(result.state, .uploading)
        XCTAssertEqual(result.action, .getMode)
    }

    func testFirmwareCheckSucceededBeginsUploadWithoutDeviceRequestSupport() {
        let result = OTAUpdateSequence.afterFirmwareCheckSucceeded(supportsOTADeviceRequest: false)
        XCTAssertEqual(result.state, .uploading)
        XCTAssertEqual(result.action, .beginFirmwareUpload)
    }

    // MARK: - calculateFileId

    func testCalculateFileIdThrowsOnNilHead() {
        XCTAssertThrowsError(
            try OTAUpdateSequence.calculateFileId(firmwareFileHead: nil, supportsOTASignature: false, otaSignatureLength: 256)
        )
    }

    func testCalculateFileIdReadsLittleEndianInt32FromBytesFourToEight() throws {
        // bytes[4..<8] = 0x00 0x00 0x00 0x01 little-endian -> 0x01000000
        // = 16_777_216; + default signature 256 = 16_777_472, whose low
        // 16 bits (independently hand-computed) are 256.
        let head: [UInt8] = [0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01]
        let fileId = try OTAUpdateSequence.calculateFileId(firmwareFileHead: head, supportsOTASignature: false, otaSignatureLength: 999)
        XCTAssertEqual(fileId, 256)
    }

    func testCalculateFileIdUsesDeviceSignatureLengthWhenSupported() throws {
        let head: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 0]
        let fileId = try OTAUpdateSequence.calculateFileId(firmwareFileHead: head, supportsOTASignature: true, otaSignatureLength: 123)
        XCTAssertEqual(fileId, 123)
    }

    func testCalculateFileIdZeroPadsAShortHead() throws {
        // Only 3 bytes supplied -- bytes[4..<8] are entirely the
        // zero-padded tail, matching Java's zero-initialized buffer.
        let head: [UInt8] = [0xAA, 0xBB, 0xCC]
        let fileId = try OTAUpdateSequence.calculateFileId(firmwareFileHead: head, supportsOTASignature: false, otaSignatureLength: 256)
        XCTAssertEqual(fileId, 256)
    }

    func testCalculateFileIdTruncatesOnOverflowRatherThanTrapping() throws {
        // data = 0x7FFFFFFF (Int32.max); + 256 = 0x800000FF, which
        // overflows signed Int32 range (wraps rather than trapping) and
        // whose low 16 bits (0x00FF = 255) are what survives the final
        // truncating cast to Int16 -- independently hand-computed, not
        // mirrored from the implementation itself.
        let head: [UInt8] = [0, 0, 0, 0, 0xFF, 0xFF, 0xFF, 0x7F]
        let fileId = try OTAUpdateSequence.calculateFileId(firmwareFileHead: head, supportsOTASignature: false, otaSignatureLength: 256)
        XCTAssertEqual(fileId, 255)
    }

    // MARK: - afterFileIdComputed

    func testAfterFileIdComputedSendsStartQueryWithOperationZeroAndAddTrue() {
        let action = OTAUpdateSequence.afterFileIdComputed(firmwareVersion: "2.0", fileId: 42)
        XCTAssertEqual(action, .startQuery(version: "2.0", fileId: 42, operation: 0, add: true))
    }

    // MARK: - decodeBitmap

    func testDecodeBitmapReturnsNilForNilOrEmptyInput() {
        XCTAssertNil(OTAUpdateSequence.decodeBitmap(nil))
        XCTAssertNil(OTAUpdateSequence.decodeBitmap([]))
    }

    func testDecodeBitmapUnpacksLeastSignificantBitFirst() {
        // 0b0000_0101 = 5 -> bits (LSB first): 1,0,1,0,0,0,0,0
        let result = OTAUpdateSequence.decodeBitmap([0x05])
        XCTAssertEqual(result, [1, 0, 1, 0, 0, 0, 0, 0])
    }

    func testDecodeBitmapHandlesMultipleBytes() {
        let result = OTAUpdateSequence.decodeBitmap([0x01, 0x80])
        XCTAssertEqual(result?.count, 16)
        XCTAssertEqual(Array(result![0..<8]), [1, 0, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(Array(result![8..<16]), [0, 0, 0, 0, 0, 0, 0, 1])
    }

    func testDecodeBitmapAllZeroBytesIsNonNil() {
        // Every bit zero is still a real (non-nil) result -- only a
        // nil/empty *input* produces nil, not an all-zero outcome.
        let result = OTAUpdateSequence.decodeBitmap([0x00])
        XCTAssertEqual(result, [0, 0, 0, 0, 0, 0, 0, 0])
    }

    // MARK: - afterDataChunkRequest

    private func uploadInfo(ack: Bool, offset: Bool, maxUnitSize: Int = 500) -> OTAUploadInfo {
        OTAUploadInfo(waitTimeout: 1, restartTimeout: 1, maxUnitSize: maxUnitSize, interval: 0, ack: ack, offset: offset)
    }

    func testDataChunkRequestErrorResultDoesNotResetState() {
        // The one error path confirmed to skip cleanup entirely.
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .error(109_000), currentUploadInfo: uploadInfo(ack: true, offset: false), chunkData: [0x01]
        )
        XCTAssertFalse(result.resetState)
        XCTAssertNil(result.ackAction)
        XCTAssertNil(result.chunkAction)
    }

    func testDataChunkRequestWithoutUploadInfoResetsWithNoActions() {
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .chunk(fileOffset: 0, chunkLength: 10, bitmap: nil, wifiSend: 0),
            currentUploadInfo: nil, chunkData: [0x01]
        )
        XCTAssertTrue(result.resetState)
        XCTAssertNil(result.ackAction)
        XCTAssertNil(result.chunkAction)
    }

    func testDataChunkRequestSendsAckWhenInfoAckFlagSet() {
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .chunk(fileOffset: 10, chunkLength: 20, bitmap: [0x03], wifiSend: 0),
            currentUploadInfo: uploadInfo(ack: true, offset: false), chunkData: [0x01, 0x02]
        )
        XCTAssertEqual(result.ackAction, .dataChunkRequestAck(fileOffset: 10, chunkLength: 20, bitmap: [0x03], wifiSend: 0))
    }

    func testDataChunkRequestSendsNoAckWhenInfoAckFlagClear() {
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .chunk(fileOffset: 10, chunkLength: 20, bitmap: nil, wifiSend: 0),
            currentUploadInfo: uploadInfo(ack: false, offset: false), chunkData: [0x01]
        )
        XCTAssertNil(result.ackAction)
    }

    func testDataChunkRequestWifiSendAbortsWithoutChunkButKeepsAck() {
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .chunk(fileOffset: 0, chunkLength: 10, bitmap: nil, wifiSend: 1),
            currentUploadInfo: uploadInfo(ack: true, offset: false), chunkData: [0x01]
        )
        XCTAssertTrue(result.resetState)
        XCTAssertNotNil(result.ackAction)
        XCTAssertNil(result.chunkAction)
    }

    func testDataChunkRequestMissingChunkDataResetsWithNoChunk() {
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .chunk(fileOffset: 0, chunkLength: 10, bitmap: nil, wifiSend: 0),
            currentUploadInfo: uploadInfo(ack: false, offset: false), chunkData: nil
        )
        XCTAssertTrue(result.resetState)
        XCTAssertNil(result.chunkAction)
    }

    func testDataChunkRequestBuildsChunkActionWithDecodedBitmapAndInfoFields() {
        let result = OTAUpdateSequence.afterDataChunkRequest(
            result: .chunk(fileOffset: 100, chunkLength: 50, bitmap: [0x01], wifiSend: 0),
            currentUploadInfo: uploadInfo(ack: false, offset: true, maxUnitSize: 777), chunkData: [0xAA, 0xBB]
        )
        XCTAssertFalse(result.resetState)
        XCTAssertEqual(
            result.chunkAction,
            .fileChunk(data: [0xAA, 0xBB], offset: 100, unitSize: 777, addOffset: true, bitmap: [1, 0, 0, 0, 0, 0, 0, 0])
        )
    }

    // MARK: - afterUploadResult

    func testUploadResultSendsAckOnFailOrSuccessCodes() {
        XCTAssertEqual(OTAUpdateSequence.afterUploadResult(resultCode: 0).action, .uploadResultAck)
        XCTAssertEqual(OTAUpdateSequence.afterUploadResult(resultCode: 1).action, .uploadResultAck)
    }

    func testUploadResultSendsNoAckForAnyOtherCodeButStillResets() {
        let result = OTAUpdateSequence.afterUploadResult(resultCode: 2)
        XCTAssertNil(result.action)
        XCTAssertEqual(result.state, .idle)
    }

    func testUploadResultAlwaysResetsToIdle() {
        XCTAssertEqual(OTAUpdateSequence.afterUploadResult(resultCode: 1).state, .idle)
    }

    // MARK: - afterDeviceError

    func testDeviceErrorAbortsOnAnyNonSuccessCode() {
        XCTAssertTrue(OTAUpdateSequence.afterDeviceError(errorCode: 1))
        XCTAssertFalse(OTAUpdateSequence.afterDeviceError(errorCode: HuaweiResultCode.success.rawValue))
    }

    // MARK: - afterNotifyNewVersionResponse

    func testNotifyNewVersionResponseErrorAlwaysResetsToIdle() {
        let result = OTAUpdateSequence.afterNotifyNewVersionResponse(
            state: .checkingFirmware, respCode: 1, firmwareVersion: "1.0", supportsOTAUpdate: true
        )
        XCTAssertEqual(result.state, .idle)
        XCTAssertNil(result.action)
    }

    func testNotifyNewVersionResponseFromQueryPendingSendsStartQueryWhenSupported() {
        let result = OTAUpdateSequence.afterNotifyNewVersionResponse(
            state: .queryPending, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", supportsOTAUpdate: true
        )
        XCTAssertEqual(result.state, .queryPending)
        XCTAssertEqual(result.action, .startQuery(version: "1.0", fileId: 256, operation: 2, add: false))
    }

    func testNotifyNewVersionResponseFromQueryPendingDoesNothingWhenUnsupported() {
        let result = OTAUpdateSequence.afterNotifyNewVersionResponse(
            state: .queryPending, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", supportsOTAUpdate: false
        )
        XCTAssertEqual(result.state, .queryPending)
        XCTAssertNil(result.action)
    }

    func testNotifyNewVersionResponseFromCheckingFirmwareBeginsCheck() {
        let result = OTAUpdateSequence.afterNotifyNewVersionResponse(
            state: .checkingFirmware, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", supportsOTAUpdate: true
        )
        XCTAssertEqual(result.state, .checkingFirmware)
        XCTAssertEqual(result.action, .beginFirmwareCheck)
    }

    func testNotifyNewVersionResponseFromOtherStatesIsANoOp() {
        let result = OTAUpdateSequence.afterNotifyNewVersionResponse(
            state: .uploading, respCode: HuaweiResultCode.success.rawValue,
            firmwareVersion: "1.0", supportsOTAUpdate: true
        )
        XCTAssertEqual(result.state, .uploading)
        XCTAssertNil(result.action)
    }

    // MARK: - afterGetModeResponse

    func testAfterGetModeResponseAlwaysBeginsUpload() {
        // `mode` itself is dropped from the signature -- confirmed
        // unused upstream for any decision.
        XCTAssertEqual(OTAUpdateSequence.afterGetModeResponse(), .beginFirmwareUpload)
    }

    // MARK: - afterDataParamsResponse

    func testDataParamsResponseOmitsUseWifiWhenUnsupported() {
        let info = uploadInfo(ack: true, offset: false)
        let result = OTAUpdateSequence.afterDataParamsResponse(info: info, supportsWiFiDirect: false)
        XCTAssertEqual(result.uploadInfo, info)
        XCTAssertEqual(result.action, .setStatus(useWifi: nil))
    }

    func testDataParamsResponseSetsUseWifiZeroWhenSupported() {
        let info = uploadInfo(ack: true, offset: false)
        let result = OTAUpdateSequence.afterDataParamsResponse(info: info, supportsWiFiDirect: true)
        XCTAssertEqual(result.action, .setStatus(useWifi: 0))
    }

    // MARK: - afterDeviceRequest

    func testDeviceRequestReportsDownloadingWhileCheckingFirmware() {
        XCTAssertEqual(OTAUpdateSequence.afterDeviceRequest(state: .checkingFirmware), .deviceRequestReply(code: 109_021))
    }

    func testDeviceRequestReportsUploadingWhileUploading() {
        XCTAssertEqual(OTAUpdateSequence.afterDeviceRequest(state: .uploading), .deviceRequestReply(code: 109_022))
    }

    func testDeviceRequestReportsSuccessOtherwise() {
        XCTAssertEqual(OTAUpdateSequence.afterDeviceRequest(state: .idle), .deviceRequestReply(code: HuaweiResultCode.success.rawValue))
        XCTAssertEqual(OTAUpdateSequence.afterDeviceRequest(state: .queryPending), .deviceRequestReply(code: HuaweiResultCode.success.rawValue))
    }
}
