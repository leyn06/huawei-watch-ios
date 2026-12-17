// Antipode — an independent iOS client for Huawei wearables
//
// A fourth concrete P2P sub-service (see P2PPackets.swift for the
// shared outer envelope): pushing notification-source app icons to the
// watch, on request. `HuaweiP2PAppIcon` is JSON-based (like
// `HuaweiP2PDirection`), not TLV, and — unusually among the P2P
// sub-services this project has read so far — genuinely bidirectional:
// both the phone and the watch send `msgType` `6001` and `6002`
// messages, each meaning something different depending on direction.
//
// Scope note: upstream's own `HuaweiP2PAppIcon` is mostly Android glue
// this project has no equivalent of and doesn't port — `PackageManager`
// lookups, `Drawable`/`Bitmap` rendering of an installed app's launcher
// icon, the upload queue/state machine (`processNext`/`currentPackage`),
// and `HuaweiUploadManager`'s file-upload wiring (the same `FileUpload`
// service, `0x28` not `0x08`, whose handshake-level request/response
// types and step order `FileUploadPackets.swift`/`FileUploadSequence.swift`
// already port but this file isn't wired to call -- see
// `ContactsP2PPackets.swift`'s header and RESEARCH.md's 2026-12-17
// correction).
// What *is* ported here, because none of it depends on Android: the
// JSON message shapes themselves (`AppIconAnnounceRequest`/
// `AppIconUploadResult` outgoing, `AppIconDeviceRequest`/
// `AppIconDeviceStop` incoming), the small retCode/filename lookup
// tables, Java's `String.hashCode()` (needed to reproduce
// `getAppHashInfo`'s `appInfoHash` exactly), and — the most
// self-contained, genuinely interesting piece — `convertImageData`'s
// custom run-length-encoded pixel format, ported in full as
// `encodeAppIconImage`.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PAppIcon.java
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Module/package/fingerprint identifiers `HuaweiP2PAppIcon` registers
/// itself under.
public enum AppIconP2PService {
    public static let module = "hw.unitedevice.notificationpushapp"
    public static let package = "in.huawei.NotificationAppIcon"
    public static let fingerprint = "SystemApp"
}

/// The two confirmed `msgType` values. Both are sent by *either* side
/// with a different meaning each way — see `AppIconAnnounceRequest`/
/// `AppIconDeviceRequest` (both `6001`) and `AppIconUploadResult`/
/// `AppIconDeviceStop` (both `6002`).
public enum AppIconMessageType: Int, Equatable {
    case iconRequest = 6001
    case uploadResult = 6002
}

// MARK: - Outgoing (phone -> watch)

/// Phone -> watch, `msgType` `6001`: announces a newly-installed app
/// that may need its icon pushed. Upstream's `processUpload` always
/// sends `retCode: 10000` here — not a real status code from the
/// watch's own list below, just this message's fixed opening value.
public struct AppIconAnnounceRequest: Equatable {
    public var appInfoHash: String
    public var appPkgName: String
    public var appName: String
    public var retCode: Int

    public init(appInfoHash: String, appPkgName: String, appName: String, retCode: Int = 10000) {
        self.appInfoHash = appInfoHash
        self.appPkgName = appPkgName
        self.appName = appName
        self.retCode = retCode
    }

    public func envelope() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "msgType": AppIconMessageType.iconRequest.rawValue,
            "msgBody": [
                "appInfoHash": appInfoHash,
                "appPkgName": appPkgName,
                "appName": appName,
                "retCode": retCode,
            ],
        ])
    }
}

/// Phone -> watch, `msgType` `6002`: the result of uploading the icon
/// file the watch asked for. `retCode` here is the *converted* code
/// from `appIconUploadResultCode(forDeviceRetCode:)`, not the original
/// `AppIconDeviceRequest.iconNeeded` one.
public struct AppIconUploadResult: Equatable {
    public var appPkgName: String
    public var retCode: Int
    public var appInfoHash: String

    public init(appPkgName: String, retCode: Int, appInfoHash: String) {
        self.appPkgName = appPkgName
        self.retCode = retCode
        self.appInfoHash = appInfoHash
    }

    public func envelope() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "msgType": AppIconMessageType.uploadResult.rawValue,
            "msgBody": [
                "appPkgName": appPkgName,
                "retCode": retCode,
                "appInfoHash": appInfoHash,
            ],
        ])
    }
}

// MARK: - Incoming (watch -> phone)

