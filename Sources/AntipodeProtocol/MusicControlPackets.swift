// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/MusicControl.java
//     Copyright (C) 2024 Damien Gaignon, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// and, for the `MusicControlCapabilities`/`MusicControlPageStruct`/
// `MusicControlFormatRestriction` data shapes and format-bitfield
// decoding (`parseFormatBits`) that `MusicControl.java`'s own
// `parseTlv()` methods call directly (not an out-of-scope
// orchestration layer -- this one is read and ported in full, unlike
// the request-builder enums in `EarphonesPackets.swift`'s header):
//
//     Gadgetbridge — devices/huawei/HuaweiMusicUtils.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x25): music metadata sync,
// remote playback-button events, and a playlist/library catalog the
// watch can query from the phone. `GBDeviceMusic` (Gadgetbridge's own
// media-session record type) is not ported here -- only the plain
// index/title/artist/fileName shape it carries is, as
// `MusicControlTrackInfo` below.

import Foundation

/// `MusicControl.id` upstream.
public enum MusicControlService {
    public static let id: UInt8 = 0x25
}

// MARK: - Shared data shapes (ported from `HuaweiMusicUtils.java`)

/// `HuaweiMusicUtils.PageStruct` upstream.
public struct MusicControlPageStruct: Equatable {
    public var startFrame: Int16 = 0
    public var endFrame: Int16 = 0
    public var count: Int16 = 0
    public var hashCode: [UInt8]? = nil

    public init(startFrame: Int16 = 0, endFrame: Int16 = 0, count: Int16 = 0, hashCode: [UInt8]? = nil) {
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.count = count
        self.hashCode = hashCode
    }
}

/// `HuaweiMusicUtils.FormatRestrictions` upstream. Upstream's own
/// `formatIdx`/`musicEncode` fields are Java `byte`s defaulting to
/// `-1`; following the same convention as `EarphonesInEarState`'s
/// `0xFF` sentinel, those are stored here as the raw `UInt8` bit
/// pattern (`0xFF`), not as a signed type.
public struct MusicControlFormatRestriction: Equatable {
    public var formatIdx: UInt8 = 0xFF
    public var sampleRates: [String]? = nil
    /// Upstream's own comment: `// TODO: not sure`.
    public var musicEncode: UInt8 = 0xFF
    public var bitrate: Int16 = -1
    public var channels: UInt8 = 2
    /// Upstream's own comment: `// TODO: not sure`. See
    /// `MusicControlExtendedInfoParamsResponse.parse` below for a
    /// confirmed upstream bug affecting how this field is actually
    /// populated.
    public var unknownBitrate: Int16 = -1

    public init() {}
}

/// `HuaweiMusicUtils.MusicCapabilities` upstream. Shared by
/// `MusicControlInfoParamsResponse` (which only ever fills
/// `availableSpace`/`supportedFormats`/`maxMusicCount`/
/// `currentMusicCount`) and `MusicControlExtendedInfoParamsResponse`
/// (which only ever fills `availableSpace`/`supportedFormats`/
/// `maxMusicCount`/`maxPlaylistCount`/`unknown`/`formatsRestrictions`)
/// -- exactly mirroring upstream's own choice to reuse one class for
/// both, each populating a different subset of its fields.
public struct MusicControlCapabilities: Equatable {
    public var availableSpace: Int = 0
    public var supportedFormats: [String]? = nil
    public var maxMusicCount: Int = 0
    public var maxPlaylistCount: Int = 0
    /// Upstream's own comment: `// TODO: not sure`.
    public var currentMusicCount: Int = 0
    /// Upstream's own comment: `// TODO: not sure`.
    public var unknown: Int = 0
    public var formatsRestrictions: [MusicControlFormatRestriction]? = nil

    public init() {}
}

