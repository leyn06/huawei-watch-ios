// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for EphemerisFileUpload.java.
// Test vectors below were computed independently with a Python TLV
// encoder.

import XCTest
@testable import AntipodeProtocol

final class EphemerisFileUploadPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(EphemerisFileUploadService.id, 0x1C)
        XCTAssertEqual(FileListResponse.commandId, 0x01)
        XCTAssertEqual(FileConsultResponse.commandId, 0x02)
        XCTAssertEqual(QuerySingleFileInfoResponse.commandId, 0x03)
        XCTAssertEqual(DataRequestResponse.commandId, 0x04)
        XCTAssertEqual(FileNextChunkSend.commandId, 0x05)
        XCTAssertEqual(UploadDoneResponse.commandId, 0x06)
    }

    // MARK: - FileList

    func testFileListIncomingRequestSignExtendsFileTypeAndDefaultsProductId() throws {
        let tlv = try HuaweiTLV().parse([0x02, 0x01, 0x05])
        let request = try FileListIncomingRequest.parse(tlv)
        XCTAssertEqual(request.fileType, 5)
        XCTAssertEqual(request.productId, "")
    }

    func testFileListIncomingRequestWithProductIdAndHighByteFileType() throws {
        let tlv = try HuaweiTLV().parse([0x02, 0x01, 0xC8, 0x03, 0x02, 0x41, 0x42])
        let request = try FileListIncomingRequest.parse(tlv)
        XCTAssertEqual(request.fileType, Int8(bitPattern: 0xC8)) // -56
        XCTAssertEqual(request.productId, "AB")
    }

    func testFileListResponsePayloadSuccess() {
        XCTAssertEqual(
            FileListResponse.payload(responseCode: 0, files: "a.bin,b.bin"),
            [0x01, 0x0B, 0x61, 0x2E, 0x62, 0x69, 0x6E, 0x2C, 0x62, 0x2E, 0x62, 0x69, 0x6E]
        )
    }

    func testFileListResponsePayloadError() {
        XCTAssertEqual(
            FileListResponse.payload(responseCode: 12345, files: "ignored"),
            [0x7F, 0x04, 0x00, 0x00, 0x30, 0x39]
        )
    }

    // MARK: - FileConsult

    func testFileConsultIncomingRequestAllFieldsPresent() throws {
        let tlv = try HuaweiTLV().parse([
            0x7F, 0x04, 0x00, 0x00, 0x00, 0x00,
            0x01, 0x03, 0x31, 0x2E, 0x30,
            0x02, 0x01, 0x01,
            0x03, 0x02, 0x01, 0xF4,
            0x04, 0x04, 0x00, 0x00, 0x10, 0x00,
            0x05, 0x02, 0x00, 0x1E,
            0x06, 0x01, 0x02,
        ])
        let request = try FileConsultIncomingRequest.parse(tlv)
        XCTAssertEqual(request.responseCode, 0)
        XCTAssertEqual(request.protocolVersion, "1.0")
        XCTAssertEqual(request.bitmapEnable, 1)
        XCTAssertEqual(request.transferSize, 500)
        XCTAssertEqual(request.maxDataSize, 4096)
        XCTAssertEqual(request.timeOut, 30)
        XCTAssertEqual(request.fileType, 2)
    }

    func testFileConsultIncomingRequestAllFieldsAbsentUseDefaults() throws {
        let tlv = try HuaweiTLV().parse([])
        let request = try FileConsultIncomingRequest.parse(tlv)
        XCTAssertEqual(request.responseCode, 0)
        XCTAssertNil(request.protocolVersion)
        XCTAssertEqual(request.bitmapEnable, 0)
        XCTAssertEqual(request.transferSize, 0)
        XCTAssertEqual(request.maxDataSize, 0)
        XCTAssertEqual(request.timeOut, 0)
        XCTAssertEqual(request.fileType, 0)
    }

    func testFileConsultResponsePayload() {
        XCTAssertEqual(FileConsultResponse.payload(responseCode: 0), [0x7F, 0x04, 0x00, 0x00, 0x00, 0x00])
    }

    // MARK: - QuerySingleFileInfo

    func testQuerySingleFileInfoIncomingRequest() throws {
        let tlv = try HuaweiTLV().parse([
            0x7F, 0x04, 0x00, 0x00, 0x00, 0x00,
            0x01, 0x08, 0x66, 0x69, 0x6C, 0x65, 0x2E, 0x62, 0x69, 0x6E,
        ])
        let request = try QuerySingleFileInfoIncomingRequest.parse(tlv)
        XCTAssertEqual(request.responseCode, 0)
        XCTAssertEqual(request.fileName, "file.bin")
    }

    func testQuerySingleFileInfoIncomingRequestDefaults() throws {
        let tlv = try HuaweiTLV().parse([])
        let request = try QuerySingleFileInfoIncomingRequest.parse(tlv)
        XCTAssertEqual(request.responseCode, 0)
        XCTAssertNil(request.fileName)
    }

    func testQuerySingleFileInfoResponseSuccess() {
        XCTAssertEqual(
            QuerySingleFileInfoResponse.payload(responseCode: 0, fileSize: 1024, crc: 300),
            [0x02, 0x04, 0x00, 0x00, 0x04, 0x00, 0x03, 0x02, 0x01, 0x2C]
        )
    }

    func testQuerySingleFileInfoResponseError() {
        XCTAssertEqual(
            QuerySingleFileInfoResponse.payload(responseCode: 99, fileSize: 0, crc: 0),
            [0x7F, 0x04, 0x00, 0x00, 0x00, 0x63]
        )
    }

    // MARK: - DataRequest

    func testDataRequestIncomingRequestAllFieldsPresent() throws {
        let tlv = try HuaweiTLV().parse([
            0x7F, 0x04, 0x00, 0x00, 0x00, 0x00,
            0x01, 0x05, 0x66, 0x2E, 0x62, 0x69, 0x6E,
            0x02, 0x04, 0x00, 0x00, 0x00, 0x64,
            0x03, 0x04, 0x00, 0x00, 0x00, 0xC8,
            0x04, 0x01, 0x0F,
        ])
        let request = try DataRequestIncomingRequest.parse(tlv)
        XCTAssertEqual(request.responseCode, 0)
        XCTAssertEqual(request.fileName, "f.bin")
        XCTAssertEqual(request.offset, 100)
        XCTAssertEqual(request.len, 200)
        XCTAssertEqual(request.bitmap, 0x0F)
    }

    func testDataRequestIncomingRequestDefaultsIncludingBitmapSentinel() throws {
        let tlv = try HuaweiTLV().parse([])
        let request = try DataRequestIncomingRequest.parse(tlv)
        XCTAssertEqual(request.responseCode, 0)
        XCTAssertNil(request.fileName)
        XCTAssertEqual(request.offset, -1)
        XCTAssertEqual(request.len, -1)
        XCTAssertEqual(request.bitmap, Int8(bitPattern: 0xFF)) // -1
    }

    func testDataRequestResponseSuccessIncludesFilenameAndOffset() {
        XCTAssertEqual(
            DataRequestResponse.payload(responseCode: HuaweiResultCode.success.rawValue, filename: "f.bin", offset: 42),
            [0x7F, 0x04, 0x00, 0x01, 0x86, 0xA0, 0x02, 0x05, 0x66, 0x2E, 0x62, 0x69, 0x6E, 0x03, 0x04, 0x00, 0x00, 0x00, 0x2A]
        )
    }

    func testDataRequestResponseErrorOmitsFilenameAndOffset() {
        XCTAssertEqual(
            DataRequestResponse.payload(responseCode: 5, filename: "ignored", offset: 999),
            [0x7F, 0x04, 0x00, 0x00, 0x00, 0x05]
        )
    }

    // MARK: - UploadData

    func testFileNextChunkSendPayloadIsEmpty() {
        XCTAssertEqual(FileNextChunkSend.payload(), [])
    }

    func testUploadDataResponseParsesResponseCode() throws {
        let tlv = try HuaweiTLV().parse([0x7F, 0x04, 0x00, 0x01, 0x86, 0xA0])
        let response = try UploadDataResponse.parse(tlv)
        XCTAssertEqual(response.responseCode, HuaweiResultCode.success.rawValue)
    }

    func testUploadDataResponseThrowsWhenResponseCodeMissing() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try UploadDataResponse.parse(tlv))
    }

    // MARK: - UploadDone

    func testUploadDoneIncomingRequestSignExtends() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0xC8])
        let request = try UploadDoneIncomingRequest.parse(tlv)
        XCTAssertEqual(request.uploadResult, Int8(bitPattern: 0xC8)) // -56
    }

    func testUploadDoneIncomingRequestThrowsWhenMissing() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try UploadDoneIncomingRequest.parse(tlv))
    }

    func testUploadDoneResponsePayload() {
        XCTAssertEqual(UploadDoneResponse.payload(responseCode: 0), [0x7F, 0x04, 0x00, 0x00, 0x00, 0x00])
    }
}
