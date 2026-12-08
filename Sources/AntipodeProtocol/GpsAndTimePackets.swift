// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the GPS-data top-level service from:
//
//     Gadgetbridge — devices/huawei/packets/GpsAndTime.java
//     Copyright (C) 2024 Vitalii Tomin, Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// Like AlarmsPackets.swift, this is a non-P2P top-level service
// (service id 0x18) ported in the plain-payload-building style set by
// FitnessHistory.swift: pure functions/structs building a plaintext
// TLV payload, leaving envelope/encryption/framing composition to the
// caller. GpsAndTime.java sets `isEncrypted = true` on every request
// here, but that's upstream's own `HuaweiPacket` base-class default
// (`protected boolean isEncrypted = true;`) reaffirmed, not a special
// per-request override — nothing extra to port for that.
//
// Despite the filename, "time" sync isn't actually in this file —
// `GpsAndTime.java` only ever defines GPS-related requests/responses.
// Gadgetbridge's own time-sync packet lives in `DeviceConfig.java`
// (not yet ported here).
//
// Notable find while porting `GpsData.Request`: this is the first time
// this project has needed to *write* a floating-point TLV field, and
// `HuaweiTLV.put(int, Double)` turns out to be the odd one out among
// that class's own `put` overloads — see the addition this file
// required in TLV.swift (`HuaweiTLV.put(_:Double)`) for the full story
// on the confirmed little-endian-vs-big-endian asymmetry this
// uncovered.

import Foundation

/// `GpsAndTime.id` upstream.
public enum GpsAndTimeService {
    public static let id: UInt8 = 0x18
}

/// A lat/lon pair — used for both `GpsDataSample`'s real and
/// Mars-shifted coordinates (`GpsData.Request.GpsDataContainer`'s
/// `lat`/`lon` and `marsLat`/`marsLon` upstream).
public struct GpsLatLon: Equatable {
    public var lat: Double
    public var lon: Double

    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }
}

/// One point in a `GpsData` batch upload —
/// `GpsData.Request.GpsDataContainer` upstream. Every field is
/// optional, matching upstream's own `hasX`/`x` boolean-plus-value
/// pairs — ported here as native `Optional`s, the same idiom
/// `FitnessStepSample` (FitnessHistory.swift) already uses for its own
/// bitmap-gated fields.
public struct GpsDataSample: Equatable {
    public var speed: Int16?
    public var distance: Int32?
    public var altitude: Int16?
    public var totalDistance: Int32?
    public var startTime: Int32?
    public var endTime: Int32?
    public var latLon: GpsLatLon?
    public var marsLatLon: GpsLatLon?
    public var bearing: Double?
    public var accuracy: Double?

    public init(
        speed: Int16? = nil,
        distance: Int32? = nil,
        altitude: Int16? = nil,
        totalDistance: Int32? = nil,
        startTime: Int32? = nil,
        endTime: Int32? = nil,
        latLon: GpsLatLon? = nil,
        marsLatLon: GpsLatLon? = nil,
        bearing: Double? = nil,
        accuracy: Double? = nil
    ) {
        self.speed = speed
        self.distance = distance
        self.altitude = altitude
        self.totalDistance = totalDistance
        self.startTime = startTime
        self.endTime = endTime
        self.latLon = latLon
        self.marsLatLon = marsLatLon
        self.bearing = bearing
        self.accuracy = accuracy
    }

    /// Mirrors the `for (GpsDataContainer gpsData : gpsDataList)` loop
    /// body in `GpsData.Request`'s constructor: only tags for fields
    /// actually set are emitted.
    public func asTLV() -> HuaweiTLV {
        let tlv = HuaweiTLV()
        if let speed { tlv.put(0x03, speed) }
        if let distance { tlv.put(0x04, distance) }
        if let altitude { tlv.put(0x05, altitude) }
        if let totalDistance { tlv.put(0x06, totalDistance) }
        if let startTime { tlv.put(0x07, startTime) }
        if let endTime { tlv.put(0x08, endTime) }
        if let latLon {
            tlv.put(0x09, latLon.lat)
            tlv.put(0x0A, latLon.lon)
        }
        if let marsLatLon {
            tlv.put(0x0B, marsLatLon.lat)
            tlv.put(0x0C, marsLatLon.lon)
        }
        if let bearing { tlv.put(0x0D, bearing) }
        if let accuracy { tlv.put(0x0E, accuracy) }
        return tlv
    }
}

/// `GpsAndTime.GpsParameters` upstream (`GpsAndTimeCommand
/// .gpsParameters`, 0x01): asks the watch which optional GPS-data
/// fields it supports, and how it wants batched points delivered.
public enum GpsParametersRequest {
    public static let commandId: UInt8 = GpsAndTimeCommand.gpsParameters.rawValue

    /// `Request` upstream: an empty tag-only TLV, matching
    /// `new HuaweiTLV().put(0x81)`.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x81).serialize()
    }
}

/// Parses `GpsAndTime.GpsParameters.Response`. `format`/
/// `locationsPerMessage`/`threshold` default to `0` when absent,
/// matching upstream's own field initializers and `contains()`
/// guards; `supportBitmap`'s individual bits are exposed as named
/// booleans the same way upstream's constructor does, with no
/// bit left unnamed.
public struct GpsParameters: Equatable {
    public let supportBitmap: UInt8
    /// `1` to send a single location per message (command `0x03`
    /// below), `2` for multiple — upstream's own comment.
    public let format: UInt8
    /// Only meaningful when `format == 2`.
    public let locationsPerMessage: UInt8
    public let threshold: UInt8