/// Format-code tables and the bitfield decoder from
/// `HuaweiMusicUtils.java`, both marked there with "TODO: I am not
/// sure about this. Most of formats unknown for me." -- transcribed
/// verbatim, not resolved or second-guessed here.
private let musicControlFormatsByte0 = ["mp3", "wav", "aac", "sbc", "msbc", "hwa", "cvsd"]
private let musicControlFormatsByte1 = ["pcm", "ape", "m4a", "flac", "opus", "ogg", "butt"]
private let musicControlFormatsByte2 = ["amr", "imy"]

private func musicControlParseFormatsBitfield(_ dt: Int, _ info: [String], _ res: inout [String]) {
    for k in 0..<info.count where dt & (1 << k) != 0 {
        res.append(info[k])
    }
}

/// `HuaweiMusicUtils.parseFormatBits` upstream: each byte's top bit
/// (`0x80`) is a continuation flag -- the loop keeps accumulating
/// bytes into `toDecode` only while that bit is set, stopping (not
/// necessarily consuming the whole `formatBits` array) at the first
/// byte with the bit clear.
public func musicControlParseFormatBits(_ formatBits: [UInt8]) -> [String]? {
    if formatBits.isEmpty { return nil }
    var toDecode: [Int] = []
    for formatBit in formatBits {
        let dt = Int(formatBit)
        toDecode.append(dt)
        if dt & 128 == 0 { break }
    }
    var result: [String] = []
    if toDecode.count >= 1 { musicControlParseFormatsBitfield(toDecode[0], musicControlFormatsByte0, &result) }
    if toDecode.count >= 2 { musicControlParseFormatsBitfield(toDecode[1], musicControlFormatsByte1, &result) }
    if toDecode.count >= 3 { musicControlParseFormatsBitfield(toDecode[2], musicControlFormatsByte2, &result) }
    return result
}

// MARK: - Shared short-array packing (used by MusicOperation/PlaylistMusics)

/// Thrown by `musicControlDecodeInt16Array` for a trailing odd byte.
/// Upstream's own equivalent (`ByteBuffer.getShort()` inside a
/// `while (dt.hasRemaining())` loop) would throw an uncaught
/// `BufferUnderflowException` in that situation; this type gives this
/// port's equivalent crash a catchable Swift error instead of a trap,
/// without changing *that* malformed input is treated as an error
/// rather than silently truncated.
public struct MusicControlTruncatedMusicIdsError: Error {}

/// Shared by `MusicControlMusicOperationRequest`'s TLV tag `0x04` and
/// the `musicIds` parsing common to `MusicControlPlaylistMusicsResponse`/
/// `MusicControlMusicOperationResponse` -- both mirror the same
/// `ByteBuffer`-based big-endian `short` array packing upstream.
func musicControlEncodeInt16Array(_ values: [Int]) -> [UInt8] {
    var bytes: [UInt8] = []
    bytes.reserveCapacity(values.count * 2)
    for value in values {
        let v = UInt16(bitPattern: Int16(truncatingIfNeeded: value))
        bytes.append(UInt8(v >> 8))
        bytes.append(UInt8(v & 0xFF))
    }
    return bytes
}

func musicControlDecodeInt16Array(_ bytes: [UInt8]) throws -> [Int] {
    guard bytes.count % 2 == 0 else {
        throw MusicControlTruncatedMusicIdsError()
    }
    var result: [Int] = []
    var index = 0
    while index + 1 < bytes.count {
        let value = Int16(bitPattern: UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1]))
        result.append(Int(value))
        index += 2
    }
    return result
}

// MARK: - MusicStatusResponse / MusicStatusRequest (command 0x01)

/// `MusicControl.MusicStatusResponse` upstream (command `0x01`):
/// inbound (watch -> phone), despite the "Response" name. Unlike most
/// other `0x7F` call sites sharing this tag across the protocol (see
/// `ResultCode.swift`'s header), this one explicitly checks the
/// stored value is exactly 4 bytes *before* calling `getInteger` --
/// confirmed directly from source -- so a malformed length here
/// silently leaves `status` at its default instead of crashing.
public struct MusicControlStatusReport: Equatable {
    public var status: Int32 = -1

