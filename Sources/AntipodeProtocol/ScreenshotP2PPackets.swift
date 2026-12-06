// Antipode — an independent iOS client for Huawei wearables
//
// A sixth concrete P2P sub-service (see P2PPackets.swift for the
// shared outer envelope): watch -> phone screenshot transfer, the
// first in this family that's a real image-transfer path rather than
// a metadata/config push. Negotiation is two small JSON exchanges
// (the watch announces its crop/compression capabilities, the phone
// accepts or rejects them), after which the actual screenshot bytes
// arrive over the file-transfer side of the P2P channel
// (`handleFile(filename:data:)`, a transfer mechanism this project
// hasn't ported — the same kind of separate channel Contacts/Calendar
// use for their own file uploads, just in the opposite direction).
//
// Scope note, same reasoning as the rest of this P2P family: this
// ports the JSON message shapes and the one real piece of pure
// decision logic upstream has (`handleData`'s accept/reject check),
// not the Android image pipeline wrapped around the screenshot once
// it arrives. `handleFile` decodes the received bytes with Android's
// `BitmapFactory`, optionally crops them with `Canvas`/`Paint` drawing
// (a circular crop for `watchType == 1`; a genuinely unimplemented
// `// TODO:` stub upstream for `watchType == 2`, rounded corners,
// which just returns the image unchanged; and a documented "I don't
// know what to do here, save as-is" passthrough for any other
// `watchType`), and saves the result through either a legacy
// `FileOutputStream` path or `MediaStore`, branching on the Android
// SDK version. None of that is a wire-protocol detail, and
// anti-aliased `Canvas` drawing has no deterministic byte-for-byte
// output to transcribe faithfully even if it were in scope. This
// project leaves the actual decode/crop/save pipeline to whatever
// iOS-side image stack eventually receives these bytes, while
// recording the confirmed crop-geometry constants below (border
// width, colors, crop inset) for that future work to start from.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PScreenshotService.java
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// (`HuaweiP2PWakeAppScreenshot.java`, the other file in upstream's
// screenshot pair, is pure Android app-link/intent wiring — how the
// phone's own screenshot-viewer app wakes this service via a URI —
// with no protocol content of its own; nothing from it is ported.)
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// None of this is confirmed against a live capture; see RESEARCH.md.

import Foundation

// MARK: - Service identity

public enum ScreenshotP2PService {
    public static let module = "hw.unitedevice.screenshot"
    public static let package = "com.huawei.watch.screenshot"
    public static let fingerprint = "SystemApp"
}

// MARK: - Incoming: the watch's device/crop config (watch -> phone)

/// Upstream's `DeviceInfo`, parsed from `handleData`'s JSON via Gson.
/// Every `int` field is a Java primitive (not a boxed `Integer`), so
/// Gson silently leaves it at `0` when the JSON omits the key rather
/// than failing to parse — this type's custom `Decodable` conformance
/// (below) reproduces that exact leniency with `decodeIfPresent(...) ?? 0`,
/// rather than making these fields required and failing the whole
/// decode on a field this project hasn't confirmed the watch always
/// sends.
public struct ScreenshotDeviceInfo: Equatable {
    public struct BezierCurvePoint: Codable, Equatable {
        public var inPoint: [[Float]]
        public var outPoint: [[Float]]

        public init(inPoint: [[Float]] = [], outPoint: [[Float]] = []) {
            self.inPoint = inPoint
            self.outPoint = outPoint
        }
    }

    public var bezierCurvePoint: BezierCurvePoint?
    public var cutout: Int
    public var compressionAlgorithm: Int
    public var photoHeight: Int
    public var radius: [Float]?
    public var photoWidth: Int
    public var roundedCutType: Int
    public var startPointX: Int
    public var startPointY: Int
    public var watchType: Int

    public init(
        bezierCurvePoint: BezierCurvePoint? = nil,
        cutout: Int = 0,
        compressionAlgorithm: Int = 0,
        photoHeight: Int = 0,
        radius: [Float]? = nil,
        photoWidth: Int = 0,
        roundedCutType: Int = 0,
        startPointX: Int = 0,
        startPointY: Int = 0,
        watchType: Int = 0
    ) {
        self.bezierCurvePoint = bezierCurvePoint
        self.cutout = cutout
        self.compressionAlgorithm = compressionAlgorithm
        self.photoHeight = photoHeight
        self.radius = radius
        self.photoWidth = photoWidth
        self.roundedCutType = roundedCutType
        self.startPointX = startPointX
        self.startPointY = startPointY
        self.watchType = watchType
    }
}

