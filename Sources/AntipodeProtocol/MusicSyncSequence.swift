// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiMusicManager.java`'s own step-order/decision logic for the
// music-library sync dance that rides on top of `MusicControlPackets.swift`
// (service `0x25`): fetch device capabilities, page through the track
// list, page through each playlist's own track-id list, and forward
// playback-button operations. Same spirit as `FileUploadSequence.swift`/
// `OTAUpdateSequence.swift`: a pure response -> next-action layer, with
// no I/O of its own.
//
// Unlike `HuaweiOTAManager`/`HuaweiEphemerisManager`, this manager is
// barely host-entangled at all -- its only two touches of genuine host
// state are `currentMusicInfo` (an `AudioInfo` the host app already has
// in hand from its own music-file picker, not protocol state) and two
// Android `Toast`/`R.string` UI calls, both left out the same way
// Android UI callbacks are left out of every other port in this
// project. Everything else below -- the frame-paging counters, the
// playlist-index/frame-pagination loop, and the per-step
// send-failure fallback chain -- is pure decision logic, ported in
// full.
//
// Upstream threads seven mutable instance fields through this dance
// (`syncMusicData`, `frameCount`, `endFrame`, `currentFrame`,
// `devicePlaylists`, `currentPlaylistIndex`/`currentPlaylistFrame`,
// `tempPlaylistMusic`) rather than a single named state enum the way
// `HuaweiOTAManager`'s bare `int state` was -- grouped here into one
// `MusicSyncState` struct instead of inventing a named-state enum that
// doesn't exist upstream.
//
// A quirk worth flagging up front: upstream's `int startFrame`/
// `int endFrame` manager fields are narrowed to `short` only at the
// wire-request boundary (`(short) this.startFrame` inside
// `GetMusicList`'s own `createRequest()`, confirmed directly from
// source) -- a silent, non-throwing Java narrowing cast, mirrored here
// via `Int16(truncatingIfNeeded:)` at the point each action is built,
// not by narrowing the state fields themselves.
//
// A second quirk, genuinely new among this project's sequence ports so
// far: upstream's own `IOException` catches around `doPerform()` don't
// uniformly abort the sync the way `HuaweiOTAManager`'s catches do --
// three of them (`syncMusicList`, `endMusicListSync`,
// `syncPlaylistMusicsOne`) fall through to the *next* stage of the
// dance instead, a "best-effort sync" asymmetry confirmed directly
// from source and preserved below as explicit `...SendFailed` step
// functions, not normalized into "always abort on send failure."
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiMusicManager.java
//                    service/devices/huawei/requests/{Get,Send}Music*.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - State

/// Upstream's seven mutable instance fields for the music-list/playlist
/// sync dance (`uploadMusicInfo`'s own `currentMusicInfo` field is
/// separate host-side state, modeled as a caller-supplied parameter on
/// `afterUploadMusicRequested` instead, not part of this struct).
public struct MusicSyncState: Equatable {
    /// Upstream's `syncMusicData`: the on/off switch the whole dance
    /// checks at the top of `syncMusicList` before doing anything, and
    /// which `musicPlaylistMusicDone` clears at the very end.
    public var syncMusicData: Bool = false
    /// Upstream's `frameCount`: the total track-list frame count the
    /// device reported in `onMusicMusicInfoParams`.
    public var frameCount: Int = 0
    /// Upstream's `endFrame`, defaulting to `65535` the same way
    /// upstream's own field initializer does.
    public var endFrame: Int = 65_535
    /// Upstream's `currentFrame`: the track-list paging cursor.
    public var currentFrame: Int = 0
    /// Upstream's `devicePlaylists`.
    public var devicePlaylists: [MusicControlPlaylist] = []
    /// Upstream's `currentPlaylistIndex`: which playlist in
    /// `devicePlaylists` is currently being paged.
    public var currentPlaylistIndex: Int = 0
    /// Upstream's `currentPlaylistFrame`: the paging cursor within the
    /// current playlist.
    public var currentPlaylistFrame: Int = 0
    /// Upstream's `tempPlaylistMusic`: one track-id array per frame
    /// received so far for the current playlist.
    public var tempPlaylistMusic: [[Int]] = []

