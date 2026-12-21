// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the Watchface top-level service from:
//
//     Gadgetbridge — devices/huawei/packets/Watchface.java
//     Copyright (C) 2024 Vitalii Tomin
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x27): reading the watch's
// watchface capability parameters (max format version, screen
// width/height), listing/deleting/activating installed watchfaces,
// confirming a newly-installed one, and looking up display names for
// a set of installed watchfaces. Command ids run 0x01, 0x02, 0x03,
// then jump straight to 0x05, 0x06 -- 0x04 is never used anywhere in
// this file, a real gap in upstream's own numbering, transcribed as
// found rather than silently closed.

import Foundation

/// `Watchface.id` upstream.
public enum WatchfaceService {
    public static let id: UInt8 = 0x27
}

/// Thrown by `WatchfaceOperationRequest.payload` when `fileName` has no
/// `"_"` separator. Upstream's own `WatchfaceOperation.Request`
/// constructor reads `fileName.split("_")[1]` completely unguarded --
/// a malformed `fileName` throws `ArrayIndexOutOfBoundsException`
/// there (an unchecked exception, so in practice this is already a
/// crash upstream too, not a handled case). This is the one place in
/// `Watchface.java` that doesn't defensively handle a missing version
/// suffix -- contrast `WatchfaceConfirmRequest.payload` below, whose
/// upstream counterpart (`WatchfaceConfirm.Request`) explicitly falls
/// back to an empty version string instead. A confirmed asymmetry
/// between two sibling request constructors in the same file,
/// transcribed as found rather than smoothed over.
public struct InvalidWatchfaceFileNameError: Error {
    public let fileName: String
    public init(fileName: String) { self.fileName = fileName }
}

/// `Watchface.WatchfaceDeviceParams` upstream -- every field defaults
/// to its Java-side value. Note `supportFileType`/`sort` both default
/// to `1`, not `0`, matching the Java field initializers exactly.
public struct WatchfaceDeviceParams: Equatable {
    public var maxVersion: String
    public var width: Int
    public var height: Int
    public var supportFileType: Int8
    public var sort: Int8
    public var otherWatchfaceVersions: String

    public init(
        maxVersion: String = "",
        width: Int = 0,
        height: Int = 0,
        supportFileType: Int8 = 1,
        sort: Int8 = 1,
        otherWatchfaceVersions: String = ""
    ) {
        self.maxVersion = maxVersion
        self.width = width
        self.height = height
        self.supportFileType = supportFileType
        self.sort = sort
        self.otherWatchfaceVersions = otherWatchfaceVersions
    }
}

/// `Watchface.InstalledWatchfaceInfo` upstream.
public struct InstalledWatchfaceInfo: Equatable {
    public let fileName: String
    public let version: String
    public let type: Int8
    /// Upstream's own bit layout comment for this field, transcribed
    /// verbatim, "???" included -- note this comment is textually
    /// positioned directly above the *`expandedType`* field upstream,
    /// but every one of the `isXxx()` accessor methods below actually
    /// reads the separate `type` field instead, never `expandedType`.
    /// A confirmed mismatch between where this bit-layout comment sits
    /// and what it actually documents, not something this port
    /// resolves by moving the comment or redirecting the accessors --
    /// both are transcribed exactly as shipped:
    /// - bit 0: is current
    /// - bit 1: is factory preset
    /// - bit 2: ???
    /// - bit 3: editable
    /// - bit 4: video
    /// - bit 5: photo
    /// - bit 6: tryout (trial version)
    /// - bit 7: kaleidoscope
    public let expandedType: Int8

    public init(fileName: String, version: String, type: Int8, expandedType: Int8 = 0) {
        self.fileName = fileName
        self.version = version
        self.type = type
        self.expandedType = expandedType
    }

    /// `InstalledWatchfaceInfo(HuaweiTLV)` upstream: `fileName`/
    /// `version`/`type` are read unguarded; `expandedType` is
    /// `contains()`-guarded and optional.
    public init(tlv: HuaweiTLV) throws {
        fileName = try tlv.string(0x03)
        version = try tlv.string(0x04)
        type = Int8(bitPattern: try tlv.byte(0x05))
        expandedType = tlv.contains(0x07) ? Int8(bitPattern: try tlv.byte(0x07)) : 0
    }

