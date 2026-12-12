// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for FileUpload.java. Payload hex
// vectors were computed independently with a small Python TLV
// encoder; parse tests build their input TLVs directly with
// HuaweiTLV.put(...), which is non-circular here since those tests
// exercise parsing, never serialization.

import XCTest
@testable import AntipodeProtocol

final class FileUploadPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(FileUploadService.id, 0x28)
        XCTAssertEqual(FileInfoSendRequest.commandId, 0x02)
        XCTAssertEqual(FileHashSendRequest.commandId, 0x03)
        XCTAssertEqual(FileUploadConsultAckRequest.commandId, 0x04)
        XCTAssertEqual(FileUploadCommand.fileNextChunkParams.rawValue, 0x05)
        XCTAssertEqual(FileUploadCommand.fileNextChunkSend.rawValue, 0x06)
        XCTAssertEqual(FileUploadResultRequest.commandId, 0x07)
        XCTAssertEqual(FileUploadCommand.fileUploadDeviceResponse.rawValue, 0x08)
    }

    func testFiletypeConstants() {
        XCTAssertEqual(FileUploadFiletype.watchface, 1)
        XCTAssertEqual(FileUploadFiletype.music, 2)
        XCTAssertEqual(FileUploadFiletype.backgroundImage, 3)
        XCTAssertEqual(FileUploadFiletype.app, 6)
        XCTAssertEqual(FileUploadFiletype.firmware, 7)
    }

    // MARK: - FileInfoSend

    func testFileInfoSendPayloadPlainFile() throws {
        let hex = try FileInfoSendRequest.payload(
            fileName: "test.bin",
            fileSize: 100,
            fileType: FileUploadFiletype.music
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0108746573742e62696e020400000064030102")
    }

    func testFileInfoSendPayloadWatchfaceSplitsFileName() throws {
        let hex = try FileInfoSendRequest.payload(
            fileName: "myface_v2",
            fileSize: 1000,
            fileType: FileUploadFiletype.watchface
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01096d79666163655f76320204000003e803010105066d796661636506027632")
    }

    func testFileInfoSendPayloadWatchfaceWithNoUnderscoreThrows() {
        XCTAssertThrowsError(try FileInfoSendRequest.payload(
            fileName: "noversion",
            fileSize: 1,
            fileType: FileUploadFiletype.watchface
        )) { error in
            XCTAssertTrue(error is InvalidWatchfaceFileNameError)
        }
    }

    func testFileInfoSendPayloadWithPackageBlock() throws {
        let hex = try FileInfoSendRequest.payload(
            fileName: "test.bin",
            fileSize: 100,
            fileType: FileUploadFiletype.music,
            srcPackage: "src.pkg",
            dstPackage: "dst.pkg",
            srcFingerprint: "srcfp",
            dstFingerprint: "dstfp"
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(
            hex,
            "0108746573742e62696e02040000006403010208077372632e706b6709076473742e706b670a000b0573726366700c056473746670"
        )
    }

    func testFileInfoSendPayloadOmitsPackageBlockWhenOnlyOnePackageGiven() throws {
        // Matches upstream's own `srcPackage != null && dstPackage !=
        // null` guard -- only one of the two is not enough.
        let hex = try FileInfoSendRequest.payload(
            fileName: "test.bin",
            fileSize: 100,
            fileType: FileUploadFiletype.music,
            srcPackage: "src.pkg",
            dstPackage: nil
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0108746573742e62696e020400000064030102")
    }

    func testFileInfoSendResponseParse() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue)
        XCTAssertEqual(try FileInfoSendResponse.parse(tlv), HuaweiResultCode.success.rawValue)
    }

    func testFileInfoSendResponseThrowsOnMissingTag() {
        XCTAssertThrowsError(try FileInfoSendResponse.parse(HuaweiTLV()))
    }

    // MARK: - FileHashSend

    func testFileHashSendPayload() {
        let hex = FileHashSendRequest.payload(fileId: 5, hash: [0xAA, 0xBB, 0xCC])
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0101050303aabbcc")
    }

    func testFileHashSendResponseParse() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x05))
        XCTAssertEqual(try FileHashSendResponse.parse(tlv), 5)
    }

    func testFileHashSendResponseThrowsOnMissingTag() {
        XCTAssertThrowsError(try FileHashSendResponse.parse(HuaweiTLV()))
    }

    // MARK: - FileUploadConsultAck

    func testFileUploadConsultAckPayloadWithoutNoEncryption() {
        let hex = FileUploadConsultAckRequest.payload(fileId: 7, noEncryption: false)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0010107")
    }

    func testFileUploadConsultAckPayloadWithNoEncryption() {
        let hex = FileUploadConsultAckRequest.payload(fileId: 7, noEncryption: true)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0010107090101")
    }

    func testFileUploadConsultAckResponseParseFull() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(3))
            .put(0x02, "1.0")
            .put(0x03, Int32(500))
            .put(0x04, Int32(1))
            .put(0x05, Int32(1024))
            .put(0x06, Int32(2048))
            .put(0x07, Int32(50))
            .put(0x08, Int32(999))
            .put(0x09, UInt8(1))
        let params = try FileUploadConsultAckResponse.parse(tlv)
        XCTAssertEqual(params, FileUploadParams(
            fileId: 3,
            protocolVersion: "1.0",
            appWaitTime: 500,
            bitmapEnable: 1,
            unitSize: 1024,
            maxApplyDataSize: 2048,
            interval: 50,
            receivedFileSize: 999,
            noEncrypt: 1
        ))
    }

    func testFileUploadConsultAckResponseParseOmitsNoEncryptWhenAbsent() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(3))
            .put(0x02, "1.0")
            .put(0x03, Int32(500))
            .put(0x04, Int32(1))
            .put(0x05, Int32(1024))
            .put(0x06, Int32(2048))
            .put(0x07, Int32(50))
            .put(0x08, Int32(999))
        let params = try FileUploadConsultAckResponse.parse(tlv)
        XCTAssertEqual(params.noEncrypt, 0)
    }

    // MARK: - FileNextChunkParams

    func testFileNextChunkParamsParse() throws {
        let tlv = HuaweiTLV().put(0x02, Int32(4096)).put(0x03, Int32(512))
        let result = try FileNextChunkParams.parse(tlv)
        XCTAssertEqual(result, FileNextChunkParams(bytesUploaded: 4096, nextChunkSize: 512))
    }

    func testFileNextChunkParamsThrowsOnMissingTag() {
        XCTAssertThrowsError(try FileNextChunkParams.parse(HuaweiTLV()))
    }

    // MARK: - FileUploadResult

    func testFileUploadResultPayload() {
        let hex = FileUploadResultRequest.payload(fileId: 9)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0010109")
    }

    func testFileUploadResultResponseParse() throws {
        let tlv = HuaweiTLV().put(0x02, UInt8(1))
        XCTAssertEqual(try FileUploadResultResponse.parse(tlv), 1)
    }

    func testFileUploadResultResponseThrowsOnMissingTag() {
        XCTAssertThrowsError(try FileUploadResultResponse.parse(HuaweiTLV()))
    }

    // MARK: - FileUploadDeviceResponse

    func testFileUploadDeviceResponseParseFull() {
        let tlv = HuaweiTLV().put(0x01, UInt8(4)).put(huaweiResultCodeTag, Int32(0))
        let result = FileUploadDeviceResponse.parse(tlv)
        XCTAssertEqual(result, FileUploadDeviceResponse(fileId: 4, code: 0))
    }

    func testFileUploadDeviceResponseParseDefaultsWhenMissing() {
        // The whole point of this packet: both fields default rather
        // than throw when absent, since `parse` isn't `throws` here.
        let result = FileUploadDeviceResponse.parse(HuaweiTLV())
        XCTAssertEqual(result, FileUploadDeviceResponse(fileId: 0, code: 0))
    }
}