    public static func parse(_ tlv: HuaweiTLV) -> MusicControlStatusReport {
        var result = MusicControlStatusReport()
        if tlv.contains(huaweiResultCodeTag), tlv.bytes(huaweiResultCodeTag, default: []).count == 4 {
            result.status = (try? tlv.int32(huaweiResultCodeTag)) ?? -1
        }
        return result
    }
}

/// `MusicControl.MusicStatusRequest` upstream: outbound (phone ->
/// watch). Unlike this file's other `...Request` payload builders,
/// upstream's own constructor takes an explicit `commandId` parameter
/// -- confirmed directly from source -- because this one packet shape
/// is reused by the phone to acknowledge *several* different incoming
/// MusicControl commands, not just command `0x01`. This project's
/// architecture already keeps `commandId` as a framing-time parameter
/// (`HuaweiPacketSerializer.serialize(serviceId:, commandId:,
/// payload:)`), so that reusability needs no special handling here --
/// the caller simply supplies whichever `MusicControlCommand` it is
/// acknowledging at the framing layer, same as any other payload.
public enum MusicControlStatusAck {
    public static func payload(returnValue: Int32) -> [UInt8] {
        HuaweiTLV().put(huaweiResultCodeTag, returnValue).serialize()
    }
}

// MARK: - MusicInfo (command 0x02)

/// `MusicControl.MusicInfo.Request` upstream.
public enum MusicControlMusicInfoRequest {
    public static let commandId: UInt8 = MusicControlCommand.musicInfo.rawValue

    public static func payload(
        artistName: String,
        songName: String,
        playState: UInt8,
        maxVolume: UInt8,
        currentVolume: UInt8
    ) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, artistName)
            .put(0x02, songName)
            .put(0x03, playState)
            .put(0x04, maxVolume)
            .put(0x05, currentVolume)
            .serialize()
    }
}

/// `MusicControl.MusicInfo.Response` upstream: reuses the shared
/// `0x7F` result-code tag, but -- like `MusicInfo.Response`'s sibling
/// `MusicOperation.Response` below, and unlike `MusicStatusResponse`
/// above -- performs no length guard before reading it, so a
/// malformed-length value here propagates as a thrown error (the
/// Swift equivalent of upstream's own uncaught
/// `BufferUnderflowException`) rather than defaulting silently.
public struct MusicControlMusicInfoResponse: Equatable {
    public var ok: Bool
    public var error: String

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlMusicInfoResponse {
        guard let code = HuaweiResultCode.read(from: tlv) else {
            return MusicControlMusicInfoResponse(ok: false, error: "Music information response no status tag")
        }
        if code.rawValue == HuaweiResultCode.success.rawValue {
            return MusicControlMusicInfoResponse(ok: true, error: "")
        }
        // Mirrors Java's `Integer.toHexString`, which formats the raw
        // 32-bit bit pattern as unsigned hex -- `String(_:radix:)` on
        // the signed `Int32` directly would print a leading `-` for a
        // negative code instead.
        let hex = String(UInt32(bitPattern: code.rawValue), radix: 16)
        return MusicControlMusicInfoResponse(ok: false, error: "Music information error code: \(hex)")
    }
}

// MARK: - Control (command 0x03, response-only)

/// `MusicControl.Control.Response.Button` upstream.
public enum MusicControlButton: Equatable {
    case unknown
    case play
    case pause
    case previous
    case next
    case volumeUp
    case volumeDown
}

