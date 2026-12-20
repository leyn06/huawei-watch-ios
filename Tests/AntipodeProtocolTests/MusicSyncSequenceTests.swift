import XCTest
@testable import AntipodeProtocol

final class MusicSyncSequenceTests: XCTestCase {
    // MARK: - afterStartSyncRequested / afterMusicInfoParamsSendFailed

    func testAfterStartSyncRequestedTurnsSyncOnAndRequestsInfoParams() {
        let (state, action) = MusicSyncSequence.afterStartSyncRequested(MusicSyncState())
        XCTAssertTrue(state.syncMusicData)
        XCTAssertEqual(action, .requestMusicInfoParams)
    }

    func testAfterMusicInfoParamsSendFailedTurnsSyncOff() {
        var initial = MusicSyncState()
        initial.syncMusicData = true
        let state = MusicSyncSequence.afterMusicInfoParamsSendFailed(initial)
        XCTAssertFalse(state.syncMusicData)
    }

    // MARK: - afterMusicInfoParams

    func testAfterMusicInfoParamsNoOpWhenSyncAlreadyCancelled() {
        var initial = MusicSyncState()
        initial.syncMusicData = false
        let (state, event, action) = MusicSyncSequence.afterMusicInfoParams(
            initial,
            capabilities: MusicControlCapabilities(),
            frameCount: 10,
            pageStruct: nil,
            maxPlaylistCount: 0,
            supportsMoreMusic: false
        )
        XCTAssertEqual(state, initial)
        XCTAssertNil(event)
        XCTAssertNil(action)
    }

    func testAfterMusicInfoParamsStartsListSyncAndEmitsStartEvent() {
        var initial = MusicSyncState()
        initial.syncMusicData = true
        initial.currentFrame = 7
        initial.endFrame = 1
        var capabilities = MusicControlCapabilities()
        capabilities.supportedFormats = ["mp3", "flac"]
        capabilities.availableSpace = 1_000
        capabilities.maxMusicCount = 50

        let (state, event, action) = MusicSyncSequence.afterMusicInfoParams(
            initial,
            capabilities: capabilities,
            frameCount: 3,
            pageStruct: nil,
            maxPlaylistCount: 20,
            supportsMoreMusic: false
        )

        XCTAssertEqual(state.frameCount, 3)
        XCTAssertEqual(state.currentFrame, 0)
        XCTAssertEqual(state.endFrame, 65_535)
        XCTAssertEqual(
            event,
            .syncStarted(MusicSyncStartInfo(supportedFormats: "mp3,flac", availableSpace: 1_000, maxMusicCount: 50, maxPlaylistCount: 20))
        )
        // frameCount 3 > currentFrame 0, so it should request the first frame.
        // state.endFrame's default 65_535 is truncated to Int16 at the
        // wire-action boundary via Int16(truncatingIfNeeded:) -- the
        // same bit pattern reinterpreted as a signed Int16 is -1, not
        // 65_535 itself, which doesn't fit in an Int16 at all.
        XCTAssertEqual(action, .requestMusicList(startFrame: 0, endFrame: -1))
    }

    func testAfterMusicInfoParamsWithNilSupportedFormatsEmitsNilJoinedString() {
        var initial = MusicSyncState()
        initial.syncMusicData = true
        let (_, event, _) = MusicSyncSequence.afterMusicInfoParams(
            initial,
            capabilities: MusicControlCapabilities(),
            frameCount: 0,
            pageStruct: nil,
            maxPlaylistCount: 0,
            supportsMoreMusic: false
        )
        guard case let .syncStarted(info)? = event else {
            return XCTFail("expected syncStarted event")
        }
        XCTAssertNil(info.supportedFormats)
    }

    // MARK: - syncMusicList

    func testSyncMusicListResetsFrameAndStopsWhenSyncCancelled() {
        var state = MusicSyncState()
        state.syncMusicData = false
        state.currentFrame = 5
        let (next, action) = MusicSyncSequence.syncMusicList(state, supportsMoreMusic: false)
        XCTAssertEqual(next.currentFrame, 0)
        XCTAssertNil(action)
    }

