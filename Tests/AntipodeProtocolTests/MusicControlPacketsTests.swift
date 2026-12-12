// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for MusicControl.java. Payload
// hex vectors were computed independently with a small Python TLV
// encoder; parse tests build their input TLVs directly with
// HuaweiTLV.put(...), which is non-circular here since those tests
// exercise parsing, never serialization.

import XCTest
@testable import AntipodeProtocol

final class MusicControlPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(MusicControlService.id, 0x25)
        XCTAssertEqual(MusicControlCommand.uploadMusicFileInfo.rawValue, 0x09)
        XCTAssertEqual(MusicControlMusicInfoRequest.commandId, 0x02)
        XCTAssertEqual(MusicControlUploadFileInfoResponse.commandId, 0x09)
        XCTAssertEqual(MusicControlInfoParamsRequest.commandId, 0x04)
        XCTAssertEqual(MusicControlMusicListRequest.commandId, 0x05)
        XCTAssertEqual(MusicControlMusicPlaylistsRequest.commandId, 0x06)
        XCTAssertEqual(MusicControlPlaylistMusicsRequest.commandId, 0x07)
        XCTAssertEqual(MusicControlMusicOperationRequest.commandId, 0x08)
        XCTAssertEqual(MusicControlExtendedInfoParamsRequest.commandId, 0x0D)
    }

    // MARK: - parseFormatBits

    func testParseFormatBitsEmptyReturnsNil() {
        XCTAssertNil(musicControlParseFormatBits([]))
    }

    func testParseFormatBitsSingleByteNoContinuation() {
        // bit 0 (mp3) and bit 2 (aac) set, high bit (0x80) clear -> stop
        // after this one byte.
        let result = musicControlParseFormatBits([0x05])
        XCTAssertEqual(result, ["mp3", "aac"])
    }

    func testParseFormatBitsContinuesAcrossBytesWhileHighBitSet() {
        // Byte 0: high bit set (continuation) + bit 0 (mp3) -> 0x81.
        // Byte 1: high bit clear + bit 0 (pcm) -> 0x01.
        let result = musicControlParseFormatBits([0x81, 0x01])
        XCTAssertEqual(result, ["mp3", "pcm"])
    }

    // MARK: - MusicStatusResponse / MusicStatusRequest

    func testStatusReportParsesWhenExactlyFourBytes() {
        let tlv = HuaweiTLV().put(0x7F, Int32(42))
        XCTAssertEqual(MusicControlStatusReport.parse(tlv).status, 42)
    }

    func testStatusReportDefaultsWhenWrongLength() {
        // 2 raw bytes, not the required 4 -- upstream's own explicit
        // length guard means this silently defaults rather than
        // crashing.
        let tlv = HuaweiTLV().put(0x7F, [0x00, 0x01])
        XCTAssertEqual(MusicControlStatusReport.parse(tlv).status, -1)
    }

    func testStatusReportDefaultsWhenMissing() {
        XCTAssertEqual(MusicControlStatusReport.parse(HuaweiTLV()).status, -1)
    }

    func testStatusAckPayload() {
        let hex = MusicControlStatusAck.payload(returnValue: 100_000)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0")
    }

    // MARK: - MusicInfo

    func testMusicInfoRequestPayload() {
        let hex = MusicControlMusicInfoRequest.payload(
            artistName: "AC/DC",
            songName: "TNT",
            playState: 1,
            maxVolume: 15,
            currentVolume: 7
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010541432f44430203544e5403010104010f050107")
    }

    func testMusicInfoResponseOkWhenSuccessValue() throws {
        let tlv = HuaweiTLV().put(0x7F, Int32(0x000186A0))
        let result = try MusicControlMusicInfoResponse.parse(tlv)
        XCTAssertTrue(result.ok)
        XCTAssertEqual(result.error, "")
    }

    func testMusicInfoResponseErrorWhenNotSuccessValue() throws {
        let tlv = HuaweiTLV().put(0x7F, Int32(0x01))
        let result = try MusicControlMusicInfoResponse.parse(tlv)
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "Music information error code: 1")
    }

    func testMusicInfoResponseErrorWhenTagMissing() throws {
        let result = try MusicControlMusicInfoResponse.parse(HuaweiTLV())
        XCTAssertFalse(result.ok)
        XCTAssertEqual(result.error, "Music information response no status tag")
    }

    // MARK: - Control

    func testControlEventParsesKnownButton() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(3)).put(0x02, UInt8(10))
        let result = try MusicControlButtonEvent.parse(tlv)
        XCTAssertTrue(result.buttonPresent)
        XCTAssertEqual(result.button, .previous)
        XCTAssertTrue(result.volumePresent)
        XCTAssertEqual(result.volume, 10)
    }

    func testControlEventQuirkyCodesClearButtonPresent() throws {
        for code: UInt8 in [64, 100] {
            let tlv = HuaweiTLV().put(0x01, code)
            let result = try MusicControlButtonEvent.parse(tlv)
            XCTAssertFalse(result.buttonPresent, "code \(code)")
            XCTAssertEqual(result.button, .unknown, "code \(code)")
        }
    }

    func testControlEventUnknownCodeKeepsButtonPresentTrue() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(99))
        let result = try MusicControlButtonEvent.parse(tlv)
        XCTAssertTrue(result.buttonPresent)
        XCTAssertEqual(result.button, .unknown)
    }

    func testControlEventOnlyLowestByteOfMultiByteValueIsUsed() throws {
        let tlv = HuaweiTLV().put(0x01, [0x00, 0x02])
        let result = try MusicControlButtonEvent.parse(tlv)
        XCTAssertEqual(result.rawButton, 2)
        XCTAssertEqual(result.button, .pause)
    }

    func testControlEventAbsentFieldsStayUnset() throws {
        let result = try MusicControlButtonEvent.parse(HuaweiTLV())
        XCTAssertFalse(result.buttonPresent)
        XCTAssertFalse(result.volumePresent)
        XCTAssertNil(result.button)
    }

    // MARK: - UploadMusicFileInfo

    func testUploadFileInfoRequestParses() throws {
        let tlv = HuaweiTLV().put(0x01, Int16(7)).put(0x02, "song.mp3")
        let result = try MusicControlUploadFileInfoRequest.parse(tlv)
        XCTAssertEqual(result.songIndex, 7)
        XCTAssertEqual(result.songFileName, "song.mp3")
    }

    func testUploadFileInfoResponsePayloadSkipsTagTwo() {
        let hex = MusicControlUploadFileInfoResponse.payload(
            songIndex: 2,
            songName: "Song",
            songArtist: "Artist"
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010200020304536f6e670406417274697374")
    }

    // MARK: - MusicInfoParams

    func testInfoParamsRequestPayload() {
        let hex = MusicControlInfoParamsRequest.payload()
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010002000300")
    }

    func testInfoParamsResponseFrameCountUnguardedThrowsWhenMissing() {
        XCTAssertThrowsError(try MusicControlInfoParamsResponse.parse(HuaweiTLV()))
    }

    func testInfoParamsResponseParsesCapabilitiesAndPages() throws {
        let page = HuaweiTLV()
            .put(0x08, Int16(0))
            .put(0x09, Int16(9))
            .put(0x0A, Int16(10))
            .put(0x0B, [0xAA, 0xBB])
        let pages = HuaweiTLV().put(0x87, object: page)
        let tlv = HuaweiTLV()
            .put(0x01, Int32(3))
            .put(0x02, UInt8(50))
            .put(0x04, UInt8(20))
            .put(0x05, UInt8(5))
            .put(0x86, object: pages)

        let result = try MusicControlInfoParamsResponse.parse(tlv)
        XCTAssertEqual(result.frameCount, 3)
        XCTAssertEqual(result.params.availableSpace, 50)
        XCTAssertEqual(result.params.maxMusicCount, 20)
        XCTAssertEqual(result.params.currentMusicCount, 5)
        XCTAssertEqual(result.pageStruct?.count, 1)
        XCTAssertEqual(result.pageStruct?.first?.startFrame, 0)
        XCTAssertEqual(result.pageStruct?.first?.endFrame, 9)
        XCTAssertEqual(result.pageStruct?.first?.count, 10)
        XCTAssertEqual(result.pageStruct?.first?.hashCode, [0xAA, 0xBB])
    }

    // MARK: - MusicList

    func testMusicListRequestPayload() {
        let hex = MusicControlMusicListRequest.payload(startFrame: 10, endIndex: 20)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0102000a04020014")
    }

    func testMusicListResponseEmptyWhenNoTracksTag() throws {
        let result = try MusicControlMusicListResponse.parse(HuaweiTLV())
        XCTAssertEqual(result.musicList, [])
        XCTAssertEqual(result.startFrame, 0)
        XCTAssertEqual(result.endIndex, 0)
    }

    func testMusicListResponseParsesTracks() throws {
        let track = HuaweiTLV()
            .put(0x04, Int32(5))
            .put(0x05, "Title")
            .put(0x06, "Artist")
            .put(0x07, "file.mp3")
        let tracks = HuaweiTLV().put(0x83, object: track)
        let tlv = HuaweiTLV()
            .put(0x01, Int16(1))
            .put(0x04, Int16(2))
            .put(0x82, object: tracks)

        let result = try MusicControlMusicListResponse.parse(tlv)
        XCTAssertEqual(result.startFrame, 1)
        XCTAssertEqual(result.endIndex, 2)
        XCTAssertEqual(result.musicList, [
            MusicControlTrackInfo(index: 5, title: "Title", artist: "Artist", fileName: "file.mp3")
        ])
    }

    // MARK: - MusicPlaylists

    func testMusicPlaylistsRequestPayload() {
        let hex = MusicControlMusicPlaylistsRequest.payload()
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    func testMusicPlaylistsResponseParsesEntries() throws {
        let playlist = HuaweiTLV()
            .put(0x03, Int32(1))
            .put(0x04, "Faves")
            .put(0x05, Int32(12))
        let playlists = HuaweiTLV().put(0x82, object: playlist)
        let tlv = HuaweiTLV().put(0x81, object: playlists)

        let result = try MusicControlMusicPlaylistsResponse.parse(tlv)
        XCTAssertEqual(result.playlists, [
            MusicControlPlaylist(id: 1, name: "Faves", frameCount: 12)
        ])
    }

    func testMusicPlaylistsResponseEmptyWhenMissing() throws {
        let result = try MusicControlMusicPlaylistsResponse.parse(HuaweiTLV())
        XCTAssertEqual(result.playlists, [])
    }

    // MARK: - MusicPlaylistMusics

    func testPlaylistMusicsRequestPayload() {
        let hex = MusicControlPlaylistMusicsRequest.payload(playlist: 3, index: 5)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0102000302020005")
    }

    func testPlaylistMusicsResponseParsesIds() throws {
        let tlv = HuaweiTLV()
            .put(0x01, Int32(1))
            .put(0x02, Int32(2))
            .put(0x03, [0x00, 0x01, 0x00, 0x02, 0xFF, 0xFF])
        let result = try MusicControlPlaylistMusicsResponse.parse(tlv)
        XCTAssertEqual(result.id, 1)
        XCTAssertEqual(result.index, 2)
        XCTAssertEqual(result.musicIds, [1, 2, -1])
    }

    func testPlaylistMusicsResponseDefaultsWhenMissing() throws {
        let result = try MusicControlPlaylistMusicsResponse.parse(HuaweiTLV())
        XCTAssertEqual(result.id, -1)
        XCTAssertEqual(result.index, -1)
        XCTAssertNil(result.musicIds)
    }

    func testDecodeInt16ArrayThrowsOnOddLength() {
        XCTAssertThrowsError(try musicControlDecodeInt16Array([0x00, 0x01, 0x02]))
    }

    // MARK: - MusicOperation

    func testMusicOperationRequestPayloadOperationThreeWithMusicIds() {
        let hex = MusicControlMusicOperationRequest.payload(
            operation: 3,
            playlistIndex: 7,
            musicIds: [1, 2, 3]
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010103020200070406000100020003")
    }

    func testMusicOperationRequestPayloadOperationZeroWithName() {
        let hex = MusicControlMusicOperationRequest.payload(
            operation: 0,
            playlistName: "Faves"
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01010003054661766573")
    }

    func testMusicOperationRequestPayloadOperationOneHasIndexButNoNameOrIds() {
        let hex = MusicControlMusicOperationRequest.payload(
            operation: 1,
            playlistIndex: 9
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01010102020009")
    }

    func testMusicOperationResponseParsesAllFields() throws {
        let tlv = HuaweiTLV()
            .put(0x7F, Int32(0x000186A0))
            .put(0x01, UInt8(2))
            .put(0x02, Int32(4))
            .put(0x03, "Faves")
            .put(0x04, [0x00, 0x05])
        let result = try MusicControlMusicOperationResponse.parse(tlv)
        XCTAssertEqual(result.resultCode, 0x000186A0)
        XCTAssertEqual(result.operation, 2)
        XCTAssertEqual(result.playlistIndex, 4)
        XCTAssertEqual(result.playlistName, "Faves")
        XCTAssertEqual(result.musicIds, [5])
    }

    func testMusicOperationResponseOperationSignExtends() throws {
        // 0x80 as a signed Java byte is -128.
        let tlv = HuaweiTLV().put(0x01, UInt8(0x80))
        let result = try MusicControlMusicOperationResponse.parse(tlv)
        XCTAssertEqual(result.operation, -128)
    }

    func testMusicOperationResponseDefaultsWhenMissing() throws {
        let result = try MusicControlMusicOperationResponse.parse(HuaweiTLV())
        XCTAssertEqual(result.resultCode, -1)
        XCTAssertEqual(result.operation, -1)
        XCTAssertEqual(result.playlistIndex, -1)
        XCTAssertNil(result.playlistName)
        XCTAssertNil(result.musicIds)
    }

    // MARK: - ExtendedMusicInfoParams

    func testExtendedInfoParamsRequestPayload() {
        let hex = MusicControlExtendedInfoParamsRequest.payload()
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01000200030004000500")
    }

    func testExtendedInfoParamsResponseParsesCapabilities() throws {
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(77))
            .put(0x03, UInt8(30))
            .put(0x04, UInt8(4))
            .put(0x05, UInt8(1))

        let result = try MusicControlExtendedInfoParamsResponse.parse(tlv)
        XCTAssertEqual(result.availableSpace, 77)
        XCTAssertEqual(result.maxMusicCount, 30)
        XCTAssertEqual(result.maxPlaylistCount, 4)
        XCTAssertEqual(result.unknown, 1)
    }

    func testExtendedInfoParamsResponseFormatRestrictionUnknownBitrateBugReadsBitrateTagAgain() throws {
        // Confirms the upstream bug is transcribed, not fixed: the
        // `0x0D`-guarded branch reads tag `0x0B` (bitrate's own tag)
        // again, so `unknownBitrate` ends up equal to `bitrate`
        // whenever both `0x0D` and `0x0B` are present -- a genuine
        // `0x0D`-tagged value (if ever sent) is never actually read.
        let restriction = HuaweiTLV()
            .put(0x08, UInt8(2))
            .put(0x09, "44100,48000")
            .put(0x0A, UInt8(1))
            .put(0x0B, Int16(320))
            .put(0x0C, UInt8(2))
            .put(0x0D, Int16(999)) // present, but its value is never read
        let restrictions = HuaweiTLV().put(0x87, object: restriction)
        let tlv = HuaweiTLV().put(0x86, object: restrictions)

        let result = try MusicControlExtendedInfoParamsResponse.parse(tlv)
        let first = try XCTUnwrap(result.formatsRestrictions?.first)
        XCTAssertEqual(first.formatIdx, 2)
        XCTAssertEqual(first.sampleRates, ["44100", "48000"])
        XCTAssertEqual(first.musicEncode, 1)
        XCTAssertEqual(first.bitrate, 320)
        XCTAssertEqual(first.channels, 2)
        XCTAssertEqual(first.unknownBitrate, 320) // == bitrate, not 999
    }

    func testExtendedInfoParamsResponseFormatRestrictionsNilWhenNoTag() throws {
        let result = try MusicControlExtendedInfoParamsResponse.parse(HuaweiTLV())
        XCTAssertNil(result.formatsRestrictions)
    }
}
