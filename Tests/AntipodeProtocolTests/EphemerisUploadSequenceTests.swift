// Antipode — an independent iOS client for Huawei wearables
//
// Tests for `EphemerisUploadSequence.swift`, verifying each step
// function against `HuaweiEphemerisManager.java`'s own behavior,
// including the two documented null-dereference hazards.

import XCTest
@testable import AntipodeProtocol

final class EphemerisUploadSequenceTests: XCTestCase {

    // MARK: - EphemerisUploadRequest state

    func testIsAllProcessedRequiresCountMatchAndContainment() {
        var request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a", "b"])
        XCTAssertFalse(request.isAllProcessed)
        request.processedFiles = ["a"]
        XCTAssertFalse(request.isAllProcessed)
        request.processedFiles = ["a", "b"]
        XCTAssertTrue(request.isAllProcessed)
    }

    func testIsAllProcessedNeverRecoversFromADuplicateCount() {
        // Upstream quirk: a duplicate recorded file overruns the count
        // check forever, even though the set already contains everything.
        var request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a", "b"])
        request.processedFiles = ["a", "a", "b"]
        XCTAssertFalse(request.isAllProcessed)
    }

    func testCleaningUpClearsPerFileFieldsAlways() {
        let request = EphemerisUploadRequest(
            tagVersion: 1, tagUUID: "u", tagFiles: ["a", "b"],
            currentFileData: [0x01], currentFileName: "a",
            uploadParameters: EphemerisUploadParameters(protocolVersion: "1", bitmapEnable: 0, transferSize: 10, maxDataSize: 100, timeOut: 5, fileType: 1),
            processedFiles: ["a"]
        )
        let cleaned = request.cleaningUp(force: false)
        XCTAssertNotNil(cleaned)
        XCTAssertNil(cleaned?.currentFileData)
        XCTAssertNil(cleaned?.currentFileName)
        XCTAssertNil(cleaned?.uploadParameters)
    }