    public let supportsSpeed: Bool
    public let supportsDistance: Bool
    public let supportsAltitude: Bool
    public let supportsTotalDistance: Bool
    public let supportsLatLon: Bool
    public let supportsMarsLatLon: Bool
    public let supportsDirection: Bool
    public let supportsPrecision: Bool

    public init(
        supportBitmap: UInt8,
        format: UInt8,
        locationsPerMessage: UInt8,
        threshold: UInt8,
        supportsSpeed: Bool,
        supportsDistance: Bool,
        supportsAltitude: Bool,
        supportsTotalDistance: Bool,
        supportsLatLon: Bool,
        supportsMarsLatLon: Bool,
        supportsDirection: Bool,
        supportsPrecision: Bool
    ) {
        self.supportBitmap = supportBitmap
        self.format = format
        self.locationsPerMessage = locationsPerMessage
        self.threshold = threshold
        self.supportsSpeed = supportsSpeed
        self.supportsDistance = supportsDistance
        self.supportsAltitude = supportsAltitude
        self.supportsTotalDistance = supportsTotalDistance
        self.supportsLatLon = supportsLatLon
        self.supportsMarsLatLon = supportsMarsLatLon
        self.supportsDirection = supportsDirection
        self.supportsPrecision = supportsPrecision
    }

    public static func parse(_ tlv: HuaweiTLV) throws -> GpsParameters {
        let subTlv = try tlv.object(0x81)
        let bitmap = try subTlv.byte(0x02)
        return GpsParameters(
            supportBitmap: bitmap,
            format: subTlv.contains(0x03) ? try subTlv.byte(0x03) : 0,
            locationsPerMessage: subTlv.contains(0x04) ? try subTlv.byte(0x04) : 0,
            threshold: subTlv.contains(0x05) ? try subTlv.byte(0x05) : 0,
            supportsSpeed: (bitmap & 0x01) != 0,
            supportsDistance: (bitmap & 0x02) != 0,
            supportsAltitude: (bitmap & 0x04) != 0,
            supportsTotalDistance: (bitmap & 0x08) != 0,
            supportsLatLon: (bitmap & 0x10) != 0,
            supportsMarsLatLon: (bitmap & 0x20) != 0,
            supportsDirection: (bitmap & 0x40) != 0,
            supportsPrecision: (bitmap & 0x80) != 0
        )
    }
}

/// `GpsAndTime.GpsStatus` upstream (`GpsAndTimeCommand.gpsStatus`,
/// 0x02). The request side always sends the generic success code —
/// upstream's own comment: "Currently only sends 'OK' value".
public enum GpsStatusRequest {
    public static let commandId: UInt8 = GpsAndTimeCommand.gpsStatus.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue).serialize()
    }
}

/// Parses `GpsAndTime.GpsStatus.Response`: whether the watch wants GPS
/// turned on. Upstream reads tag `0x01` unguarded (`getByte`, no
/// `contains()` check), so a response missing that tag throws here
/// too, rather than defaulting to `false`.
public enum GpsStatusResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> Bool {
        try tlv.byte(0x01) == 0x01
    }
}

/// Builds the plaintext payload for `GpsAndTime.GpsData.Request`
/// (`GpsAndTimeCommand.gpsData`, 0x03): streams a batch of GPS points,
/// presumably during an active workout or turn-by-turn navigation
/// session (see `DirectionP2PPackets.swift` for the latter — this
/// service and that P2P sub-service are separate mechanisms upstream
/// never ties together explicitly).
public enum GpsDataRequest {
    public static let commandId: UInt8 = GpsAndTimeCommand.gpsData.rawValue

    public static func payload(samples: [GpsDataSample]) -> [UInt8] {
        let samplesTLV = HuaweiTLV()
        for sample in samples {
            samplesTLV.put(0x82, object: sample.asTLV())
        }
        return HuaweiTLV().put(0x81, object: samplesTLV).serialize()
    }
}

/// Parses `GpsAndTime.GpsData.Response`. Upstream reads tag `0x7F`
/// (the generic result code — `ResultCode.swift`) unguarded
/// (`getInteger`, no `contains()` check), so a response missing that
/// tag throws here too, matching the same convention
/// `FileDownload0ARequestBlockResponse` already follows for the same
/// tag.
public enum GpsDataResponse {
    /// `true` when the watch wants the phone to stop sending GPS data:
    /// upstream's own comment: "If the response is not 0x000186A0,
    /// sending should be stopped".
    public static func parse(_ tlv: HuaweiTLV) throws -> Bool {
        try tlv.int32(huaweiResultCodeTag) != HuaweiResultCode.success.rawValue
    }
}

/// `GpsAndTime.CurrentGPSRequest` upstream
/// (`GpsAndTimeCommand.currentGpsRequest`, 0x07): a single one-off GPS
/// fix push, distinct from `GpsDataRequest`'s batched stream (no
/// response type is defined for it upstream).
public enum CurrentGPSRequest {
    public static let commandId: UInt8 = GpsAndTimeCommand.currentGpsRequest.rawValue

    public static func payload(timestamp: Int32, lat: Double, lon: Double) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, timestamp)
            .put(0x02, lat)
            .put(0x03, lon)
            .serialize()
    }
}