/// `MusicControl.Control.Response` upstream (command `0x03`):
/// remote-control button presses and volume changes the watch reports
/// to the phone. Watch -> phone only, so this file has no request
/// builder for it.
public struct MusicControlButtonEvent: Equatable {
    public var buttonPresent: Bool = false
    public var rawButton: UInt8 = 0x00
    public var volumePresent: Bool = false
    public var volume: UInt8 = 0x00
    public var button: MusicControlButton? = nil

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlButtonEvent {
        var result = MusicControlButtonEvent()
        if tlv.contains(0x01) {
            result.buttonPresent = true
            // "Only grab the lowest byte" -- upstream's own comment.
            let bytes = try tlv.bytes(0x01)
            result.rawButton = bytes[bytes.count - 1]
            switch result.rawButton {
            case 1: result.button = .play
            case 2: result.button = .pause
            case 3: result.button = .previous
            case 4: result.button = .next
            case 5: result.button = .volumeUp
            case 6: result.button = .volumeDown
            case 64, 100:
                // Mirrors Java's intentional fallthrough: `case 64`
                // (a Huawei Band 4 quirk, upstream's own comment: "Unknown
                // button on Huawei Band 4") has no `break` and falls into
                // `case 100`'s body ("Seems like exit from music control
                // screen to other screen"), which sets `buttonPresent =
                // false` and then itself falls through into `default`'s
                // `button = Unknown`. Both raw values produce the exact
                // same result here, so they're combined into one Swift
                // case rather than reproducing the fallthrough chain
                // structurally.
                result.buttonPresent = false
                result.button = .unknown
            default:
                result.button = .unknown
            }
        }
        if tlv.contains(0x02) {
            result.volumePresent = true
            // "Only grab the lowest byte" -- upstream's own comment.
            let bytes = try tlv.bytes(0x02)
            result.volume = bytes[bytes.count - 1]
        }
        return result
    }
}

// MARK: - UploadMusicFileInfo (command 0x09)
//
// **Flagged, not previously wired**: `UploadMusicFileInfo.id` is a
// bare `int = 0x09` upstream, unlike every *other* top-level command
// id in this file (all declared `byte`) -- confirmed directly from
// source, not a transcription slip. More importantly, this command id
// was missing entirely from `MusicControlCommand` before this port
// (the enum jumped from `0x08` to `0x0D`) -- added below.

/// `MusicControl.UploadMusicFileInfo.UploadMusicFileInfoRequest`
/// upstream: inbound (watch -> phone), despite the "Request" name --
/// upstream's own constructor only calls `super(paramsProvider)` and
/// overrides `parseTlv()`, never setting `serviceId`/`commandId`/
/// `tlv` itself (the same inbound-packet shape as, e.g.,
/// `OTAPackets.swift`'s device-originated responses).
public struct MusicControlUploadFileInfoRequest: Equatable {
    public var songIndex: Int16
    public var songFileName: String

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlUploadFileInfoRequest {
        MusicControlUploadFileInfoRequest(
            songIndex: try tlv.int16(0x01),
            songFileName: try tlv.string(0x02)
        )
    }
}

/// `MusicControl.UploadMusicFileInfo.UploadMusicFileInfoResponse`
/// upstream: outbound (phone -> watch), answering the request above.
/// Tag `0x02` -- used by the request side's `songFileName` -- is
/// skipped here; this response jumps straight from `0x01` to
/// `0x03`/`0x04`, confirmed directly from source, not a gap this port
/// introduced.
public enum MusicControlUploadFileInfoResponse {
    public static let commandId: UInt8 = MusicControlCommand.uploadMusicFileInfo.rawValue

    public static func payload(songIndex: Int16, songName: String, songArtist: String) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, songIndex)
            .put(0x03, songName)
            .put(0x04, songArtist)
            .serialize()
    }
}

// MARK: - MusicInfoParams (command 0x04)

/// `MusicControl.MusicInfoParams.Request` upstream: a bare query, all
/// three tags presence-only.
public enum MusicControlInfoParamsRequest {
    public static let commandId: UInt8 = MusicControlCommand.musicInfoParams.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).put(0x02).put(0x03).serialize()
    }
}