    public init() {}
}

// MARK: - Actions

/// One outgoing wire message this manager can decide on, named after
/// upstream's own `Get.../Send...` request classes.
public enum MusicSyncAction: Equatable {
    /// `GetMusicInfoParams`: a bare query.
    case requestMusicInfoParams
    /// `GetMusicList`. Upstream's own `int` fields are narrowed to
    /// `short` only here, at the request's own `createRequest()` --
    /// mirrored by building this action's `Int16`s with
    /// `Int16(truncatingIfNeeded:)` from `MusicSyncState`'s plain `Int`
    /// fields, not by narrowing the state itself.
    case requestMusicList(startFrame: Int16, endFrame: Int16)
    /// `GetMusicPlaylist`: a bare query.
    case requestMusicPlaylist
    /// `GetMusicPlaylistMusics`. Same narrowing-cast treatment as
    /// `requestMusicList` above.
    case requestPlaylistMusics(playlistId: Int16, frame: Int16)
    /// `SendUploadMusicFileInfoResponse`.
    case uploadFileInfoResponse(songIndex: Int16, title: String, artist: String)
}

// MARK: - Host-facing events

/// The device-info components upstream formats into a single localized
/// string via `support.getContext().getString(R.string.music_huawei_device_info,
/// formats, capabilities.availableSpace)` -- an Android string
/// resource, out of scope for this pure layer the same way every other
/// host-localized string is. Carries the raw components instead, so a
/// caller can build its own localized text.
public struct MusicSyncStartInfo: Equatable {
    public var supportedFormats: String?
    public var availableSpace: Int
    public var maxMusicCount: Int
    public var maxPlaylistCount: Int
}

/// A playlist's full track list, flattened and ready to hand to the
/// host -- upstream's `GBDeviceMusicPlaylist(playlist.id, playlist.name,
/// musics)`.
public struct MusicSyncPlaylistResult: Equatable {
    public var id: Int
    public var name: String
    public var musicIds: [Int]
}

/// Upstream's `GBDeviceMusicData` events (`sendMusicSyncStart`/
/// `sendMusicList`/`sendMusicPlaylist`/`sendMusicSyncDone`), which all
/// upstream funnels through one Android event type with a numeric
/// `type` tag (`1`/`2`/`2`/`10`) and a nullable `list`-or-`playlists`
/// field -- **note that `sendMusicList` and `sendMusicPlaylist` share
/// the exact same `type == 2`, discriminated only by which of the two
/// fields upstream happens to set**, confirmed directly from source.
/// Modeled here as a plain Swift enum with its own case per shape
/// instead, since this project's host-facing events (see
/// `WeatherSyncStep` for the same choice) don't need to mirror a wire
/// `type` tag that was only ever an internal Android dispatch detail.
public enum MusicSyncEvent: Equatable {
    /// Upstream's `sendMusicSyncStart` (`type == 1`).
    case syncStarted(MusicSyncStartInfo)
    /// Upstream's `sendMusicList` (`type == 2`, `list` set).
    case musicListReceived([MusicControlTrackInfo])
    /// Upstream's `sendMusicPlaylist` (`type == 2`, `playlists` set --
    /// always exactly one playlist per call, matching
    /// `syncPlayListMusicIndexDone`'s own single-element `list`).
    case playlistReceived(MusicSyncPlaylistResult)
    /// Upstream's `sendMusicSyncDone` (`type == 10`).
    case syncDone
}

// MARK: - Step functions