    // Bit tests on `type` -- **not** `expandedType`, see that field's
    // doc comment above -- matching upstream's `isXxx()` helpers
    // exactly. There's no accessor for bit 2 upstream either,
    // consistent with its own "???" comment.
    public var isCurrent: Bool { (type & 1) == 1 }
    public var isFactory: Bool { ((type >> 1) & 1) == 1 }
    public var isEditable: Bool { ((type >> 3) & 1) == 1 }
    public var isVideo: Bool { ((type >> 4) & 1) == 1 }
    public var isPhoto: Bool { ((type >> 5) & 1) == 1 }
    public var isTryout: Bool { ((type >> 6) & 1) == 1 }
    public var isKaleidoscope: Bool { ((type >> 7) & 1) == 1 }
}

/// `Watchface.WatchfaceParams` upstream (command 0x01): reads the
/// watch's watchface capability parameters.
public enum WatchfaceParamsRequest {
    public static let commandId: UInt8 = WatchfaceCommand.watchfaceParams.rawValue

    /// `Request` upstream: six bare tags, no values.
    public static func payload() -> [UInt8] {
        HuaweiTLV()
            .put(0x01)
            .put(0x02)
            .put(0x03)
            .put(0x04)
            .put(0x05)
            .put(0x0E)
            .put(0x0F)
            .serialize()
    }
}

/// Parses `Watchface.WatchfaceParams.Response`.
public enum WatchfaceParamsResponse {
    /// Every field except `otherWatchfaceVersions` (tag `0x06`, the
    /// only one upstream guards with `contains()`) is read unguarded,
    /// so a response missing any of the others throws. `width`/
    /// `height` go through `asInteger` (mirroring upstream's own
    /// `getAsInteger`), since their wire width isn't fixed at 4 bytes.
    public static func parse(_ tlv: HuaweiTLV) throws -> WatchfaceDeviceParams {
        var params = WatchfaceDeviceParams()
        params.maxVersion = try tlv.string(0x01)
        params.width = try tlv.asInteger(0x02)
        params.height = try tlv.asInteger(0x03)
        params.supportFileType = Int8(bitPattern: try tlv.byte(0x04))
        params.sort = Int8(bitPattern: try tlv.byte(0x05))
        if tlv.contains(0x06) { params.otherWatchfaceVersions = try tlv.string(0x06) }
        return params
    }
}

/// `Watchface.DeviceWatchInfo` upstream (command 0x02): lists the
/// watch's installed watchfaces.
public enum DeviceWatchInfoRequest {
    public static let commandId: UInt8 = WatchfaceCommand.deviceWatchInfo.rawValue

    /// `Request` upstream: a bare tag `0x01`, plus tag `0x06` always
    /// carrying the fixed byte `0x03`. Upstream's own comment on that
    /// byte, transcribed verbatim rather than resolved: "3 - overseas
    /// non-test, 2 - test, 1 - null?" -- the constructor never exposes
    /// a way to choose a different value, so this port doesn't invent
    /// one either.
    public static func payload() -> [UInt8] {
        HuaweiTLV()
            .put(0x01)
            .put(0x06, UInt8(0x03))
            .serialize()
    }
}

/// Parses `Watchface.DeviceWatchInfo.Response`.
public enum DeviceWatchInfoResponse {
    /// Returns an empty array -- not an error -- when tag `0x81` is
    /// absent entirely, matching upstream's own `contains()` guard
    /// around the whole loop.
    public static func parse(_ tlv: HuaweiTLV) throws -> [InstalledWatchfaceInfo] {
        guard tlv.contains(0x81) else { return [] }
        return try tlv.object(0x81).objects(0x82).map { try InstalledWatchfaceInfo(tlv: $0) }
    }
}

/// `Watchface.WatchfaceOperation`'s two operation codes (command
/// 0x03), confirmed from source.
public enum WatchfaceOperationCode: UInt8 {
    case active = 1
    case delete = 2
}

/// `Watchface.WatchfaceOperation` upstream (command 0x03): activates
/// or deletes an installed watchface by file name. No response type
/// is ported -- `WatchfaceOperation.Response` upstream is an empty
/// `HuaweiPacket` subclass with no `parseTlv()` override.
public enum WatchfaceOperationRequest {
    public static let commandId: UInt8 = WatchfaceCommand.watchfaceOperation.rawValue

