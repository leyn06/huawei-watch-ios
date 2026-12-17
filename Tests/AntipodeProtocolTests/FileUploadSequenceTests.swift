import XCTest
@testable import AntipodeProtocol

final class FileUploadSequenceTests: XCTestCase {

    // MARK: - afterInfoSendResponse

    func testInfoSendSuccessReturnsNoAction() {
        XCTAssertNil(FileUploadSequence.afterInfoSendResponse(result: HuaweiResultCode.success.rawValue))
    }

    func testInfoSendNonSuccessAborts() {
        XCTAssertEqual(
            FileUploadSequence.afterInfoSendResponse(result: 0),
            .abort(code: 0)
        )
        XCTAssertEqual(
            FileUploadSequence.afterInfoSendResponse(result: -1),
            .abort(code: -1)
        )
        // Upstream's own check is a strict `!= 100000`, not the
        // broader `isKnownSuccess` other services use elsewhere in
        // this project (see ResultCode.swift) -- a value some other
        // service would treat as success (e.g. Weather's 0x186A3)
        // still aborts here.
        XCTAssertEqual(
            FileUploadSequence.afterInfoSendResponse(result: HuaweiResultCode.weatherAlternateSuccess.rawValue),
            .abort(code: HuaweiResultCode.weatherAlternateSuccess.rawValue)
        )
    }

    // MARK: - afterHashSendAssigned

    func testHashSendAssignedAlwaysSendsHash() {
        XCTAssertEqual(
            FileUploadSequence.afterHashSendAssigned(fileId: 7),
            .sendHash(fileId: 7)
        )
    }

    // MARK: - afterConsultAck

    func testConsultAckUsesCallerSuppliedFileIdNotParamsFileId() {
        // `params.fileId` deliberately differs from the caller-supplied
        // `fileId` here, to confirm the action carries the latter --
        // matching upstream's own use of `getFileUploadInfo().getFileId()`
        // rather than `resp.fileUploadParams.file_id`.
        var params = FileUploadParams()
        params.fileId = 99
        params.noEncrypt = 0

        let action = FileUploadSequence.afterConsultAck(fileId: 7, params: params)
        guard case let .sendConsultAck(fileId, noEncryption, returnedParams) = action else {
            return XCTFail("expected .sendConsultAck")
        }
        XCTAssertEqual(fileId, 7)
        XCTAssertFalse(noEncryption)
        XCTAssertEqual(returnedParams, params)
    }

    func testConsultAckEchoesNoEncryptVerbatimNotInverted() {
        // `no_encrypt == 0` ("encryption on") must map to `noEncryption
        // == false`; any nonzero value ("no encryption") must map to
        // `true` -- a straight `!= 0` echo of the watch's own flag, not
        // `HuaweiUploadManager.FileUploadInfo.getEncrypt()`'s different
        // `no_encrypt == 0` check (which nothing in this handshake path
        // actually calls).
        var paramsEncrypted = FileUploadParams()
        paramsEncrypted.noEncrypt = 0
        guard case let .sendConsultAck(_, noEncryptionEncrypted, _) =
            FileUploadSequence.afterConsultAck(fileId: 1, params: paramsEncrypted) else {
            return XCTFail("expected .sendConsultAck")
        }
        XCTAssertFalse(noEncryptionEncrypted)

        var paramsUnencrypted = FileUploadParams()
        paramsUnencrypted.noEncrypt = 1
        guard case let .sendConsultAck(_, noEncryptionUnencrypted, _) =
            FileUploadSequence.afterConsultAck(fileId: 1, params: paramsUnencrypted) else {
            return XCTFail("expected .sendConsultAck")
        }
        XCTAssertTrue(noEncryptionUnencrypted)
    }

    // MARK: - afterNextChunkParams

    func testNextChunkParamsCarriesPositionAndSize() {
        let params = FileNextChunkParams(bytesUploaded: 1024, nextChunkSize: 4096)
        XCTAssertEqual(
            FileUploadSequence.afterNextChunkParams(params),
            .sendNextChunk(bytesUploaded: 1024, nextChunkSize: 4096)
        )
    }

    // MARK: - afterUploadResult

    func testUploadResultAlwaysSendsAckRegardlessOfStatus() {
        // Upstream sends `SendFileUploadComplete` unconditionally here
        // -- `status` is parsed but never branched on before the ack
        // goes out, for any byte value.
        for status: UInt8 in [0, 1, 255] {
            XCTAssertEqual(
                FileUploadSequence.afterUploadResult(fileId: 3, status: status),
                .sendUploadResultAck(fileId: 3, status: status)
            )
        }
    }

    // MARK: - afterDeviceError

    func testDeviceErrorReportsFileIdAndCode() {
        let response = FileUploadDeviceResponse(fileId: 5, code: 42)
        XCTAssertEqual(
            FileUploadSequence.afterDeviceError(response),
            .reportDeviceError(fileId: 5, code: 42)
        )
    }
}