    func testCleaningUpForceAlwaysDropsTheWholeRequest() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a", "b"], processedFiles: [])
        XCTAssertNil(request.cleaningUp(force: true))
    }

    func testCleaningUpWithoutForceKeepsRequestUntilAllProcessed() {
        var request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a", "b"], processedFiles: ["a"])
        XCTAssertNotNil(request.cleaningUp(force: false))
        request.processedFiles = ["a", "b"]
        XCTAssertNil(request.cleaningUp(force: false))
    }

    // MARK: - afterOperatorRequest

    func testOperatorRequestIgnoresNonOneOperationInfo() {
        let result = EphemerisUploadSequence.afterOperatorRequest(operationInfo: 2, configAvailable: true)
        XCTAssertFalse(result.resetState)
        XCTAssertEqual(result.actions, [])
    }

    func testOperatorRequestResetsStateButSendsNothingWhenConfigUnavailable() {
        let result = EphemerisUploadSequence.afterOperatorRequest(operationInfo: 1, configAvailable: false)
        XCTAssertTrue(result.resetState)
        XCTAssertEqual(result.actions, [])
    }

    func testOperatorRequestSendsResponseThenConsultOnSuccess() {
        let result = EphemerisUploadSequence.afterOperatorRequest(operationInfo: 1, configAvailable: true)
        XCTAssertTrue(result.resetState)
        XCTAssertEqual(result.actions, [
            .operatorResponse(responseCode: HuaweiResultCode.success.rawValue),
            .parameterConsultRequest,
        ])
    }

    // MARK: - afterParameterConsultResponse

    func testParameterConsultResponseFailsWhenConfigMissing() {
        let result = EphemerisUploadSequence.afterParameterConsultResponse(downloadVersion: 1, config: nil, allFilesExistInZip: true)
        XCTAssertEqual(result.status, 0x5)
        XCTAssertNil(result.startedRequest)
        XCTAssertEqual(result.action, .fileStatusRequest(status: 0x5))
    }

    func testParameterConsultResponseFailsOnVersionMismatch() {
        let config = EphemerisDownloadTagConfig(version: 2, uuid: "u", files: ["a"])
        let result = EphemerisUploadSequence.afterParameterConsultResponse(downloadVersion: 1, config: config, allFilesExistInZip: true)
        XCTAssertEqual(result.status, 0x5)
        XCTAssertNil(result.startedRequest)
    }

    func testParameterConsultResponseFailsWhenFilesDontExistInZip() {
        let config = EphemerisDownloadTagConfig(version: 1, uuid: "u", files: ["a"])
        let result = EphemerisUploadSequence.afterParameterConsultResponse(downloadVersion: 1, config: config, allFilesExistInZip: false)
        XCTAssertEqual(result.status, 0x5)
        XCTAssertNil(result.startedRequest)
    }

    func testParameterConsultResponseSucceeds() {
        let config = EphemerisDownloadTagConfig(version: 1, uuid: "the-uuid", files: ["a", "b"])
        let result = EphemerisUploadSequence.afterParameterConsultResponse(downloadVersion: 1, config: config, allFilesExistInZip: true)
        XCTAssertEqual(result.status, 0x3)
        XCTAssertEqual(result.startedRequest, EphemerisUploadRequest(tagVersion: 1, tagUUID: "the-uuid", tagFiles: ["a", "b"]))
        XCTAssertEqual(result.action, .fileStatusRequest(status: 0x3))
    }

    // MARK: - afterFileSendRequest

    func testFileSendRequestReturnsNilWithoutARequest() {
        XCTAssertNil(EphemerisUploadSequence.afterFileSendRequest(fileType: 1, request: nil))
    }

    func testFileSendRequestFileType0IsUnsupported() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileSendRequest(fileType: 0, request: request)
        XCTAssertEqual(result?.action, .fileListResponse(responseCode: EphemerisUploadError.genericFailure, files: ""))
        XCTAssertNil(result?.updatedRequest)
    }

    func testFileSendRequestFileType1TagVersion0IsUnsupported() {
        let request = EphemerisUploadRequest(tagVersion: 0, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileSendRequest(fileType: 1, request: request)
        XCTAssertEqual(result?.action, .fileListResponse(responseCode: EphemerisUploadError.genericFailure, files: ""))
        XCTAssertNil(result?.updatedRequest)
    }

    func testFileSendRequestFileType1KnownVersionJoinsFiles() {
        for version: Int8 in [1, 2, 3] {
            let request = EphemerisUploadRequest(tagVersion: version, tagUUID: "u", tagFiles: ["a", "b", "c"])
            let result = EphemerisUploadSequence.afterFileSendRequest(fileType: 1, request: request)
            XCTAssertEqual(result?.action, .fileListResponse(responseCode: 0, files: "a;b;c"))
            XCTAssertEqual(result?.updatedRequest, request)
        }
    }

    func testFileSendRequestUnknownTagVersionIsUnsupported() {
        let request = EphemerisUploadRequest(tagVersion: 9, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileSendRequest(fileType: 1, request: request)
        XCTAssertEqual(result?.action, .fileListResponse(responseCode: EphemerisUploadError.genericFailure, files: ""))
    }

    func testFileSendRequestUnknownFileTypeIsUnsupported() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileSendRequest(fileType: 9, request: request)
        XCTAssertEqual(result?.action, .fileListResponse(responseCode: EphemerisUploadError.genericFailure, files: ""))
    }

    // MARK: - afterFileConsultIncomingRequest

    func testFileConsultReturnsNilWithoutARequest() {
        XCTAssertNil(EphemerisUploadSequence.afterFileConsultIncomingRequest(
            request: nil, responseCode: 0, protocolVersion: "1", bitmapEnable: 0,
            transferSize: 1, maxDataSize: 1, timeOut: 1, fileType: 1
        ))
    }

    func testFileConsultErrorResponseCodeCleansUpSilently() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileConsultIncomingRequest(
            request: request, responseCode: 1, protocolVersion: "1", bitmapEnable: 0,
            transferSize: 1, maxDataSize: 1, timeOut: 1, fileType: 1
        )
        XCTAssertNotNil(result)
        XCTAssertNil(result?.action)
        XCTAssertNil(result?.updatedRequest)
    }

    func testFileConsultZeroTransferSizeCleansUpSilently() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileConsultIncomingRequest(
            request: request, responseCode: 0, protocolVersion: "1", bitmapEnable: 0,
            transferSize: 0, maxDataSize: 1, timeOut: 1, fileType: 1
        )
        XCTAssertNotNil(result)
        XCTAssertNil(result?.action)
        XCTAssertNil(result?.updatedRequest)
    }

    func testFileConsultUnrecognizedCombinationCleansUpSilently() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileConsultIncomingRequest(
            request: request, responseCode: 0, protocolVersion: "", bitmapEnable: 0,
            transferSize: 5, maxDataSize: 1, timeOut: 1, fileType: 2
        )
        XCTAssertNotNil(result)
        XCTAssertNil(result?.action)
        XCTAssertNil(result?.updatedRequest)
    }

    func testFileConsultAcceptsFileType1EvenWithNoProtocolVersion() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileConsultIncomingRequest(
            request: request, responseCode: 0, protocolVersion: nil, bitmapEnable: 0,
            transferSize: 5, maxDataSize: 100, timeOut: 1, fileType: 1
        )
        XCTAssertEqual(result?.action, .fileConsultResponse(responseCode: HuaweiResultCode.success.rawValue))
        XCTAssertEqual(result?.updatedRequest?.uploadParameters, EphemerisUploadParameters(
            protocolVersion: nil, bitmapEnable: 0, transferSize: 5, maxDataSize: 100, timeOut: 1, fileType: 1
        ))
    }

    func testFileConsultAcceptsFileType0WithNonEmptyProtocolVersion() {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = EphemerisUploadSequence.afterFileConsultIncomingRequest(
            request: request, responseCode: 0, protocolVersion: "1.0", bitmapEnable: 0,
            transferSize: 5, maxDataSize: 100, timeOut: 1, fileType: 0
        )
        XCTAssertEqual(result?.action, .fileConsultResponse(responseCode: HuaweiResultCode.success.rawValue))
    }

    // MARK: - afterSingleFileIncomingRequest

    func testSingleFileIncomingRequestNoRequestReturnsNothing() throws {
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: nil, filename: "a", fileData: [0x01])
        XCTAssertNil(result.action)
        XCTAssertNil(result.updatedRequest)
    }

    func testSingleFileIncomingRequestNoUploadParametersCleansUpSilently() throws {
        let request = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: [0x01])
        XCTAssertNil(result.action)
        XCTAssertNil(result.updatedRequest)
    }

    private func requestWithParameters(fileType: Int8, tagFiles: [String] = ["a", "b"]) -> EphemerisUploadRequest {
        EphemerisUploadRequest(
            tagVersion: 1, tagUUID: "u", tagFiles: tagFiles,
            uploadParameters: EphemerisUploadParameters(protocolVersion: "1", bitmapEnable: 0, transferSize: 10, maxDataSize: 100, timeOut: 5, fileType: fileType)
        )
    }

    func testSingleFileIncomingRequestUnknownFilenameSendsErrorAndCleansUp() throws {
        let request = requestWithParameters(fileType: 1)
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "not-in-list", fileData: [0x01])
        XCTAssertEqual(result.action, .singleFileInfoResponse(responseCode: EphemerisUploadError.genericFailure, fileSize: 0, crc: 0))
        XCTAssertNil(result.updatedRequest)
    }

    func testSingleFileIncomingRequestEmptyFilenameSendsErrorAndCleansUp() throws {
        let request = requestWithParameters(fileType: 1)
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "", fileData: [0x01])
        XCTAssertEqual(result.action, .singleFileInfoResponse(responseCode: EphemerisUploadError.genericFailure, fileSize: 0, crc: 0))
        XCTAssertNil(result.updatedRequest)
    }

    func testSingleFileIncomingRequestThrowsWhenFileReadFails() {
        // This is the confirmed upstream NullPointerException hazard.
        let request = requestWithParameters(fileType: 1)
        XCTAssertThrowsError(
            try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: nil)
        )
    }

    func testSingleFileIncomingRequestThrowsWhenFileReadReturnsEmptyData() {
        let request = requestWithParameters(fileType: 1)
        XCTAssertThrowsError(
            try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: [])
        )
    }

    func testSingleFileIncomingRequestFileType0IsUnsupportedDespiteSuccessfulRead() throws {
        let request = requestWithParameters(fileType: 0)
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: [0x5A])
        XCTAssertEqual(result.action, .singleFileInfoResponse(responseCode: EphemerisUploadError.genericFailure, fileSize: 0, crc: 0))
        XCTAssertEqual(result.updatedRequest?.processedFiles, ["a"])
    }

    func testSingleFileIncomingRequestFileType1ComputesSizeAndCRC() throws {
        let request = requestWithParameters(fileType: 1)
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: [0x5A])
        // HuaweiCRC16.compute([0x5A], initial: 0x0000) == 0xFBBF (FramingTests.swift).
        XCTAssertEqual(result.action, .singleFileInfoResponse(responseCode: 0, fileSize: 1, crc: Int16(bitPattern: 0xFBBF)))
        XCTAssertEqual(result.updatedRequest?.currentFileData, [0x5A])
        XCTAssertEqual(result.updatedRequest?.currentFileName, "a")
        XCTAssertEqual(result.updatedRequest?.processedFiles, ["a"])
    }

    func testSingleFileIncomingRequestCRCZeroIsTreatedAsFailureEvenOnSuccessfulRead() throws {
        // HuaweiCRC16.compute([0x00], initial: 0x0000) == 0x0000 -- a real
        // byte sequence whose correctly-computed CRC genuinely is zero,
        // which upstream's own `crc == 0` check then treats identically
        // to a read failure.
        let request = requestWithParameters(fileType: 1)
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: [0x00])
        XCTAssertEqual(result.action, .singleFileInfoResponse(responseCode: EphemerisUploadError.genericFailure, fileSize: 0, crc: 0))
    }

    func testSingleFileIncomingRequestUnrecognizedFileTypeFallsThroughToFailure() throws {
        let request = requestWithParameters(fileType: 9)
        let result = try EphemerisUploadSequence.afterSingleFileIncomingRequest(request: request, filename: "a", fileData: [0x5A])
        XCTAssertEqual(result.action, .singleFileInfoResponse(responseCode: EphemerisUploadError.genericFailure, fileSize: 0, crc: 0))
    }

    // MARK: - afterDataRequestIncomingRequest

    func testDataRequestReturnsNilWithoutARequestOrParameters() throws {
        XCTAssertNil(try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: nil, fileName: "a", offset: 0, deviceMacAddress: "AA:BB"))
        let requestWithoutParams = EphemerisUploadRequest(tagVersion: 1, tagUUID: "u", tagFiles: ["a"])
        XCTAssertNil(try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: requestWithoutParams, fileName: "a", offset: 0, deviceMacAddress: "AA:BB"))
    }

    func testDataRequestReturnsNilForSentinelOffsetOrMissingFilename() throws {
        var request = requestWithParameters(fileType: 1)
        request.currentFileName = "a"
        request.currentFileData = [0x01]
        XCTAssertNil(try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "a", offset: -1, deviceMacAddress: "AA:BB"))
        XCTAssertNil(try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: nil, offset: 0, deviceMacAddress: "AA:BB"))
        XCTAssertNil(try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "", offset: 0, deviceMacAddress: "AA:BB"))
    }

    func testDataRequestThrowsWhenCurrentFileNameIsNil() {
        // This is the second, less-certain upstream hazard.
        let request = requestWithParameters(fileType: 1)
        XCTAssertThrowsError(
            try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "a", offset: 0, deviceMacAddress: "AA:BB")
        )
    }

    func testDataRequestReturnsNilWhenFileNameDoesNotMatchCurrentFileName() throws {
        var request = requestWithParameters(fileType: 1)
        request.currentFileName = "a"
        request.currentFileData = [0x01]
        XCTAssertNil(try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "b", offset: 0, deviceMacAddress: "AA:BB"))
    }

    func testDataRequestFileType0IsUnsupportedAndSendsNoChunk() throws {
        var request = requestWithParameters(fileType: 0)
        request.currentFileName = "a"
        request.currentFileData = [0x01, 0x02, 0x03]
        let result = try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "a", offset: 0, deviceMacAddress: "AA:BB:CC")
        XCTAssertEqual(result?.dataRequestAction, .dataRequestResponse(responseCode: EphemerisUploadError.genericFailure, filename: "", offset: 0))
        XCTAssertNil(result?.chunkAction)
    }

    func testDataRequestUnsupportedFileTypeIsAnError() throws {
        var request = requestWithParameters(fileType: 9)
        request.currentFileName = "a"
        request.currentFileData = [0x01]
        let result = try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "a", offset: 0, deviceMacAddress: "AA:BB")
        XCTAssertEqual(result?.dataRequestAction, .dataRequestResponse(responseCode: EphemerisUploadError.genericFailure, filename: "", offset: 0))
        XCTAssertNil(result?.chunkAction)
    }

    func testDataRequestFileType1BuildsHexDigestFilenameAndChunk() throws {
        var request = requestWithParameters(fileType: 1)
        request.uploadParameters?.transferSize = 10
        request.uploadParameters?.maxDataSize = 100
        request.currentFileName = "myfile.bin"
        request.currentFileData = Array(repeating: UInt8(0xAB), count: 25)

        let result = try EphemerisUploadSequence.afterDataRequestIncomingRequest(
            request: request, fileName: "myfile.bin", offset: 0, deviceMacAddress: "AA:BB:CC:DD:EE:FF"
        )

        // sha256("AABBCCDDEEFF") uppercase hex, confirmed independently.
        let expectedDigest = "DF61EA1E163464E038A5C494D616600279E639105DC77408A7F3CAB4747EEAB0"
        XCTAssertEqual(result?.dataRequestAction, .dataRequestResponse(
            responseCode: HuaweiResultCode.success.rawValue,
            filename: expectedDigest + "myfile.bin",
            offset: 0
        ))
        // dataSize = min(25 - 0, 100) = 25; packetsCount = ceil(25/10) = 3.
        XCTAssertEqual(result?.chunkAction, .fileUploadChunk(
            chunk: Array(repeating: UInt8(0xAB), count: 25),
            transferSize: 10,
            packetsCount: 3
        ))
    }

    func testDataRequestChunkRespectsOffsetAndMaxDataSize() throws {
        var request = requestWithParameters(fileType: 1)
        request.uploadParameters?.transferSize = 4
        request.uploadParameters?.maxDataSize = 5
        request.currentFileName = "f"
        request.currentFileData = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]

        let result = try EphemerisUploadSequence.afterDataRequestIncomingRequest(
            request: request, fileName: "f", offset: 3, deviceMacAddress: "AA"
        )
        // dataSize = min(10 - 3, 5) = 5; packetsCount = ceil(5/4) = 2.
        XCTAssertEqual(result?.chunkAction, .fileUploadChunk(chunk: [3, 4, 5, 6, 7], transferSize: 4, packetsCount: 2))
    }

    func testDataRequestThrowsWhenCurrentFileDataMissingDespiteNameMatch() {
        var request = requestWithParameters(fileType: 1)
        request.currentFileName = "a"
        request.currentFileData = nil
        XCTAssertThrowsError(
            try EphemerisUploadSequence.afterDataRequestIncomingRequest(request: request, fileName: "a", offset: 0, deviceMacAddress: "AA")
        )
    }

    // MARK: - afterFileUploadResponse

    func testFileUploadResponseKeepsRequestOnSuccess() {
        let request = requestWithParameters(fileType: 1)
        XCTAssertEqual(
            EphemerisUploadSequence.afterFileUploadResponse(request: request, responseCode: HuaweiResultCode.success.rawValue),
            request
        )
    }

    func testFileUploadResponseCleansUpOnFailure() {
        let request = requestWithParameters(fileType: 1)
        XCTAssertNil(EphemerisUploadSequence.afterFileUploadResponse(request: request, responseCode: EphemerisUploadError.genericFailure))
    }

    // MARK: - afterFileDoneRequest

    func testFileDoneRequestAlwaysAcksSuccess() {
        let request = requestWithParameters(fileType: 1)
        let result = EphemerisUploadSequence.afterFileDoneRequest(request: request)
        XCTAssertEqual(result.action, .uploadDoneResponse(responseCode: HuaweiResultCode.success.rawValue))
    }

    func testFileDoneRequestKeepsRequestUntilAllFilesProcessed() {
        var request = requestWithParameters(fileType: 1, tagFiles: ["a", "b"])
        request.processedFiles = ["a"]
        let result = EphemerisUploadSequence.afterFileDoneRequest(request: request)
        XCTAssertNotNil(result.updatedRequest)
        XCTAssertNil(result.updatedRequest?.currentFileName)
    }

    func testFileDoneRequestDropsRequestOnceAllFilesProcessed() {
        var request = requestWithParameters(fileType: 1, tagFiles: ["a", "b"])
        request.processedFiles = ["a", "b"]
        let result = EphemerisUploadSequence.afterFileDoneRequest(request: request)
        XCTAssertNil(result.updatedRequest)
    }
}