extension ScreenshotDeviceInfo: Decodable {
    enum CodingKeys: String, CodingKey {
        case bezierCurvePoint
        case cutout
        case compressionAlgorithm
        case photoHeight
        case radius
        case photoWidth
        case roundedCutType
        case startPointX
        case startPointY
        case watchType
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        bezierCurvePoint = try container.decodeIfPresent(BezierCurvePoint.self, forKey: .bezierCurvePoint)
        cutout = try container.decodeIfPresent(Int.self, forKey: .cutout) ?? 0
        compressionAlgorithm = try container.decodeIfPresent(Int.self, forKey: .compressionAlgorithm) ?? 0
        photoHeight = try container.decodeIfPresent(Int.self, forKey: .photoHeight) ?? 0
        radius = try container.decodeIfPresent([Float].self, forKey: .radius)
        photoWidth = try container.decodeIfPresent(Int.self, forKey: .photoWidth) ?? 0
        roundedCutType = try container.decodeIfPresent(Int.self, forKey: .roundedCutType) ?? 0
        startPointX = try container.decodeIfPresent(Int.self, forKey: .startPointX) ?? 0
        startPointY = try container.decodeIfPresent(Int.self, forKey: .startPointY) ?? 0
        watchType = try container.decodeIfPresent(Int.self, forKey: .watchType) ?? 0
    }
}

// MARK: - Outgoing: negotiation and acks (phone -> watch)

/// The only two `statusCode` values upstream ever sends, reused across
/// all three outgoing response shapes below with the same two
/// meanings each time: accepted/success, or rejected/error. Upstream
/// never distinguishes *why* something was rejected (a parse failure
/// and an unsupported `compressionAlgorithm` both collapse to the same
/// `.rejected` value) — transcribed as that same coarse two-state
/// signal, not split into finer cases this project would have to
/// invent.
public enum ScreenshotAckStatus: Int, Equatable {
    case accepted = 1
    case rejected = 2
}

/// Upstream's `startServiceData()`, sent once via `sendNegotiateConfig()`
/// to kick off a screenshot session. Every field is a hardcoded
/// literal upstream and never varies — modeled as a namespace with no
/// stored properties, rather than inventing parameters nothing
/// upstream ever sets.
public enum ScreenshotNegotiateRequest {
    public static func envelope() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "operateType": 1,
            "statusCode": 1,
            "hasPermission": 1,
        ])
    }
}

/// Upstream's `createResponse(i)`: the ack sent back after `handleData`
/// parses (or fails to parse, or rejects) the watch's
/// `ScreenshotDeviceInfo` config.
public struct ScreenshotConfigAckResponse: Equatable {
    public var statusCode: ScreenshotAckStatus

    public init(statusCode: ScreenshotAckStatus) {
        self.statusCode = statusCode
    }

    public func envelope() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "operateType": 3,
            "statusCode": statusCode.rawValue,
        ])
    }
}

/// Upstream's `createDownloadResponse(filename, i)`: the ack sent back
/// after `handleFile` receives (or fails to receive/decode/save) a
/// screenshot file.
public struct ScreenshotDownloadResponse: Equatable {
    public var fileName: String
    public var statusCode: ScreenshotAckStatus

    public init(fileName: String, statusCode: ScreenshotAckStatus) {
        self.fileName = fileName
        self.statusCode = statusCode
    }

    public func envelope() throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "operateType": 2,
            "fileName": fileName,
            "statusCode": statusCode.rawValue,
        ])
    }
}

// MARK: - The one real decision: accept or reject a config

/// Upstream's `handleData`: a config is only ever accepted when
/// `compressionAlgorithm == 1`. Any other value, a `deviceInfo` that
/// failed to parse at all (`nil` here), is rejected — and, exactly as
/// upstream only assigns `this.deviceInfo` inside the `status == 1`
/// branch, a successfully-parsed-but-rejected config is discarded
/// here too (`accepted` is `nil`), not retained for later use.
public func screenshotConfigAckStatus(
    for deviceInfo: ScreenshotDeviceInfo?
) -> (status: ScreenshotAckStatus, accepted: ScreenshotDeviceInfo?) {
    guard let deviceInfo = deviceInfo, deviceInfo.compressionAlgorithm == 1 else {
        return (.rejected, nil)
    }
    return (.accepted, deviceInfo)
}

// MARK: - Crop geometry (confirmed constants; cropping itself is out of scope)

/// Confirmed geometry constants from `handleFile`'s Android
/// `Canvas`/`Paint` circular-crop pipeline, recorded for whatever
/// iOS-side image stack eventually implements the actual crop — not
/// implemented here (see this file's header for why). These only
/// apply when `ScreenshotDeviceInfo.cutout == 1` and `watchType == 1`;
/// `watchType == 2` (rounded corners) is upstream's own unimplemented
/// `// TODO:` stub (returns the image unchanged), and any other
/// `watchType` falls through to the same "save as-is" passthrough by
/// upstream's own admission ("I don't know what to do here").
public enum ScreenshotCropGeometry {
    /// Pixels trimmed from each side of the source image before the
    /// circular crop is drawn.
    public static let pixelsToCrop = 1
    /// Width, in pixels, of the circle's border stroke.
    public static let cropBorderWidth = 2
    /// The border stroke color — opaque black (Android's `Color.BLACK`).
    public static let cropBorderColorARGB: UInt32 = 0xFF00_0000
    /// The canvas background color behind the circular crop — opaque
    /// white (Android's `Color.WHITE`).
    public static let cropBackgroundColorARGB: UInt32 = 0xFFFF_FFFF
}
