// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class FileDownload0APacketsTests: XCTestCase {
    // MARK: - FileDownloadInit

    func testDebugFilesRequestSerializesEmpty() {
        let tlv = FileDownload0AInitRequest.debugFiles.serialize()
        XCTAssertFalse(tlv.contains(0x02))
    }

    func testSleepFilesRequestNestsStartAndEndTime() throws {
        let tlv = FileDownload0AInitRequest.sleepFiles(startTime: 100, endTime: 200).serialize()

        XCTAssertEqual(try tlv.byte(0x02), 0x01)
        let inner = try tlv.object(0x83)
        XCTAssertEqual(try inner.int32(0x04), 100)
        XCTAssertEqual(try inner.int32(0x05), 200)
    }

    func testGpsFileRequestNestsWorkoutIdTwoLevelsDeep() throws {
        let tlv = FileDownload0AInitRequest.gpsFile(workoutId: 42).serialize()

        XCTAssertEqual(try tlv.byte(0x02), 0x02)
        let inner86 = try tlv.object(0x86)
        XCTAssertEqual(try inner86.byte(0x07), 0x01)
        let inner88 = try inner86.object(0x88)
        XCTAssertEqual(try inner88.int16(0x09), 42)
    }

    func testRriFileRequestNestsStartAndEndTime() throws {
        let tlv = FileDownload0AInitRequest.rriFile(startTime: 10, endTime: 20).serialize()

        XCTAssertEqual(try tlv.byte(0x02), 0x04)
        let inner = try tlv.object(0x8F)
        XCTAssertEqual(try inner.int32(0x10), 10)
        XCTAssertEqual(try inner.int32(0x11), 20)
    }

    func testInitResponseSplitsFileNamesOnSemicolon() throws {
        let tlv = HuaweiTLV().put(0x01, "a.bin;b.bin;c.bin")
        let response = try FileDownload0AInitResponse(tlv: tlv)
        XCTAssertEqual(response.fileNames, ["a.bin", "b.bin", "c.bin"])
    }

    func testInitResponseFallsBackToNestedGpsPath() throws {
        let namesTlv = HuaweiTLV().put(0x0D, "gps1.bin;gps2.bin")
        let inner8B = HuaweiTLV().put(0x8C, object: namesTlv)
        let tlv = HuaweiTLV().put(0x8B, object: inner8B)

        let response = try FileDownload0AInitResponse(tlv: tlv)
        XCTAssertEqual(response.fileNames, ["gps1.bin", "gps2.bin"])
    }

    // MARK: - FileParameters

    func testFileParametersRequestEmptyForDebug() {
        let tlv = FileDownload0AFileParametersRequest(fileType: 0x00).serialize()
        XCTAssertFalse(tlv.contains(0x06))
        XCTAssertFalse(tlv.contains(0x07))
    }

    func testFileParametersRequestAddsExtraTagForFileType2() throws {
        let tlv = FileDownload0AFileParametersRequest(fileType: 0x02).serialize()
        XCTAssertEqual(try tlv.byte(0x06), 0x02)
        XCTAssertEqual(try tlv.byte(0x07), 0x03)
    }

    func testFileParametersRequestOmitsExtraTagForOtherTypes() throws {
        let tlv = FileDownload0AFileParametersRequest(fileType: 0x01).serialize()
        XCTAssertEqual(try tlv.byte(0x06), 0x01)
        XCTAssertFalse(tlv.contains(0x07))
    }

    func testFileParametersResponseParsesAllFields() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "1.0.0")
            .put(0x02, true)
            .put(0x03, Int16(512))
            .put(0x04, Int16(1024))
            .put(0x05, Int16(5000))

        let response = try FileDownload0AFileParametersResponse(tlv: tlv)
        XCTAssertEqual(response.version, "1.0.0")
        XCTAssertTrue(response.unknown)
        XCTAssertEqual(response.packetSize, 512)
        XCTAssertEqual(response.maxBlockSize, 1024)
        XCTAssertEqual(response.timeout, 5000)
    }

    // MARK: - FileInfo

    func testFileInfoRequestSerializesFileName() throws {
        let tlv = FileDownload0AFileInfoRequest(fileName: "sleep.bin").serialize()
        XCTAssertEqual(try tlv.string(0x01), "sleep.bin")
    }

    func testFileInfoResponseFieldsAreNilWhenAbsent() throws {
        let response = try FileDownload0AFileInfoResponse(tlv: HuaweiTLV())
        XCTAssertNil(response.fileLength)
        XCTAssertNil(response.transferType)
        XCTAssertNil(response.fileCreateTime)
        XCTAssertNil(response.unknown)
    }

    func testFileInfoResponseParsesPresentFields() throws {
        let tlv = HuaweiTLV()
            .put(0x02, Int32(4096))
            .put(0x04, UInt8(1))
            .put(0x05, Int32(1_700_000_000))
            .put(0x06, UInt8(0))

        let response = try FileDownload0AFileInfoResponse(tlv: tlv)
        XCTAssertEqual(response.fileLength, 4096)
        XCTAssertEqual(response.transferType, 1)
        XCTAssertEqual(response.fileCreateTime, 1_700_000_000)
        XCTAssertEqual(response.unknown, 0)
    }

    // MARK: - RequestBlock

    func testRequestBlockRequestSerializesAllFields() throws {
        let tlv = FileDownload0ARequestBlockRequest(fileName: "sleep.bin", offset: 128, size: 256).serialize()
        XCTAssertEqual(try tlv.string(0x01), "sleep.bin")
        XCTAssertEqual(try tlv.int32(0x02), 128)
        XCTAssertEqual(try tlv.int32(0x03), 256)
    }

    func testRequestBlockResponseOkParsesFilenameAndOffset() throws {
        let tlv = HuaweiTLV()
            .put(huaweiResultCodeTag, Int32(0x000186A0))
            .put(0x01, "sleep.bin")
            .put(0x02, Int32(512))

        let response = try FileDownload0ARequestBlockResponse(tlv: tlv)
        XCTAssertTrue(response.isOk)
        XCTAssertEqual(response.filename, "sleep.bin")
        XCTAssertEqual(response.offset, 512)
    }

    func testRequestBlockResponseOkDefaultsOffsetToZeroWhenAbsent() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, Int32(0x000186A0))

        let response = try FileDownload0ARequestBlockResponse(tlv: tlv)
        XCTAssertTrue(response.isOk)
        XCTAssertNil(response.filename)
        XCTAssertEqual(response.offset, 0)
    }

    func testRequestBlockResponseNotOkIgnoresOtherTags() throws {
        // Only the weather-specific alternate success value, which this
        // command's own source never checks for -- unlike
        // HuaweiResultCode.isKnownSuccess, this response's own isOk uses
        // exact equality with .success only.
        let tlv = HuaweiTLV()
            .put(huaweiResultCodeTag, Int32(0x000186A3))
            .put(0x01, "sleep.bin")

        let response = try FileDownload0ARequestBlockResponse(tlv: tlv)
        XCTAssertFalse(response.isOk)
        XCTAssertNil(response.filename)
        XCTAssertEqual(response.offset, 0)
    }

    func testRequestBlockResponseThrowsWhenResultTagMissing() {
        XCTAssertThrowsError(try FileDownload0ARequestBlockResponse(tlv: HuaweiTLV()))
    }

    // MARK: - BlockResponse (not TLV)

    func testBlockResponseSplitsNumberAndData() throws {
        let response = try FileDownload0ABlockResponse(decryptedPayload: [0x03, 0xAA, 0xBB, 0xCC])
        XCTAssertEqual(response.number, 0x03)
        XCTAssertEqual(response.data, [0xAA, 0xBB, 0xCC])
    }

    func testBlockResponseAllowsEmptyData() throws {
        let response = try FileDownload0ABlockResponse(decryptedPayload: [0x05])
        XCTAssertEqual(response.number, 0x05)
        XCTAssertEqual(response.data, [])
    }

    func testBlockResponseThrowsOnEmptyPayload() {
        XCTAssertThrowsError(try FileDownload0ABlockResponse(decryptedPayload: []))
    }

    // MARK: - FileDownloadCompleteRequest

    func testCompleteRequestSerializesTrueFlag() throws {
        let tlv = FileDownload0ACompleteRequest().serialize()
        XCTAssertTrue(try tlv.bool(0x06))
    }
}