/// `MusicControl.MusicInfoParams.Response` upstream. `frameCount` is
/// read **unguarded** (`getAsInteger(0x01)` with no `contains` check)
/// -- confirmed directly from source, unlike every other field here,
/// which are all `contains`-guarded.
public struct MusicControlInfoParamsResponse: Equatable {
    public var frameCount: Int
    public var params: MusicControlCapabilities = MusicControlCapabilities()
    public var pageStruct: [MusicControlPageStruct]? = nil

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlInfoParamsResponse {
        var result = MusicControlInfoParamsResponse(frameCount: try tlv.asInteger(0x01))
        if tlv.contains(0x02) { result.params.availableSpace = try tlv.asInteger(0x02) }
        if tlv.contains(0x03) { result.params.supportedFormats = musicControlParseFormatBits(try tlv.bytes(0x03)) }
        if tlv.contains(0x04) { result.params.maxMusicCount = try tlv.asInteger(0x04) }
        if tlv.contains(0x05) { result.params.currentMusicCount = try tlv.asInteger(0x05) }
        if tlv.contains(0x86) {
            result.pageStruct = []
            for subTlv in try tlv.object(0x86).objects(0x87) {
                var page = MusicControlPageStruct()
                if subTlv.contains(0x08) { page.startFrame = try subTlv.int16(0x08) }
                if subTlv.contains(0x09) { page.endFrame = try subTlv.int16(0x09) }
                if subTlv.contains(0x0A) { page.count = try subTlv.int16(0x0A) }
                if subTlv.contains(0x0B) { page.hashCode = try subTlv.bytes(0x0B) }
                result.pageStruct?.append(page)
            }
        }
        return result
    }
}

// MARK: - MusicList (command 0x05)

/// `MusicControl.MusicList.Request` upstream. Tags `0x02`/`0x03` are
/// skipped (`0x01`, then straight to `0x04`) -- confirmed directly
/// from source, a real gap in the tag numbering, not an omission here.
public enum MusicControlMusicListRequest {
    public static let commandId: UInt8 = MusicControlCommand.musicList.rawValue

    public static func payload(startFrame: Int16, endIndex: Int16) -> [UInt8] {
        HuaweiTLV().put(0x01, startFrame).put(0x04, endIndex).serialize()
    }
}

/// `MusicControl.MusicList.Response.GBDeviceMusic` upstream's plain
/// data shape (only the fields this project needs, not Gadgetbridge's
/// own media-session type).
public struct MusicControlTrackInfo: Equatable {
    public var index: Int
    public var title: String
    public var artist: String
    public var fileName: String
}

/// `MusicControl.MusicList.Response` upstream. `musicList` is always
/// present as an (possibly empty) array -- upstream initializes it
/// unconditionally before the `contains(0x82)` check, unlike
/// `pageStruct` above (which stays `nil` until its guard tag is seen).
/// Each track's four fields are read **unguarded** inside the loop.
public struct MusicControlMusicListResponse: Equatable {
    public var startFrame: Int16 = 0
    public var endIndex: Int16 = 0
    public var musicList: [MusicControlTrackInfo] = []

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlMusicListResponse {
        var result = MusicControlMusicListResponse()
        if tlv.contains(0x01) { result.startFrame = try tlv.int16(0x01) }
        if tlv.contains(0x04) { result.endIndex = try tlv.int16(0x04) }
        if tlv.contains(0x82) {
            for subTlv in try tlv.object(0x82).objects(0x83) {
                result.musicList.append(
                    MusicControlTrackInfo(
                        index: try subTlv.asInteger(0x04),
                        title: try subTlv.string(0x05),
                        artist: try subTlv.string(0x06),
                        fileName: try subTlv.string(0x07)
                    )
                )
            }
        }
        return result
    }
}

// MARK: - MusicPlaylists (command 0x06)