public enum MusicSyncSequence {
    /// Upstream's `startSyncMusicData`, minus its own `try`/`catch`
    /// around `doPerform()` -- the actual send is host transport, out
    /// of scope; `afterMusicInfoParamsSendFailed` below covers the
    /// catch block's own fallback behavior instead.
    public static func afterStartSyncRequested(_ state: MusicSyncState) -> (state: MusicSyncState, action: MusicSyncAction) {
        var state = state
        state.syncMusicData = true
        return (state, .requestMusicInfoParams)
    }

    /// Upstream's `startSyncMusicData`'s own `catch (IOException e)`
    /// block: abandons the sync entirely, unlike every other send
    /// failure in this manager (see the header comment above).
    public static func afterMusicInfoParamsSendFailed(_ state: MusicSyncState) -> MusicSyncState {
        var state = state
        state.syncMusicData = false
        return state
    }

    /// Upstream's `onMusicMusicInfoParams`, minus
    /// `support.getDeviceState().setMusicInfoParams(capabilities)`
    /// (host-side capability-cache bookkeeping, not a protocol
    /// decision) and the `LOG.info` call. `pageStruct` is logged by
    /// upstream but never otherwise used -- upstream's own `TODO`
    /// comment says as much ("research and use pageStruct... I can't
    /// confirm this") -- so it is accepted here only to document that
    /// it genuinely has no effect on this step's outcome, not silently
    /// dropped from the signature the way truly-unused parameters are
    /// elsewhere in this project.
    ///
    /// Upstream's own early-return guard (`if (syncMusicData)`) means a
    /// response arriving after the sync was already cancelled
    /// elsewhere produces no event and no action at all -- matched
    /// here by returning the state unchanged with `nil`/`nil`.
    ///
    /// `supportsMoreMusic` stands in for `support.getDeviceState().
    /// supportsMoreMusic()`, which upstream's own `syncMusicList()` reads
    /// internally rather than taking as a parameter -- threaded through
    /// explicitly here instead, the same way every other device
    /// capability flag is a caller-supplied parameter elsewhere in this
    /// project (e.g. `OTAUpdateSequence`'s `supportsOTAUpdate`).
    ///
    /// Note that **from this particular call site**, the flag has no
    /// observable effect on the immediate return value: this function
    /// always resets `currentFrame` to `0` first (matching upstream's
    /// own unconditional `this.currentFrame = 0`), and `0` is below
    /// both the capped and uncapped count for any `frameCount > 0` --
    /// so the very first request this step issues is identical either
    /// way. The flag still has to be threaded through correctly,
    /// because it governs every *later* `syncMusicList`/
    /// `onMusicListResponse` call as paging continues.
    public static func afterMusicInfoParams(
        _ state: MusicSyncState,
        capabilities: MusicControlCapabilities,
        frameCount: Int,
        pageStruct: [MusicControlPageStruct]?,
        maxPlaylistCount: Int,
        supportsMoreMusic: Bool
    ) -> (state: MusicSyncState, event: MusicSyncEvent?, action: MusicSyncAction?) {
        guard state.syncMusicData else { return (state, nil, nil) }
        var state = state
        state.frameCount = frameCount
        state.currentFrame = 0
        state.endFrame = 65_535
        let event = MusicSyncEvent.syncStarted(
            MusicSyncStartInfo(
                supportedFormats: capabilities.supportedFormats.map { $0.joined(separator: ",") },
                availableSpace: capabilities.availableSpace,
                maxMusicCount: capabilities.maxMusicCount,
                maxPlaylistCount: maxPlaylistCount
            )
        )
        let (nextState, action) = syncMusicList(state, supportsMoreMusic: supportsMoreMusic)
        return (nextState, event, action)
    }

