// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the App top-level service from:
//
//     Gadgetbridge — devices/huawei/packets/App.java
//     Copyright (C) 2024 Me7c7, Vitalii Tomin
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x2A — note this is a
// *service* id, in a completely separate numbering space from command
// ids, so this doesn't collide with CameraRemotePackets.swift's
// `cameraRemoteSetup` *command* id 0x2A within DeviceConfig's service
// 0x01; the two numbers happening to match is coincidence, not a
// shared namespace the way CameraRemote/DeviceConfig genuinely are).
// Covers deleting an installed watch app (AppDelete), listing
// installed apps (AppNames), and reading the watch's own device/OS
// parameters (AppInfoParams).
//
// Both response parsers that read a nested 0x81 container guard the
// whole block with `contains(0x81)` upstream — a response missing
// that tag isn't an error, it's just "nothing to report": `AppNames`
// returns an empty list, and `AppInfoParams` leaves every field at its
// Java-side zero/empty default. Ported the same way: neither function
// throws on a missing `0x81`, only on a required *inner* tag missing
// once `0x81` is confirmed present.

import Foundation

/// `App.id` upstream.
public enum AppService {
    public static let id: UInt8 = 0x2A
}

/// `App.InstalledAppInfo` upstream. Tag `0x08` is never used anywhere
/// in this struct — a real gap in upstream's own tag numbering
/// (`0x03`..`0x07`, then `0x09`, then a jump to `0x0D`), not an
/// omission on this port's part.
public struct InstalledAppInfo: Equatable {
    public let packageName: String
    public let version: String
    /// Upstream's own comment: "Most devices returns 0".
    public let size: Int
    public let appName: String
    /// Upstream's own comment: "Most devices returns 0".
    public let appTime: Int
    public let versionCode: Int
    public let packageType: Int8

    public init(
        packageName: String,
        version: String,
        size: Int,
        appName: String,
        appTime: Int,
        versionCode: Int,
        packageType: Int8
    ) {
        self.packageName = packageName
        self.version = version
        self.size = size
        self.appName = appName
        self.appTime = appTime
        self.versionCode = versionCode
        self.packageType = packageType
    }

    /// `InstalledAppInfo(HuaweiTLV)` upstream — every field here is
    /// read unguarded (no `contains()` check), so a response missing
    /// any of them throws.
    public init(tlv: HuaweiTLV) throws {
        packageName = try tlv.string(0x03)
        version = try tlv.string(0x04)
        size = Int(try tlv.int32(0x05))
        appName = try tlv.string(0x06)
        appTime = Int(try tlv.int32(0x07))
        versionCode = Int(try tlv.int32(0x09))
        packageType = Int8(bitPattern: try tlv.byte(0x0D))
    }
}

/// `App.AppDeviceParams` upstream — every field defaults to its
/// Java-side zero/empty value, used as-is when
/// `AppInfoParams.Response`'s outer tag `0x81` is absent entirely.
public struct AppDeviceParams: Equatable {
    /// Upstream's own comment: "38 - liteWearable".
    public var type: Int8
    public var osApiLevel: Int
    public var osVersion: String
    public var screenShape: String
    public var width: Int
    public var height: Int
    public var buildLevel: Int
    public var buildType: String

    public init(
        type: Int8 = 0,
        osApiLevel: Int = 0,
        osVersion: String = "",
        screenShape: String = "",
        width: Int = 0,
        height: Int = 0,
        buildLevel: Int = 0,
        buildType: String = ""
    ) {
        self.type = type
        self.osApiLevel = osApiLevel
        self.osVersion = osVersion
        self.screenShape = screenShape
        self.width = width
        self.height = height
        self.buildLevel = buildLevel
        self.buildType = buildType
    }
}

/// Builds the plaintext payload for `App.AppDelete.Request`
/// (`AppCommand.appDelete`, 0x01). The leading `(byte) 1` upstream
/// never has a name or explanation given to it; transcribed as-is
/// rather than guessed at. No response type is ported —
/// `AppDelete.Response` upstream is an empty `HuaweiPacket` subclass
/// with no `parseTlv()` override.
public enum AppDeleteRequest {
    public static let commandId: UInt8 = AppCommand.appDelete.rawValue

    public static func payload(packageName: String) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, UInt8(1))
            .put(0x02, packageName)
            .serialize()
    }
}

/// `App.AppNames` upstream (`AppCommand.appNames`, 0x03): lists the
/// watch's installed apps.
public enum AppNamesRequest {
    public static let commandId: UInt8 = AppCommand.appNames.rawValue

    /// `Request` upstream: an empty tag-only TLV, matching
    /// `new HuaweiTLV().put(0x81)`.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x81).serialize()
    }
}

/// Parses `App.AppNames.Response`.
public enum AppNamesResponse {
    /// Returns an empty array — not an error — when tag `0x81` is
    /// absent entirely, matching upstream's own `contains()` guard.
    public static func parse(_ tlv: HuaweiTLV) throws -> [InstalledAppInfo] {
        guard tlv.contains(0x81) else { return [] }
        return try tlv.object(0x81).objects(0x82).map { try InstalledAppInfo(tlv: $0) }
    }
}

/// `App.AppInfoParams` upstream (`AppCommand.appInfoParams`, 0x06):
/// reads the watch's own device/OS parameters.
public enum AppInfoParamsRequest {
    public static let commandId: UInt8 = AppCommand.appInfoParams.rawValue

    /// `Request` upstream: an empty tag-only TLV, matching
    /// `new HuaweiTLV().put(0x81)`.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x81).serialize()
    }
}

/// Parses `App.AppInfoParams.Response`.
public enum AppInfoParamsResponse {
    /// Returns `AppDeviceParams()` (every field at its Java-side
    /// default) — not an error — when tag `0x81` is absent entirely,
    /// matching upstream's own `contains()` guard. `type`/`osApiLevel`/
    /// `osVersion` are read unguarded once `0x81` is confirmed present
    /// (so they throw if missing at that point); the rest fall back to
    /// their defaults via their own individual `contains()` guards,
    /// exactly as upstream does.
    public static func parse(_ tlv: HuaweiTLV) throws -> AppDeviceParams {
        guard tlv.contains(0x81) else { return AppDeviceParams() }
        let subTlv = try tlv.object(0x81).object(0x82)

        var params = AppDeviceParams()
        params.type = Int8(bitPattern: try subTlv.byte(0x03))
        params.osApiLevel = Int(try subTlv.int32(0x04))
        params.osVersion = try subTlv.string(0x05)
        if subTlv.contains(0x06) { params.screenShape = try subTlv.string(0x06) }
        if subTlv.contains(0x07) { params.width = Int(try subTlv.int16(0x07)) }
        if subTlv.contains(0x08) { params.height = Int(try subTlv.int16(0x08)) }
        if subTlv.contains(0x09) { params.buildLevel = Int(try subTlv.int32(0x09)) }
        if subTlv.contains(0x0A) { params.buildType = try subTlv.string(0x0A) }
        return params
    }
}