/// `MusicControl.MusicPlaylists.Request` upstream: a bare query.
public enum MusicControlMusicPlaylistsRequest {
    public static let commandId: UInt8 = MusicControlCommand.musicPlaylists.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `MusicControl.MusicPlaylists.Response.PlaylistData` upstream.
public struct MusicControlPlaylist: Equatable {
    public var id: Int
    public var name: String
    public var frameCount: Int
}

/// `MusicControl.MusicPlaylists.Response` upstream. `playlists` is
/// always present as a (possibly empty) array, same convention as
/// `MusicControlMusicListResponse.musicList` above. Each playlist's
/// three fields are read **unguarded** inside the loop.
public struct MusicControlMusicPlaylistsResponse: Equatable {
    public var playlists: [MusicControlPlaylist] = []

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlMusicPlaylistsResponse {
        var result = MusicControlMusicPlaylistsResponse()
        if tlv.contains(0x81) {
            for subTlv in try tlv.object(0x81).objects(0x82) {
                result.playlists.append(
                    MusicControlPlaylist(
                        id: try subTlv.asInteger(0x03),
                        name: try subTlv.string(0x04),
                        frameCount: try subTlv.asInteger(0x05)
                    )
                )
            }
        }
        return result
    }
}

// MARK: - MusicPlaylistMusics (command 0x07)

/// `MusicControl.MusicPlaylistMusics.Request` upstream.
public enum MusicControlPlaylistMusicsRequest {
    public static let commandId: UInt8 = MusicControlCommand.musicPlaylistMusics.rawValue

    public static func payload(playlist: Int16, index: Int16) -> [UInt8] {
        HuaweiTLV().put(0x01, playlist).put(0x02, index).serialize()
    }
}

/// `MusicControl.MusicPlaylistMusics.Response` upstream. `musicIds` is
/// `nil` unless tag `0x03` is present (unlike the always-present-array
/// convention of `MusicList`/`MusicPlaylists` above) -- transcribed
/// exactly, not unified with those for consistency's sake.
public struct MusicControlPlaylistMusicsResponse: Equatable {
    public var id: Int = -1
    public var index: Int = -1
    public var musicIds: [Int]? = nil

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlPlaylistMusicsResponse {
        var result = MusicControlPlaylistMusicsResponse()
        if tlv.contains(0x01) { result.id = try tlv.asInteger(0x01) }
        if tlv.contains(0x02) { result.index = try tlv.asInteger(0x02) }
        if tlv.contains(0x03) {
            result.musicIds = try musicControlDecodeInt16Array(tlv.bytes(0x03, default: []))
        }
        return result
    }
}

// MARK: - MusicOperation (command 0x08)

/// `MusicControl.MusicOperation.Request` upstream. `operation` is
/// transcribed as upstream's own raw `int`/`byte` value -- no enum
/// exists upstream naming these five values (`0`-`4`), and this
/// project doesn't invent names for them. `playlistIndex` is only
/// written to tag `0x02` for operations `1`-`4`; `playlistName` only
/// for operations `0` and `2`; `musicIds` only for operations `3` and
/// `4` -- transcribed exactly from upstream's own `if` conditions.
/// `playlistName`/`musicIds` are given non-optional empty defaults
/// (`""`/`[]`) rather than mirroring upstream's own unchecked
/// nullability for them, the same choice `FileUploadPackets.swift`
/// made for its fingerprint parameters.
public enum MusicControlMusicOperationRequest {
    public static let commandId: UInt8 = MusicControlCommand.musicOperation.rawValue

    public static func payload(
        operation: UInt8,
        playlistIndex: Int16 = 0,
        playlistName: String = "",
        musicIds: [Int] = []
    ) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, operation)
        if [1, 2, 3, 4].contains(operation) {
            tlv.put(0x02, playlistIndex)
        }
        if operation == 0 || operation == 2 {
            tlv.put(0x03, playlistName)
        }
        if operation == 3 || operation == 4 {
            tlv.put(0x04, musicControlEncodeInt16Array(musicIds))
        }
        return tlv.serialize()
    }
}