    /// Upstream's private `syncMusicList`. `supportsMoreMusic` stands
    /// in for `support.getDeviceState().supportsMoreMusic()`.
    ///
    /// Upstream's own early-return guard (`if (!syncMusicData)`) resets
    /// `currentFrame` to `0` and does nothing else -- matched here,
    /// even though by construction every call site below already has
    /// `syncMusicData == true` (sync is only ever turned off by
    /// `musicPlaylistMusicDone`/`afterMusicInfoParamsSendFailed`, both
    /// terminal), kept for fidelity with the upstream guard rather than
    /// assumed unreachable.
    public static func syncMusicList(
        _ state: MusicSyncState,
        supportsMoreMusic: Bool
    ) -> (state: MusicSyncState, action: MusicSyncAction?) {
        guard state.syncMusicData else {
            var state = state
            state.currentFrame = 0
            return (state, nil)
        }
        let count = supportsMoreMusic ? min(state.frameCount, 250) : state.frameCount
        guard state.currentFrame < count else {
            return endMusicListSync(state)
        }
        let action = MusicSyncAction.requestMusicList(
            startFrame: Int16(truncatingIfNeeded: state.currentFrame),
            endFrame: Int16(truncatingIfNeeded: state.endFrame)
        )
        return (state, action)
    }

    /// Upstream's `syncMusicList`'s own `catch (IOException e)` block:
    /// falls through to the next stage rather than aborting (see the
    /// header comment above).
    public static func afterMusicListSendFailed(_ state: MusicSyncState) -> (state: MusicSyncState, action: MusicSyncAction) {
        endMusicListSync(state)
    }

    /// Upstream's private `endMusicListSync`.
    public static func endMusicListSync(_ state: MusicSyncState) -> (state: MusicSyncState, action: MusicSyncAction) {
        var state = state
        state.currentFrame = 0
        return (state, .requestMusicPlaylist)
    }

    /// Upstream's `endMusicListSync`'s own `catch (IOException e)`
    /// block: falls through to the playlist-sync stage rather than
    /// aborting.
    public static func afterMusicPlaylistSendFailed(
        _ state: MusicSyncState
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        endMusicPlaylistSync(state)
    }

    /// Upstream's private `endMusicPlaylistSync`.
    ///
    /// **Note on `events`**: every function from here through
    /// `onMusicPlaylistResponse`/`onMusicPlaylistMusics` below returns a
    /// plain *array* of events, not a single optional one the way
    /// `onMusicListResponse` does. Upstream fires each
    /// `evaluateGBDeviceEvent` call synchronously and in sequence, so a
    /// single incoming response genuinely can produce **two** host
    /// events back to back here -- e.g. finishing the *last* playlist
    /// emits its own `playlistReceived` event and then immediately tail
    /// -calls into `musicPlaylistMusicSync`, which (finding no more
    /// playlists left) emits a second, `syncDone` event. A single
    /// optional `event` slot can't represent that without dropping one
    /// of the two, so this project uses an ordered array instead,
    /// matching upstream's own call order.
    public static func endMusicPlaylistSync(
        _ state: MusicSyncState
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        var state = state
        state.currentPlaylistIndex = 0
        state.currentPlaylistFrame = 0
        state.tempPlaylistMusic = []
        return musicPlaylistMusicSync(state)
    }

    /// Upstream's private `musicPlaylistMusicSync`.
    public static func musicPlaylistMusicSync(
        _ state: MusicSyncState
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        guard state.currentPlaylistIndex < state.devicePlaylists.count else {
            let (doneState, event) = musicPlaylistMusicDone(state)
            return (doneState, [event], nil)
        }
        let playlist = state.devicePlaylists[state.currentPlaylistIndex]
        return syncPlaylistMusicsOne(state, id: playlist.id, frameCount: playlist.frameCount)
    }

    /// Upstream's private `syncPlaylistMusicsOne`.
    public static func syncPlaylistMusicsOne(
        _ state: MusicSyncState,
        id: Int,
        frameCount: Int
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        guard state.currentPlaylistFrame < frameCount else {
            return syncPlayListMusicIndexDone(state, id: id, frameCount: frameCount)
        }
        let action = MusicSyncAction.requestPlaylistMusics(
            playlistId: Int16(truncatingIfNeeded: id),
            frame: Int16(truncatingIfNeeded: state.currentPlaylistFrame)
        )
        return (state, [], action)
    }

