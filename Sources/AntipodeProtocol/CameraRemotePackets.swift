// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the CameraRemote feature from:
//
//     Gadgetbridge — devices/huawei/packets/CameraRemote.java
//     Copyright (C) 2024 Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// Confirmed directly from source, and worth flagging clearly:
// `CameraRemote.id = 0x01` is numerically identical to
// `DeviceConfig.id` (`HuaweiService.deviceConfig`) — this isn't a
// separate top-level service at all, just a second command grouping
// that happens to share `DeviceConfig`'s service namespace. This file
// reuses `HuaweiService.deviceConfig.rawValue` directly rather than
// declaring a new, misleadingly-independent service-id constant, and
// its two commands (0x29/0x2A) were added to the existing
// `DeviceConfigCommand` enum in Commands.swift rather than a new one.
//
// `CameraRemoteStatus.Request`'s TLV always sends the generic success
// code (tag 0x7F) — upstream's own comment: "All responses are async,
// and must be ACK-ed" — matching the same pattern already seen in
// `GpsAndTimePackets.swift`'s `GpsStatusRequest`.

import Foundation

/// `CameraRemote.CameraRemoteSetup.Request.Event` upstream.
public enum CameraRemoteSetupEvent: UInt8 {
    case enableCamera = 0x00
    case cameraStarted = 0x01
    case cameraStopped = 0x02
}

/// Builds the plaintext payload for
/// `CameraRemote.CameraRemoteSetup.Request`
/// (`DeviceConfigCommand.cameraRemoteSetup`, 0x2A): the phone telling
/// the watch about its own camera-remote UI state.
public enum CameraRemoteSetupRequest {
    public static let serviceId: UInt8 = HuaweiService.deviceConfig.rawValue
    public static let commandId: UInt8 = DeviceConfigCommand.cameraRemoteSetup.rawValue

    public static func payload(event: CameraRemoteSetupEvent) -> [UInt8] {
        HuaweiTLV().put(0x01, event.rawValue).serialize()
    }
}

/// `CameraRemote.CameraRemoteStatus.Request` upstream
/// (`DeviceConfigCommand.cameraRemoteStatus`, 0x29): always just an ack
/// carrying the generic success code — see this file's header comment.
public enum CameraRemoteStatusRequest {
    public static let serviceId: UInt8 = HuaweiService.deviceConfig.rawValue
    public static let commandId: UInt8 = DeviceConfigCommand.cameraRemoteStatus.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue).serialize()
    }
}

/// `CameraRemote.CameraRemoteStatus.Response.Event` upstream — a
/// **watch-initiated** notification of a camera-remote UI action, per
/// upstream's own comment on the request ("All responses are async").
public enum CameraRemoteStatusEvent: Equatable {
    case openCamera
    case takePicture
    case closeCamera
}

/// Parses `CameraRemote.CameraRemoteStatus.Response`.
public enum CameraRemoteStatusResponse {
    /// Upstream's `switch` on this same byte has no `default` branch,
    /// so a byte outside `1...3` leaves `this.event` at its silent
    /// default `null`, with no error raised at all — mirrored here as
    /// `nil` rather than throwing, to match that silent fall-through
    /// exactly rather than being stricter than upstream.
    public static func parse(_ tlv: HuaweiTLV) throws -> CameraRemoteStatusEvent? {
        switch try tlv.byte(0x01) {
        case 1: return .openCamera
        case 2: return .takePicture
        case 3: return .closeCamera
        default: return nil
        }
    }
}