/// `MusicControl.MusicOperation.Response` upstream. `resultCode`
/// reuses the shared `0x7F` tag the same way `MusicInfo.Response`
/// does above -- `contains`-guarded but **not** length-guarded, unlike
/// `MusicStatusResponse`'s own `0x7F` read. `operation` is read via
/// `getByte(0x1)`, which Java widens to `int` with sign extension
/// (mirrored here via `Int8(bitPattern:)`, not a plain unsigned
/// widening).
public struct MusicControlMusicOperationResponse: Equatable {
    public var resultCode: Int32 = -1
    public var operation: Int = -1
    public var playlistIndex: Int = -1
    public var playlistName: String? = nil
    public var musicIds: [Int]? = nil

    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlMusicOperationResponse {
        var result = MusicControlMusicOperationResponse()
        result.resultCode = HuaweiResultCode.read(from: tlv)?.rawValue ?? -1
        if tlv.contains(0x01) {
            result.operation = Int(Int8(bitPattern: try tlv.byte(0x01)))
        }
        if tlv.contains(0x02) {
            result.playlistIndex = try tlv.asInteger(0x02)
        }
        if tlv.contains(0x03) {
            result.playlistName = try tlv.string(0x03)
        }
        if tlv.contains(0x04) {
            result.musicIds = try musicControlDecodeInt16Array(tlv.bytes(0x04, default: []))
        }
        return result
    }
}

// MARK: - ExtendedMusicInfoParams (command 0x0D)

/// `MusicControl.ExtendedMusicInfoParams.Request` upstream: a bare
/// query, all five tags presence-only.
public enum MusicControlExtendedInfoParamsRequest {
    public static let commandId: UInt8 = MusicControlCommand.extendedMusicInfoParams.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).put(0x02).put(0x03).put(0x04).put(0x05).serialize()
    }
}

/// `MusicControl.ExtendedMusicInfoParams.Response` upstream. `unknown`
/// is read via `getByte(0x05)`, sign-extended the same way
/// `MusicOperation.Response.operation` is above.
public enum MusicControlExtendedInfoParamsResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> MusicControlCapabilities {
        var params = MusicControlCapabilities()
        if tlv.contains(0x01) { params.availableSpace = try tlv.asInteger(0x01) }
        if tlv.contains(0x02) { params.supportedFormats = musicControlParseFormatBits(try tlv.bytes(0x02)) }
        if tlv.contains(0x03) { params.maxMusicCount = try tlv.asInteger(0x03) }
        if tlv.contains(0x04) { params.maxPlaylistCount = try tlv.asInteger(0x04) }
        if tlv.contains(0x05) { params.unknown = Int(Int8(bitPattern: try tlv.byte(0x05))) }
        if tlv.contains(0x86) {
            params.formatsRestrictions = []
            for subTlv in try tlv.object(0x86).objects(0x87) {
                var restriction = MusicControlFormatRestriction()
                if subTlv.contains(0x08) { restriction.formatIdx = try subTlv.byte(0x08) }
                if subTlv.contains(0x09) {
                    restriction.sampleRates = try subTlv.string(0x09).components(separatedBy: ",")
                }
                if subTlv.contains(0x0A) { restriction.musicEncode = try subTlv.byte(0x0A) }
                if subTlv.contains(0x0B) { restriction.bitrate = try subTlv.int16(0x0B) }
                if subTlv.contains(0x0C) { restriction.channels = try subTlv.byte(0x0C) }
                // **Confirmed upstream bug, transcribed faithfully, not
                // fixed**: this branch is guarded by `subTlv.contains(0x0d)`
                // but its body re-reads tag `0x0b` -- `bitrate`'s own tag
                // -- instead of `0x0d`. Read directly from source, not a
                // transcription slip introduced by this port. The
                // practical effect: `unknownBitrate` always duplicates
                // whatever `bitrate` holds (when both `0x0d` is present
                // *and* `0x0b` is itself present), and a genuine `0x0d`
                // value, if the device ever sends one, is never actually
                // read.
                if subTlv.contains(0x0D) { restriction.unknownBitrate = try subTlv.int16(0x0B) }
                params.formatsRestrictions?.append(restriction)
            }
        }
        return params
    }
}