    /// Upstream's `syncPlaylistMusicsOne`'s own `catch (IOException e)`
    /// block: unlike the two send-failure fallbacks above, this one
    /// jumps all the way to `musicPlaylistMusicDone` -- confirmed
    /// directly from source, not assumed to match the "fall through to
    /// the very next stage" pattern of the other two. Never produces an
    /// action, since `musicPlaylistMusicDone` never sends anything.
    public static func afterPlaylistMusicsSendFailed(_ state: MusicSyncState) -> (state: MusicSyncState, events: [MusicSyncEvent]) {
        let (doneState, event) = musicPlaylistMusicDone(state)
        return (doneState, [event])
    }

    /// Upstream's public `syncNextPlaylistMusicIndex`.
    public static func syncNextPlaylistMusicIndex(
        _ state: MusicSyncState
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        var state = state
        state.currentPlaylistFrame += 1
        let playlist = state.devicePlaylists[state.currentPlaylistIndex]
        return syncPlaylistMusicsOne(state, id: playlist.id, frameCount: playlist.frameCount)
    }

    /// Upstream's private `syncPlayListMusicIndexDone`.
    ///
    /// **A quiet data-loss case, transcribed exactly, not fixed**:
    /// upstream only flattens `tempPlaylistMusic` into the emitted
    /// track list when its size exactly equals `frameCount` -- if any
    /// frame request failed to produce an entry along the way (a
    /// malformed response, say), the emitted playlist silently carries
    /// an **empty** track list instead of a partial one or an error,
    /// confirmed directly from source.
    public static func syncPlayListMusicIndexDone(
        _ state: MusicSyncState,
        id: Int,
        frameCount: Int
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        let playlist = state.devicePlaylists[state.currentPlaylistIndex]
        var musics: [Int] = []
        if state.tempPlaylistMusic.count == frameCount {
            for frame in state.tempPlaylistMusic {
                musics.append(contentsOf: frame)
            }
        }
        let playlistEvent = MusicSyncEvent.playlistReceived(
            MusicSyncPlaylistResult(id: playlist.id, name: playlist.name, musicIds: musics)
        )
        var state = state
        state.currentPlaylistIndex += 1
        state.currentPlaylistFrame = 0
        state.tempPlaylistMusic = []
        let (nextState, tailEvents, action) = musicPlaylistMusicSync(state)
        return (nextState, [playlistEvent] + tailEvents, action)
    }

    /// Upstream's private `musicPlaylistMusicDone`. Never produces an
    /// action -- upstream's own body only resets fields and fires the
    /// `sendMusicSyncDone` event.
    public static func musicPlaylistMusicDone(_ state: MusicSyncState) -> (state: MusicSyncState, event: MusicSyncEvent) {
        var state = state
        state.currentPlaylistIndex = 0
        state.currentPlaylistFrame = 0
        state.tempPlaylistMusic = []
        state.syncMusicData = false
        return (state, .syncDone)
    }