/// Watch -> phone, `msgType` `6001` (upstream's `deviceRequestIcon`).
/// Modeled as an enum, not one struct with optional fields, because
/// which fields upstream even *reads* depends on `retCode`: for
/// `10004`/`10005` it never reads `appInfoHash` at all; for anything
/// other than `10001`-`10005` it reads `appInfoHash` but not
/// `iconWidth`/`iconHeight`. Each case below reflects exactly what
/// upstream reads for that `retCode`, not a guess at what else might
/// be present.
public enum AppIconDeviceRequest: Equatable {
    /// `retCode == 10004 || retCode == 10005`: stop/skip this app.
    case stop(appPkgName: String, retCode: Int)
    /// `retCode == 10001 || 10002 || 10003`: the watch wants the icon
    /// at this size. Upstream separately validates `appPkgName`
    /// non-empty and both dimensions `> 0` before actually rendering
    /// anything (answering `10010` otherwise) — that validation is
    /// call-site behavior, not part of this message's own shape, so
    /// it isn't enforced by this initializer.
    case iconNeeded(appPkgName: String, appInfoHash: String, retCode: Int, iconWidth: Int, iconHeight: Int)
    /// Any other `retCode` — upstream's own fallback, answered with
    /// `AppIconUploadResult(retCode: 10010)`.
    case unknownRetCode(appPkgName: String, appInfoHash: String, retCode: Int)

    public init(msgBody: [String: Any]) throws {
        guard let retCode = msgBody["retCode"] as? Int else {
            throw TLVParseError("AppIconDeviceRequest: missing retCode")
        }
        guard let appPkgName = msgBody["appPkgName"] as? String else {
            throw TLVParseError("AppIconDeviceRequest: missing appPkgName")
        }
        if retCode == 10004 || retCode == 10005 {
            self = .stop(appPkgName: appPkgName, retCode: retCode)
            return
        }
        guard let appInfoHash = msgBody["appInfoHash"] as? String else {
            throw TLVParseError("AppIconDeviceRequest: missing appInfoHash")
        }
        if retCode == 10001 || retCode == 10002 || retCode == 10003 {
            guard let iconWidth = msgBody["iconWidth"] as? Int, let iconHeight = msgBody["iconHeight"] as? Int else {
                throw TLVParseError("AppIconDeviceRequest: missing iconWidth/iconHeight")
            }
            self = .iconNeeded(appPkgName: appPkgName, appInfoHash: appInfoHash, retCode: retCode, iconWidth: iconWidth, iconHeight: iconHeight)
            return
        }
        self = .unknownRetCode(appPkgName: appPkgName, appInfoHash: appInfoHash, retCode: retCode)
    }
}

/// Watch -> phone, `msgType` `6002` (upstream's `deviceStop`).
public struct AppIconDeviceStop: Equatable {
    public var appPkgName: String
    public var retCode: Int
    /// `true` only for `retCode == 10011` — upstream's one value that
    /// actually resets/advances the upload queue; every other value is
    /// logged but otherwise ignored by `deviceStop`.
    public var shouldStopCurrentUpload: Bool { retCode == 10011 }

    public init(msgBody: [String: Any]) throws {
        guard let appPkgName = msgBody["appPkgName"] as? String else {
            throw TLVParseError("AppIconDeviceStop: missing appPkgName")
        }
        guard let retCode = msgBody["retCode"] as? Int else {
            throw TLVParseError("AppIconDeviceStop: missing retCode")
        }
        self.appPkgName = appPkgName
        self.retCode = retCode
    }
}

/// Upstream's `handleData`: the outer `{"msgType":..., "msgBody":...}`
/// envelope, routed to the right incoming shape. A `msgType` other
/// than `6001`/`6002` is logged upstream as "unknown or not
/// implemented", not an error — modeled here as `nil`, a legitimate
/// (if unhandled) case, rather than thrown.
public enum AppIconIncomingMessage: Equatable {
    case deviceRequest(AppIconDeviceRequest)
    case deviceStop(AppIconDeviceStop)
}

public func parseAppIconMessage(_ data: Data) throws -> AppIconIncomingMessage? {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        throw TLVParseError("parseAppIconMessage: not a JSON object")
    }
    guard let msgType = root["msgType"] as? Int else {
        throw TLVParseError("parseAppIconMessage: missing msgType")
    }
    guard let msgBody = root["msgBody"] as? [String: Any] else {
        throw TLVParseError("parseAppIconMessage: missing msgBody")
    }
    switch msgType {
    case AppIconMessageType.iconRequest.rawValue:
        return .deviceRequest(try AppIconDeviceRequest(msgBody: msgBody))
    case AppIconMessageType.uploadResult.rawValue:
        return .deviceStop(try AppIconDeviceStop(msgBody: msgBody))
    default:
        return nil
    }
}

// MARK: - Small lookup tables

/// Upstream's `getType`: maps a watch-reported `retCode` (`10001`/
/// `10002`/`10003` — "icon needed at a given size") to a small "type"
/// number used only to build the uploaded file's name. Upstream's own
/// comment on the fallback: "Not sure".
public func appIconFileNameType(forDeviceRetCode retCode: Int) -> Int {
    switch retCode {
    case 10001: return 1
    case 10002: return 2
    case 10003: return 3
    default: return 2
    }
}