    func testSyncMusicListRequestsNextFrameWhenBelowCount() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 5
        state.currentFrame = 2
        state.endFrame = 65_535
        let (_, action) = MusicSyncSequence.syncMusicList(state, supportsMoreMusic: false)
        // See the truncation note in testAfterMusicInfoParams... above:
        // 65_535 truncated to Int16 is -1.
        XCTAssertEqual(action, .requestMusicList(startFrame: 2, endFrame: -1))
    }

    func testSyncMusicListCapsCountAt250WhenDeviceSupportsMoreMusic() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 1_000
        state.currentFrame = 300
        // currentFrame (300) is below the uncapped frameCount (1000) but
        // above the capped count (250), so this should already be done.
        let (next, action) = MusicSyncSequence.syncMusicList(state, supportsMoreMusic: true)
        XCTAssertEqual(next.currentFrame, 0) // endMusicListSync reset currentFrame
        XCTAssertEqual(action, .requestMusicPlaylist)
    }

    func testSyncMusicListEndsListSyncWhenCurrentFrameReachesCount() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 2
        state.currentFrame = 2
        let (next, action) = MusicSyncSequence.syncMusicList(state, supportsMoreMusic: false)
        XCTAssertEqual(next.currentFrame, 0)
        XCTAssertEqual(action, .requestMusicPlaylist)
    }

    // MARK: - afterMusicListSendFailed / endMusicListSync

    func testAfterMusicListSendFailedFallsThroughToPlaylistStage() {
        var state = MusicSyncState()
        state.currentFrame = 9
        let (next, action) = MusicSyncSequence.afterMusicListSendFailed(state)
        XCTAssertEqual(next.currentFrame, 0)
        XCTAssertEqual(action, .requestMusicPlaylist)
    }

    func testEndMusicListSyncResetsFrameAndRequestsPlaylists() {
        var state = MusicSyncState()
        state.currentFrame = 4
        let (next, action) = MusicSyncSequence.endMusicListSync(state)
        XCTAssertEqual(next.currentFrame, 0)
        XCTAssertEqual(action, .requestMusicPlaylist)
    }

    // MARK: - afterMusicPlaylistSendFailed / endMusicPlaylistSync

    func testAfterMusicPlaylistSendFailedFallsThroughToPlaylistMusicStage() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 1, name: "A", frameCount: 0)]
        state.currentPlaylistIndex = 3
        state.tempPlaylistMusic = [[1, 2]]
        let (next, events, action) = MusicSyncSequence.afterMusicPlaylistSendFailed(state)
        XCTAssertEqual(next.currentPlaylistIndex, 0)
        XCTAssertEqual(next.tempPlaylistMusic, [])
        // The single playlist has frameCount 0, so 0 frames to page -> done
        // immediately, emitting its own playlistReceived event (empty
        // track list: 0 buffered frames trivially matches a frameCount of
        // 0) -- and since it's also the *last* playlist, the tail call
        // into musicPlaylistMusicSync finds none left and emits syncDone
        // right behind it, in the same response.
        XCTAssertEqual(
            events,
            [
                .playlistReceived(MusicSyncPlaylistResult(id: 1, name: "A", musicIds: [])),
                .syncDone,
            ]
        )
        XCTAssertNil(action)
    }

    func testEndMusicPlaylistSyncWithNoPlaylistsGoesStraightToDone() {
        var state = MusicSyncState()
        state.devicePlaylists = []
        let (next, events, action) = MusicSyncSequence.endMusicPlaylistSync(state)
        XCTAssertFalse(next.syncMusicData)
        XCTAssertEqual(events, [.syncDone])
        XCTAssertNil(action)
    }

    func testEndMusicPlaylistSyncWithPlaylistsRequestsFirstPlaylistMusics() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 42, name: "Faves", frameCount: 3)]
        let (next, events, action) = MusicSyncSequence.endMusicPlaylistSync(state)
        XCTAssertEqual(next.currentPlaylistIndex, 0)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 42, frame: 0))
    }

    // MARK: - musicPlaylistMusicSync

    func testMusicPlaylistMusicSyncRequestsCurrentPlaylist() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 7, name: "P", frameCount: 2)]
        state.currentPlaylistIndex = 0
        let (_, events, action) = MusicSyncSequence.musicPlaylistMusicSync(state)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 7, frame: 0))
    }

    func testMusicPlaylistMusicSyncFinishesWhenIndexExhausted() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 7, name: "P", frameCount: 2)]
        state.currentPlaylistIndex = 1
        state.syncMusicData = true
        let (next, events, action) = MusicSyncSequence.musicPlaylistMusicSync(state)
        XCTAssertFalse(next.syncMusicData)
        XCTAssertEqual(events, [.syncDone])
        XCTAssertNil(action)
    }

    // MARK: - syncPlaylistMusicsOne / afterPlaylistMusicsSendFailed

    func testSyncPlaylistMusicsOneRequestsNextFrame() {
        var state = MusicSyncState()
        state.currentPlaylistFrame = 1
        let (_, events, action) = MusicSyncSequence.syncPlaylistMusicsOne(state, id: 5, frameCount: 3)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 5, frame: 1))
    }

    func testSyncPlaylistMusicsOneFinishesWhenFrameReachesCount() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 5, name: "P", frameCount: 1)]
        state.currentPlaylistFrame = 1
        state.tempPlaylistMusic = [[1]]
        let (_, events, action) = MusicSyncSequence.syncPlaylistMusicsOne(state, id: 5, frameCount: 1)
        // frameCount matches tempPlaylistMusic.count (1), so the music list flattens
        // and the sync advances to the (now out-of-range) next playlist -> done.
        XCTAssertEqual(
            events,
            [
                .playlistReceived(MusicSyncPlaylistResult(id: 5, name: "P", musicIds: [1])),
                .syncDone,
            ]
        )
        XCTAssertNil(action)
    }

    func testAfterPlaylistMusicsSendFailedJumpsStraightToDone() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 1, name: "A", frameCount: 5)]
        state.currentPlaylistIndex = 0
        state.currentPlaylistFrame = 2
        let (next, events) = MusicSyncSequence.afterPlaylistMusicsSendFailed(state)
        XCTAssertFalse(next.syncMusicData)
        XCTAssertEqual(next.currentPlaylistIndex, 0)
        XCTAssertEqual(next.currentPlaylistFrame, 0)
        XCTAssertEqual(events, [.syncDone])
    }

    // MARK: - syncNextPlaylistMusicIndex

    func testSyncNextPlaylistMusicIndexAdvancesFrameAndRequestsNext() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 9, name: "P", frameCount: 5)]
        state.currentPlaylistFrame = 0
        let (next, events, action) = MusicSyncSequence.syncNextPlaylistMusicIndex(state)
        XCTAssertEqual(next.currentPlaylistFrame, 1)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 9, frame: 1))
    }

    // MARK: - syncPlayListMusicIndexDone

    func testSyncPlayListMusicIndexDoneFlattensWhenFrameCountsMatch() {
        var state = MusicSyncState()
        state.devicePlaylists = [
            MusicControlPlaylist(id: 1, name: "First", frameCount: 2),
            MusicControlPlaylist(id: 2, name: "Second", frameCount: 2),
        ]
        state.currentPlaylistIndex = 0
        state.tempPlaylistMusic = [[10, 11], [12]]

        let (next, events, action) = MusicSyncSequence.syncPlayListMusicIndexDone(state, id: 1, frameCount: 2)

        XCTAssertEqual(events, [.playlistReceived(MusicSyncPlaylistResult(id: 1, name: "First", musicIds: [10, 11, 12]))])
        XCTAssertEqual(next.currentPlaylistIndex, 1)
        XCTAssertEqual(next.currentPlaylistFrame, 0)
        XCTAssertEqual(next.tempPlaylistMusic, [])
        // Advances into the second playlist, which has frames to request.
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 2, frame: 0))
    }

    func testSyncPlayListMusicIndexDoneEmitsEmptyListOnFrameCountMismatch() {
        var state = MusicSyncState()
        // A second playlist follows so that finishing this one doesn't
        // also cascade into musicPlaylistMusicDone's own syncDone event
        // (that cascade is covered separately by
        // testSyncPlayListMusicIndexDoneEmitsBothPlaylistAndSyncDoneWhenLastPlaylistFinishes) --
        // this test isolates just the empty-list-on-mismatch behavior.
        state.devicePlaylists = [
            MusicControlPlaylist(id: 3, name: "Odd", frameCount: 2),
            MusicControlPlaylist(id: 4, name: "Second", frameCount: 1),
        ]
        state.currentPlaylistIndex = 0
        // Only one frame arrived even though frameCount says 2 -- the quiet
        // data-loss case: upstream silently emits an empty list rather than
        // a partial one.
        state.tempPlaylistMusic = [[99]]

        let (_, events, _) = MusicSyncSequence.syncPlayListMusicIndexDone(state, id: 3, frameCount: 2)

        XCTAssertEqual(events, [.playlistReceived(MusicSyncPlaylistResult(id: 3, name: "Odd", musicIds: []))])
    }

    func testSyncPlayListMusicIndexDoneEmitsBothPlaylistAndSyncDoneWhenLastPlaylistFinishes() {
        // When the playlist that just finished is the *last* one, this step
        // should emit two events in order: the playlistReceived for this
        // playlist, then syncDone from the tail call into
        // musicPlaylistMusicSync finding no playlists left.
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 9, name: "Only", frameCount: 1)]
        state.currentPlaylistIndex = 0
        state.tempPlaylistMusic = [[42]]

        let (next, events, action) = MusicSyncSequence.syncPlayListMusicIndexDone(state, id: 9, frameCount: 1)

        XCTAssertEqual(
            events,
            [
                .playlistReceived(MusicSyncPlaylistResult(id: 9, name: "Only", musicIds: [42])),
                .syncDone,
            ]
        )
        XCTAssertFalse(next.syncMusicData)
        XCTAssertNil(action)
    }

    // MARK: - musicPlaylistMusicDone

    func testMusicPlaylistMusicDoneResetsStateAndEmitsSyncDone() {
        var state = MusicSyncState()
        state.currentPlaylistIndex = 4
        state.currentPlaylistFrame = 2
        state.tempPlaylistMusic = [[1]]
        state.syncMusicData = true

        let (next, event) = MusicSyncSequence.musicPlaylistMusicDone(state)

        XCTAssertEqual(next.currentPlaylistIndex, 0)
        XCTAssertEqual(next.currentPlaylistFrame, 0)
        XCTAssertEqual(next.tempPlaylistMusic, [])
        XCTAssertFalse(next.syncMusicData)
        XCTAssertEqual(event, .syncDone)
    }

    // MARK: - onMusicListResponse

    private func track(_ index: Int) -> MusicControlTrackInfo {
        MusicControlTrackInfo(index: index, title: "T\(index)", artist: "A", fileName: "f\(index).mp3")
    }

    func testOnMusicListResponseKeepsPagingWhenDeviceSupportsMoreMusic() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 10
        state.currentFrame = 0
        state.endFrame = 65_535

        let (next, event, action) = MusicSyncSequence.onMusicListResponse(
            state,
            startFrame: 0,
            endFrame: 65_535,
            musicList: [track(1)],
            supportsMoreMusic: true
        )

        XCTAssertEqual(event, .musicListReceived([track(1)]))
        XCTAssertEqual(next.currentFrame, 1)
        // See the truncation note above: 65_535 truncated to Int16 is -1.
        XCTAssertEqual(action, .requestMusicList(startFrame: 1, endFrame: -1))
    }

    func testOnMusicListResponseUpdatesEndFrameFromSecondEntryWhenListHasTwo() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 10
        state.currentFrame = 0
        state.endFrame = 65_535

        let (next, _, _) = MusicSyncSequence.onMusicListResponse(
            state,
            startFrame: 0,
            endFrame: 65_535,
            musicList: [track(1), track(77)],
            supportsMoreMusic: true
        )

        XCTAssertEqual(next.endFrame, 77)
    }

    func testOnMusicListResponseEndsListSyncWhenSingleEntryMatchesEndFrame() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 10
        state.currentFrame = 3
        state.endFrame = 99

        let (next, event, action) = MusicSyncSequence.onMusicListResponse(
            state,
            startFrame: 3,
            endFrame: 99,
            musicList: [track(1)],
            supportsMoreMusic: false
        )

        XCTAssertEqual(event, .musicListReceived([track(1)]))
        XCTAssertEqual(next.currentFrame, 0) // endMusicListSync's own reset
        XCTAssertEqual(action, .requestMusicPlaylist)
    }

    /// A genuinely subtle upstream quirk, confirmed directly from
    /// source: `!(endFrame == this.endFrame || list.size() == 1)`'s
    /// inner `||` is unconditionally `true` whenever `list.size() == 1`
    /// -- so for a **single-entry** response, the `endFrame` comparison
    /// never actually matters. Without `supportsMoreMusic`, a
    /// single-entry response always ends the list sync, matched or not.
    func testOnMusicListResponseEndsListSyncOnSingleEntryEvenWhenEndFrameDoesNotMatch() {
        var state = MusicSyncState()
        state.frameCount = 10
        state.currentFrame = 3
        state.endFrame = 99

        let (next, _, action) = MusicSyncSequence.onMusicListResponse(
            state,
            startFrame: 3,
            endFrame: 1, // deliberately does not match state.endFrame (99)
            musicList: [track(1)],
            supportsMoreMusic: false
        )

        XCTAssertEqual(next.currentFrame, 0) // endMusicListSync's own reset
        XCTAssertEqual(action, .requestMusicPlaylist)
    }

    /// The endFrame comparison only ever has a chance to matter for a
    /// *non*-single-entry list (here, empty) -- confirmed by the same
    /// inner `||` short-circuit noted above.
    func testOnMusicListResponseKeepsPagingOnEmptyListWhenEndFrameDoesNotMatch() {
        var state = MusicSyncState()
        state.syncMusicData = true
        state.frameCount = 10
        state.currentFrame = 3
        state.endFrame = 99

        let (next, event, action) = MusicSyncSequence.onMusicListResponse(
            state,
            startFrame: 3,
            endFrame: 1, // does not match state.endFrame (99)
            musicList: [],
            supportsMoreMusic: false
        )

        XCTAssertEqual(event, .musicListReceived([]))
        XCTAssertEqual(next.currentFrame, 4)
        XCTAssertEqual(action, .requestMusicList(startFrame: 4, endFrame: 99))
    }

    // MARK: - onMusicPlaylistResponse

    func testOnMusicPlaylistResponseFiltersOutZeroIdPlaylists() {
        let playlists = [
            MusicControlPlaylist(id: 0, name: "Zero", frameCount: 0),
            MusicControlPlaylist(id: 5, name: "Keep", frameCount: 1),
        ]
        let (next, events, action) = MusicSyncSequence.onMusicPlaylistResponse(MusicSyncState(), playlists: playlists)
        XCTAssertEqual(next.devicePlaylists, [MusicControlPlaylist(id: 5, name: "Keep", frameCount: 1)])
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 5, frame: 0))
    }

    // MARK: - onMusicPlaylistMusics

    func testOnMusicPlaylistMusicsAppendsAndAdvances() {
        var state = MusicSyncState()
        state.devicePlaylists = [MusicControlPlaylist(id: 1, name: "A", frameCount: 2)]
        state.currentPlaylistFrame = 0

        let (next, events, action) = MusicSyncSequence.onMusicPlaylistMusics(state, musicIds: [5, 6])

        XCTAssertEqual(next.tempPlaylistMusic, [[5, 6]])
        XCTAssertEqual(next.currentPlaylistFrame, 1)
        XCTAssertEqual(events, [])
        XCTAssertEqual(action, .requestPlaylistMusics(playlistId: 1, frame: 1))
    }

    // MARK: - afterUploadMusicRequested

    func testAfterUploadMusicRequestedReturnsNilWhenNoCurrentInfo() {
        let action = MusicSyncSequence.afterUploadMusicRequested(currentMusicInfo: nil, songIndex: 3, fileName: "song.mp3")
        XCTAssertNil(action)
    }

    func testAfterUploadMusicRequestedReturnsNilWhenFileNameDoesNotMatch() {
        let action = MusicSyncSequence.afterUploadMusicRequested(
            currentMusicInfo: (fileName: "other.mp3", title: "T", artist: "A"),
            songIndex: 3,
            fileName: "song.mp3"
        )
        XCTAssertNil(action)
    }

    func testAfterUploadMusicRequestedSendsResponseWhenFileNameMatches() {
        let action = MusicSyncSequence.afterUploadMusicRequested(
            currentMusicInfo: (fileName: "song.mp3", title: "Title", artist: "Artist"),
            songIndex: 3,
            fileName: "song.mp3"
        )
        XCTAssertEqual(action, .uploadFileInfoResponse(songIndex: 3, title: "Title", artist: "Artist"))
    }

    // MARK: - afterMusicOperationResponse

    func testAfterMusicOperationResponseSucceedsOnSuccessCode() {
        XCTAssertTrue(MusicSyncSequence.afterMusicOperationResponse(resultCode: HuaweiResultCode.success.rawValue))
    }

    func testAfterMusicOperationResponseFailsOnAnyOtherCode() {
        XCTAssertFalse(MusicSyncSequence.afterMusicOperationResponse(resultCode: 0x1))
    }
}