    /// Upstream's `onMusicListResponse`. `endFrame` here is the
    /// *parameter* from the incoming response (upstream's own method
    /// parameter, shadowing its instance field of the same name) --
    /// kept as a separate argument, not folded into `state`, the same
    /// way upstream's own shadowing is read directly from source rather
    /// than assumed to be a single value.
    ///
    /// `musicList[1].index` stands in for upstream's own
    /// `list.get(1).getId()`: confirmed directly from
    /// `GBDeviceMusic`'s own constructor (`GBDeviceMusic(int index, ...)`,
    /// storing that constructor parameter as its private `id` field)
    /// that `getId()` returns exactly the value parsed from tag `0x04`
    /// -- the same value `MusicControlTrackInfo.index` already holds,
    /// not a different identifier this port would need to invent.
    ///
    /// **A genuinely subtle quirk in the continue/end condition below,
    /// confirmed directly from source**: `endFrame == this.endFrame ||
    /// list.size() == 1`'s second operand is unconditionally `true`
    /// whenever the response carries exactly one track -- so for a
    /// single-entry response, the `endFrame` comparison never actually
    /// has any effect. Without `supportsMoreMusic`, a single-entry
    /// response *always* ends the list sync, whether or not its
    /// `endFrame` happens to match; the comparison only ever matters
    /// for a response of some *other* size (commonly empty, at the
    /// tail of a page).
    public static func onMusicListResponse(
        _ state: MusicSyncState,
        startFrame: Int,
        endFrame: Int,
        musicList: [MusicControlTrackInfo],
        supportsMoreMusic: Bool
    ) -> (state: MusicSyncState, event: MusicSyncEvent, action: MusicSyncAction?) {
        let event = MusicSyncEvent.musicListReceived(musicList)
        var state = state
        if supportsMoreMusic || !(endFrame == state.endFrame || musicList.count == 1) {
            if musicList.count == 2 {
                state.endFrame = musicList[1].index
            }
            state.currentFrame += 1
            let (nextState, action) = syncMusicList(state, supportsMoreMusic: supportsMoreMusic)
            return (nextState, event, action)
        }
        let (nextState, action) = endMusicListSync(state)
        return (nextState, event, action)
    }

    /// Upstream's `onMusicPlaylistResponse`.
    public static func onMusicPlaylistResponse(
        _ state: MusicSyncState,
        playlists: [MusicControlPlaylist]
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        var state = state
        state.devicePlaylists = playlists.filter { $0.id != 0 }
        return endMusicPlaylistSync(state)
    }

    /// Upstream's `onMusicPlaylistMusics`. Its own `id`/`index`
    /// parameters are logged implicitly (passed through to
    /// `syncNextPlaylistMusicIndex`'s own re-derivation from
    /// `devicePlaylists`/`currentPlaylistFrame`) but never themselves
    /// consulted for a decision -- `musicIds` is the only one that
    /// actually matters here, confirmed directly from source.
    public static func onMusicPlaylistMusics(
        _ state: MusicSyncState,
        musicIds: [Int]
    ) -> (state: MusicSyncState, events: [MusicSyncEvent], action: MusicSyncAction?) {
        var state = state
        state.tempPlaylistMusic.append(musicIds)
        return syncNextPlaylistMusicIndex(state)
    }

    /// Upstream's `uploadMusicInfo`, minus its own `try`/`catch` around
    /// `doPerform()` (host transport, out of scope) and the `LOG.error`
    /// calls. `currentMusicInfo` stands in for upstream's own
    /// `AudioInfo currentMusicInfo` field -- genuine host-side state
    /// (whichever file the app's own music picker last staged via
    /// `addUploadMusic`), supplied by the caller rather than tracked
    /// here. Returns `nil` exactly when upstream's own guard
    /// (`current == null || !current.getFileName().equals(fileName)`)
    /// logs and returns without sending anything.
    public static func afterUploadMusicRequested(
        currentMusicInfo: (fileName: String, title: String, artist: String)?,
        songIndex: Int16,
        fileName: String
    ) -> MusicSyncAction? {
        guard let currentMusicInfo, currentMusicInfo.fileName == fileName else { return nil }
        return .uploadFileInfoResponse(songIndex: songIndex, title: currentMusicInfo.title, artist: currentMusicInfo.artist)
    }

    /// Upstream's `onMusicOperationResponse`'s own success
    /// classification, isolated from its `GB.toast(...)` Android UI
    /// call and its event re-packaging (`operation`/`playlistIndex`/
    /// `playlistName`/`musicIds` are the caller's own inputs already,
    /// echoed back unchanged by `MusicControlMusicOperationResponse`
    /// just as `MusicOperation.Request` sent them -- nothing for this
    /// step to decide about them). The magic success code is the same
    /// `HuaweiResultCode.success` every other manager in this project
    /// already checks against.
    public static func afterMusicOperationResponse(resultCode: Int32) -> Bool {
        resultCode == HuaweiResultCode.success.rawValue
    }
}