/// Upstream's `getSendFileName`: `"<hash>_<pkgNameWithoutDots>_<type>.bin"`.
public func appIconFileName(appPkgName: String, appInfoHash: String, retCode: Int) -> String {
    let type = appIconFileNameType(forDeviceRetCode: retCode)
    return "\(appInfoHash)_\(appPkgName.replacingOccurrences(of: ".", with: ""))_\(type).bin"
}

/// Upstream's `convertRetCode`: maps the watch's original request
/// `retCode` to the status code `AppIconUploadResult` echoes back after
/// the upload completes. Upstream's own comment on the fallback:
/// "Not sure".
public func appIconUploadResultCode(forDeviceRetCode retCode: Int) -> Int {
    switch retCode {
    case 10001: return 10006
    case 10002: return 10007
    case 10003: return 10008
    default: return 10007
    }
}

// MARK: - appInfoHash (Java String.hashCode(), transcribed exactly)

/// Java's `String.hashCode()`: `h = 31*h + c` over each UTF-16 code
/// unit, with 32-bit signed wraparound (`&*`/`&+` below). Iterates
/// `string.utf16` for the same reason `truncateByJavaCharCount` in
/// `ContactsP2PPackets.swift` does — matching Java's per-`char`
/// iteration (UTF-16 code units) rather than Swift's grapheme
/// clusters.
func javaStringHashCode(_ string: String) -> Int32 {
    var hash: Int32 = 0
    for unit in string.utf16 {
        hash = 31 &* hash &+ Int32(unit)
    }
    return hash
}

/// Upstream's `getAppHashInfo`: a correlation hash for one (package,
/// version) pair, lowercase-hex-encoded. Note the `ByteBuffer` here has
/// no explicit byte order set, so it uses Java's default — **big**-endian
/// — unlike `encodeAppIconImage`'s little-endian framing below, which
/// opts into `ByteOrder.LITTLE_ENDIAN` explicitly. Transcribed with
/// that exact asymmetry, not unified.
public func appIconHashInfo(packageName: String, versionCode: String) -> String {
    let hash = javaStringHashCode(packageName + versionCode)
    var be = hash.bigEndian
    var bytes: [UInt8] = []
    withUnsafeBytes(of: &be) { bytes.append(contentsOf: $0) }
    return bytes.map { String(format: "%02x", $0) }.joined()
}

// MARK: - convertImageData: the watch's custom RLE pixel format

/// Upstream's `convertImageData`: run-length-encodes 32-bit ARGB
/// pixels (row-major, same layout `Bitmap.getPixels` produces) for the
/// watch's custom icon format. An 8-byte little-endian header (two
/// fixed marker shorts, then width, then height) is followed by the
/// encoded pixel stream: a run of 1-3 identical pixels is written
/// literally (one 32-bit value per pixel, repeated); a run of 4 or
/// more is written as three 32-bit values instead — the marker
/// `0x23456789`, the pixel value, then the run length.
///
/// **A real ambiguity, transcribed as-is rather than fixed**: nothing
/// escapes a *literal*, non-repeated pixel whose value happens to
/// equal `0x23456789` — such a pixel would be indistinguishable from
/// the start of an RLE triplet to any decoder. Upstream has no decoder
/// for this format at all (it's phone -> watch only), so whether this
/// case is ever actually hit on real icon data is unconfirmed.
public func encodeAppIconImage(width: Int, height: Int, argbPixels: [UInt32]) -> [UInt8] {
    precondition(width >= 0 && height >= 0, "width/height must be non-negative")
    precondition(argbPixels.count == width * height, "argbPixels must have exactly width * height elements")

    var data: [UInt8] = []
    data.reserveCapacity(argbPixels.count * 3 + 8)

    func appendLE16(_ value: UInt16) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
    func appendLE32(_ value: UInt32) {
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    appendLE16(0x2345)
    appendLE16(0x8888)
    appendLE16(UInt16(width))
    appendLE16(UInt16(height))

    guard !argbPixels.isEmpty else { return data }

    var runLength = 1
    for j in 0..<argbPixels.count {
        let isRunBoundary = (j == argbPixels.count - 1) || (argbPixels[j] != argbPixels[j + 1])
        if isRunBoundary {
            if runLength < 4 {
                for _ in 0..<runLength {
                    appendLE32(argbPixels[j])
                }
            } else {
                appendLE32(0x23456789)
                appendLE32(argbPixels[j])
                appendLE32(UInt32(runLength))
            }
            runLength = 1
        } else {
            runLength += 1
        }
    }
    return data
}