    /// `fileName` is expected in upstream's own `"<file>_<version>"`
    /// shape (`InstalledWatchfaceInfo.fileName` is built the same way
    /// by `WatchfaceConfirmResponse` below). See
    /// `InvalidWatchfaceFileNameError`'s doc comment for why this
    /// throws rather than silently defaulting, unlike the sibling
    /// `WatchfaceConfirmRequest.payload` below.
    public static func payload(fileName: String, operation: WatchfaceOperationCode) throws -> [UInt8] {
        // Corrected 2026-12-21: Java's `split("_")` drops *trailing*
        // empty strings, so `"name_"` yields one element and crashes
        // upstream too. An earlier version of this port accepted it.
        var parts = fileName.split(separator: "_", omittingEmptySubsequences: false)
        while parts.last?.isEmpty == true { parts.removeLast() }
        guard parts.count > 1 else {
            throw InvalidWatchfaceFileNameError(fileName: fileName)
        }
        return HuaweiTLV()
            .put(0x01, String(parts[0]))
            .put(0x02, String(parts[1]))
            .put(0x03, operation.rawValue)
            .serialize()
    }
}

/// `Watchface.WatchfaceConfirm` upstream (command 0x05): acknowledges
/// a newly-installed watchface.
public enum WatchfaceConfirmRequest {
    public static let commandId: UInt8 = WatchfaceCommand.watchfaceConfirm.rawValue

    /// Unlike `WatchfaceOperationRequest.payload` above, upstream's
    /// `WatchfaceConfirm.Request` constructor *does* guard the version
    /// component: a `fileName` with no `"_"` gets an empty-string
    /// version rather than crashing. Mirrored here the same way.
    public static func payload(fileName: String) -> [UInt8] {
        let parts = fileName.split(separator: "_", omittingEmptySubsequences: false)
        let file = parts.first.map(String.init) ?? ""
        let version = parts.count > 1 ? String(parts[1]) : ""
        return HuaweiTLV()
            .put(0x01, file)
            .put(0x02, version)
            .put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue)
            .serialize()
    }
}

/// `Watchface.WatchfaceConfirm.Response` upstream, as a single result
/// value rather than a mutable `Response` object. `fileName` here is
/// upstream's own recombined `name + "_" + version` composite field,
/// not split back out into separate properties.
public struct WatchfaceConfirmResult: Equatable {
    public let fileName: String
    public let reportType: Int
}

/// Parses `Watchface.WatchfaceConfirm.Response`.
public enum WatchfaceConfirmResponse {
    /// `name`/`version` (tags `0x01`/`0x02`) are read unguarded;
    /// `reportType` (tag `0x03`) is `contains()`-guarded, defaulting to
    /// `0` when absent, exactly as upstream's own `int reportType = 0`
    /// field initializer does.
    public static func parse(_ tlv: HuaweiTLV) throws -> WatchfaceConfirmResult {
        let name = try tlv.string(0x01)
        let version = try tlv.string(0x02)
        let reportType = tlv.contains(0x03) ? try tlv.asInteger(0x03) : 0
        return WatchfaceConfirmResult(fileName: "\(name)_\(version)", reportType: reportType)
    }
}

/// `Watchface.WatchfaceNameInfo` upstream (command 0x06): looks up
/// display names for a set of installed watchfaces by file name.
public enum WatchfaceNameInfoRequest {
    public static let commandId: UInt8 = WatchfaceCommand.watchfaceNameInfo.rawValue

    /// Upstream carries its own `// TODO: ask name only for custom
    /// watchfaces` above this loop, but the shipped code always asks
    /// for every watchface passed in regardless -- transcribed as
    /// shipped, TODO noted rather than acted on.
    public static func payload(watchfaceList: [InstalledWatchfaceInfo]) -> [UInt8] {
        let tlvList = HuaweiTLV()
        for watchface in watchfaceList {
            let wfTlv = HuaweiTLV().put(0x04, watchface.fileName)
            tlvList.put(0x83, object: wfTlv)
        }
        return HuaweiTLV()
            .put(0x01, UInt8(1))
            .put(0x82, object: tlvList)
            .serialize()
    }
}

/// Parses `Watchface.WatchfaceNameInfo.Response`.
public enum WatchfaceNameInfoResponse {
    /// Returns an empty dictionary -- not an error -- when tag `0x82`
    /// is absent entirely, matching upstream's own `contains()` guard
    /// around the whole loop. Keyed by file name (tag `0x04`), valued
    /// by display name (tag `0x05`), both unguarded once `0x82` and an
    /// individual `0x83` entry are present.
    public static func parse(_ tlv: HuaweiTLV) throws -> [String: String] {
        guard tlv.contains(0x82) else { return [:] }
        var result: [String: String] = [:]
        for subTlv in try tlv.object(0x82).objects(0x83) {
            result[try subTlv.string(0x04)] = try subTlv.string(0x05)
        }
        return result
    }
}
