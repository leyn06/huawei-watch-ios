// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class FileDownload2CPacketsTests: XCTestCase {
    // MARK: - FileDownloadInit

    func testInitRequestOmitsDictIdForNonSequenceData() throws {
        let tlv = FileDownload2CInitRequest(
            filename: "sleep.bin",
            fileType: .sleepData,
            startTime: 100,
            endTime: 200
        ).serialize()

        XCTAssertEqual(try tlv.string(0x01), "sleep.bin")
        XCTAssertEqual(try tlv.byte(0x02), FileDownload2CFileType.sleepData.rawValue)
        XCTAssertEqual(try tlv.int32(0x05), 100)
        XCTAssertEqual(try tlv.int32(0x06), 200)
        XCTAssertFalse(tlv.contains(0x0C))
    }

    func testInitRequestIncludesDictIdOnlyForSequenceDataWhenPositive() throws {
        let withDictId = FileDownload2CInitRequest(
            filename: "seq.bin",
            fileType: .sequenceData,
            startTime: 0,
            endTime: 0,
            dictId: 42
        ).serialize()
        XCTAssertEqual(try withDictId.int32(0x0C), 42)

        let zeroDictId = FileDownload2CInitRequest(
            filename: "seq.bin",
            fileType: .sequenceData,
            startTime: 0,
            endTime: 0,
            dictId: 0
        ).serialize()
        XCTAssertFalse(zeroDictId.contains(0x0C))

        let wrongFileType = FileDownload2CInitRequest(
            filename: "gps.bin",
            fileType: .gps,
            startTime: 0,
            endTime: 0,
            dictId: 42
        ).serialize()
        XCTAssertFalse(wrongFileType.contains(0x0C))
    }

    func testInitResponseParsesKnownFileType() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "sleep.bin")
            .put(0x02, FileDownload2CFileType.sleepState.rawValue)
            .put(0x03, UInt8(7))
            .put(0x04, Int32(1024))
        let response = try FileDownload2CInitResponse(tlv: tlv)
        XCTAssertEqual(response.fileName, "sleep.bin")
        XCTAssertEqual(response.fileType, .sleepState)
        XCTAssertEqual(response.fileId, 7)
        XCTAssertEqual(response.fileSize, 1024)
    }

    func testInitResponseFileTypeIsNilForUnrecognizedByte() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "mystery.bin")
            .put(0x02, UInt8(0xFF))
            .put(0x03, UInt8(1))
            .put(0x04, Int32(0))
        let response = try FileDownload2CInitResponse(tlv: tlv)
        XCTAssertNil(response.fileType)
    }

    // MARK: - FileRequestHash

    func testRequestHashRequestSerialization() throws {
        let tlv = FileDownload2CRequestHashRequest(fileId: 7).serialize()
        XCTAssertEqual(try tlv.byte(0x01), 7)
        XCTAssertEqual(try tlv.byte(0x02), 1)
    }

    func testRequestHashResponseParsing() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(7)).put(0x03, [0xAA, 0xBB, 0xCC])
        let response = try FileDownload2CRequestHashResponse(tlv: tlv)
        XCTAssertEqual(response.fileId, 7)
        XCTAssertEqual(response.fileHash, [0xAA, 0xBB, 0xCC])
    }

    // MARK: - FileInfo

    func testFileInfoRequestSendsBareTags() throws {
        let tlv = FileDownload2CFileInfoRequest(fileId: 7).serialize()
        XCTAssertEqual(try tlv.byte(0x01), 7)
        for tag: UInt8 in [0x02, 0x03, 0x04, 0x05] {
            XCTAssertTrue(tlv.contains(tag))
            XCTAssertEqual(try tlv.bytes(tag), [])
        }
    }

    func testFileInfoResponseParsing() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(7))
            .put(0x02, UInt8(30))
            .put(0x03, Int16(244))
            .put(0x04, Int32(4096))
            .put(0x05, true)
        let response = try FileDownload2CFileInfoResponse(tlv: tlv)
        XCTAssertEqual(response.fileId, 7)
        XCTAssertEqual(response.timeout, 30)
        XCTAssertEqual(response.burstSize, 244)
        XCTAssertEqual(response.maxBlockSize, 4096)
        XCTAssertTrue(response.noEncrypt)
    }

    // MARK: - RequestBlock

    func testRequestBlockOmitsDictIdForNonSequenceData() throws {
        let tlv = FileDownload2CRequestBlockRequest(
            fileId: FileDownload2CFileType.gps.rawValue,
            offset: 10,
            size: 20,
            noEncrypt: false
        ).serialize()
        XCTAssertFalse(tlv.contains(0x04))
    }

    func testRequestBlockIncludesDictIdForSequenceData() throws {
        let tlv = FileDownload2CRequestBlockRequest(
            fileId: FileDownload2CFileType.sequenceData.rawValue,
            offset: 10,
            size: 20,
            dictId: 5,
            noEncrypt: false
        ).serialize()
        XCTAssertEqual(try tlv.int32(0x04), 5)
    }

    func testRequestBlockIsEncryptedMatchesNoEncryptInverse() {
        XCTAssertTrue(FileDownload2CRequestBlockRequest(fileId: 1, offset: 0, size: 0, noEncrypt: false).isEncrypted)
        XCTAssertFalse(FileDownload2CRequestBlockRequest(fileId: 1, offset: 0, size: 0, noEncrypt: true).isEncrypted)
    }

    // MARK: - BlockResponse (not TLV)

    func testBlockResponseParsesFixedBinaryLayout() throws {
        // fileId=7, offset=0x00000100 (256), unknown=0x02, data=[0xDE, 0xAD]
        let payload: [UInt8] = [0x07, 0x00, 0x00, 0x01, 0x00, 0x02, 0xDE, 0xAD]
        let response = try FileDownload2CBlockResponse(decryptedPayload: payload)
        XCTAssertEqual(response.fileId, 7)
        XCTAssertEqual(response.offset, 256)
        XCTAssertEqual(response.unknown, 2)
        XCTAssertEqual(response.data, [0xDE, 0xAD])
    }

    func testBlockResponseAllowsEmptyData() throws {
        let payload: [UInt8] = [0x07, 0x00, 0x00, 0x00, 0x00, 0x00]
        let response = try FileDownload2CBlockResponse(decryptedPayload: payload)
        XCTAssertEqual(response.data, [])
    }

    func testBlockResponseThrowsOnTooShortPayload() {
        XCTAssertThrowsError(try FileDownload2CBlockResponse(decryptedPayload: [0x01, 0x02]))
    }

    // MARK: - FileDownloadCompleteRequest

    func testCompleteRequestSerialization() throws {
        let tlv = FileDownload2CCompleteRequest(fileId: 7, status: 1).serialize()
        XCTAssertEqual(try tlv.byte(0x01), 7)
        XCTAssertEqual(try tlv.byte(0x02), 1)
    }

    // MARK: - IncomingInitRequest / Response

    func testIncomingInitRequestOmitsRoutingWhenNil() throws {
        let tlv = FileDownload2CIncomingInitRequest(
            filename: "f.bin",
            fileType: 1,
            fileId: 7,
            fileSize: 100,
            status: 0
        ).serialize()
        XCTAssertFalse(tlv.contains(0x08))
        XCTAssertFalse(tlv.contains(0x09))
        XCTAssertFalse(tlv.contains(0x0A))
        XCTAssertFalse(tlv.contains(0x0B))
        XCTAssertEqual(try tlv.byte(0x0D), 0)
    }

    func testIncomingInitRequestIncludesFullRoutingGroup() throws {
        let tlv = FileDownload2CIncomingInitRequest(
            filename: "f.bin",
            fileType: 1,
            fileId: 7,
            fileSize: 100,
            routing: ("hw.src", "hw.dst", "srcFp", "dstFp"),
            status: 0
        ).serialize()
        XCTAssertEqual(try tlv.string(0x08), "hw.src")
        XCTAssertEqual(try tlv.string(0x09), "hw.dst")
        XCTAssertEqual(try tlv.string(0x0A), "srcFp")
        XCTAssertEqual(try tlv.string(0x0B), "dstFp")
    }

    func testIncomingInitRequestEquatable() {
        let a = FileDownload2CIncomingInitRequest(filename: "f", fileType: 1, fileId: 1, fileSize: 1, status: 0)
        let b = FileDownload2CIncomingInitRequest(filename: "f", fileType: 1, fileId: 1, fileSize: 1, status: 0)
        let c = FileDownload2CIncomingInitRequest(filename: "g", fileType: 1, fileId: 1, fileSize: 1, status: 0)
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a, c)
    }

    func testIncomingInitResponseParsing() throws {
        let tlv = HuaweiTLV()
            .put(0x01, "f.bin")
            .put(0x02, UInt8(1))
            .put(0x03, UInt8(7))
            .put(0x04, Int32(100))
            .put(0x07, "a description")
            .put(0x08, "hw.src")
            .put(0x09, "hw.dst")
        let response = try FileDownload2CIncomingInitResponse(tlv: tlv)
        XCTAssertEqual(response.filename, "f.bin")
        XCTAssertEqual(response.fileSize, 100)
        XCTAssertEqual(response.description, "a description")
        XCTAssertNil(response.srcFingerprint)
        XCTAssertNil(response.dstFingerprint)
    }
}
