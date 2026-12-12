// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Weather.java
//     Copyright (C) 2024 Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x0F): pushing current
// conditions and a multi-day/hourly forecast to the watch, and reading
// back which weather capabilities a given device actually supports.
// `WeatherCommand`/`HuaweiService.weather` were already fully
// scaffolded (all 10 command ids, matching this file's own command
// classes exactly) from an earlier session; only this packet-building/
// parsing file itself was missing.

import Foundation

/// `Weather.id` upstream.
public enum WeatherService {
    public static let id: UInt8 = 0x0F
}

// MARK: - Settings

/// `Weather.Settings` upstream: not itself a parsed packet, but a
/// capability bag the caller assembles from *several* of this file's
/// own `...Support` responses before building an outgoing request —
/// `WeatherSupportResponse` fills the first 8 fields,
/// `WeatherExtendedSupportResponse` the next 4,
/// `WeatherSunMoonSupportResponse` the 2 after that. `uvIndexSupported`
/// is the one exception: upstream's own comment marks it
/// "// ExpandCapabilityRequest", and nothing in this file (or its
/// three `...Support` response classes) ever sets it -- it's
/// populated from a capability packet outside Weather.java entirely,
/// confirmed by its absence from every `parseTlv()` here. This port
/// leaves it a plain settable field for the same reason: the caller
/// fills it in from wherever upstream actually gets it.
public struct WeatherSettings: Equatable {
    // WeatherSupportResponse
    public var weatherSupported: Bool = false
    public var windSupported: Bool = false
    public var pm25Supported: Bool = false
    public var temperatureSupported: Bool = false
    public var locationNameSupported: Bool = false
    public var currentTemperatureSupported: Bool = false
    public var unitSupported: Bool = false
    public var airQualityIndexSupported: Bool = false

    // WeatherExtendedSupportResponse
    public var timeSupported: Bool = false
    public var sourceSupported: Bool = false
    public var weatherIconSupported: Bool = false
    public var extendedHourlyForecast: Bool = false

    // WeatherSunMoonSupportResponse
    public var sunRiseSetSupported: Bool = false
    public var moonPhaseSupported: Bool = false

    // Set from elsewhere entirely -- see this type's own doc comment.
    public var uvIndexSupported: Bool = false

    public init() {}
}

// MARK: - WeatherIcon

/// `Weather.WeatherIcon` upstream, together with its two conversion
/// functions `iconToByte`/`byteToIcon`, folded into one raw-`UInt8`
/// enum. This works cleanly as a raw-value enum because every case
/// upstream maps to a single, distinct byte on both the encode and
/// decode side: `iconToByte`'s `default` branch (byte `0x63`) is only
/// ever reached for `UNKNOWN` (every other declared case has its own
/// explicit arm), and `byteToIcon`'s `default` branch (decoding to
/// `UNKNOWN`) is mirrored below via `WeatherIcon(rawValue:) ?? .unknown`
/// rather than a second switch. Bytes `0x24`-`0x34` are a genuine,
/// unused gap between `.windy` (`0x23`) and `.hazy` (`0x35`) --
/// confirmed directly from source, not a transcription gap here.
public enum WeatherIcon: UInt8, Equatable {
    case sunny = 0x00
    case cloudy = 0x01
    case overcast = 0x02
    case showers = 0x03
    case thunderstorms = 0x04
    case thunderAndHail = 0x05
    case sleet = 0x06
    case lightRain = 0x07
    case rain = 0x08
    case heavyRain = 0x09
    case rainStorm = 0x0A
    case heavyRainStorms = 0x0B
    case severeRainStorms = 0x0C
    case snowFlurries = 0x0D
    case lightSnow = 0x0E
    case snow = 0x0F
    case heavySnow = 0x10
    case snowstorms = 0x11
    case fog = 0x12
    case freezingRain = 0x13
    case dustStorm = 0x14
    case lightToModerateRain = 0x15
    case moderateToHeavyRain = 0x16
    case heavyToSevereRain = 0x17
    case heavyToTorrentialRain = 0x18
    case severeToTorrentialRain = 0x19
    case lightToModerateSnow = 0x1A
    case moderateToHeavySnow = 0x1B
    case heavySnowToBlizzard = 0x1C
    case dust = 0x1D
    case sand = 0x1E
    case sandstorms = 0x1F
    case freezing = 0x20 // upstream comment: misses small/non-moving icon
    case hot = 0x21 // upstream comment: misses small/non-moving icon
    case cold = 0x22 // upstream comment: misses small/non-moving icon
    case windy = 0x23
    case hazy = 0x35
    /// `byteToIcon`'s decode-side fallback *and* `iconToByte`'s
    /// encode-side fallback (`0x63`) -- upstream's own comment on that
    /// byte: "Any higher and the current weather breaks".
    case unknown = 0x63
}

/// `Weather.byteToIcon` upstream.
public func weatherIcon(fromByte byte: UInt8) -> WeatherIcon {
    WeatherIcon(rawValue: byte) ?? .unknown
}

// MARK: - HuaweiTemperatureFormat

/// `Weather.HuaweiTemperatureFormat` upstream, with its
/// `temperatureFormatToByte` folded in as the raw value. Upstream has
/// no corresponding decode direction (`byteToTemperatureFormat`
/// doesn't exist) -- this value only ever flows phone -> watch.
public enum WeatherTemperatureFormat: UInt8, Equatable {
    case celsius = 0
    case fahrenheit = 1
}

// MARK: - MoonPhase

/// `Weather.MoonPhase` upstream, with `moonPhaseToByte` folded in as
/// the raw value. Unlike `WeatherIcon`, decoding an unmapped byte
/// (`byteToMoonPhase`'s `default` branch, or `0` -- no case is `0`)
/// yields upstream's own `null`, mirrored here as `nil` rather than a
/// catch-all case.
public enum WeatherMoonPhase: UInt8, Equatable {
    case newMoon = 1
    case waxingCrescent = 2
    case firstQuarter = 3
    case waxingGibbous = 4
    case fullMoon = 5
    case waningGibbous = 6
    case thirdQuarter = 7
    case waningCrescent = 8
}

/// `Weather.byteToMoonPhase` upstream.
public func weatherMoonPhase(fromByte byte: UInt8) -> WeatherMoonPhase? {
    WeatherMoonPhase(rawValue: byte)
}

/// `Weather.degreesToMoonPhase` upstream: a public utility, not called
/// anywhere within `Weather.java` itself, presumably used by whichever
/// orchestration layer assembles a `WeatherDayData.moonPhase` before
/// calling `WeatherForecastDataRequest.payload(...)` -- ported here
/// regardless since it's part of this file's own public API surface,
/// not a dependency read-only for byte codes.
public func weatherDegreesToMoonPhase(_ degrees: Int) -> WeatherMoonPhase? {
    let leeway = 6 // upstream comment: give some leeway for the new moon, first quarter, full moon, and third quarter
    if degrees < 0 || degrees > 360 {
        return nil
    } else if degrees >= 360 - leeway || degrees <= leeway {
        return .newMoon
    } else if degrees < 90 {
        return .waxingCrescent
    } else if degrees <= 90 + leeway {
        return .firstQuarter
    } else if degrees < 180 - leeway {
        return .waxingGibbous
    } else if degrees <= 180 + leeway {
        return .fullMoon
    } else if degrees < 270 - leeway {
        return .waningGibbous
    } else if degrees <= 270 + leeway {
        return .thirdQuarter
    } else {
        return .waningCrescent
    }
}

/// `Weather.convertWindDirection` upstream: degrees -> an 8-point
/// compass index (`0` for "no wind", `1`=NE ... `8`=N), used only by
/// `WeatherCurrentWeatherRequest` to pack a direction into the high
/// byte of its combined "wind" value.
private func weatherConvertWindDirection(_ degrees: Int) -> Int {
    if degrees < 0 || degrees > 360 {
        return 0
    }
    let val = Int((Double(degrees) / 45.0) + 0.5) % 8
    return val == 0 ? 8 : val
}

// MARK: - ErrorCode

/// `Weather.ErrorCode` upstream, with `errorCodeToByte` folded in as
/// the raw value.
public enum WeatherErrorCode: UInt8, Equatable {
    case networkError = 0
    case gpsPermissionError = 1
    case weatherDisabled = 2
}

// MARK: - CurrentWeatherRequest (command 0x01)

/// `Weather.CurrentWeatherRequest` upstream: phone -> watch only, no
/// response type exists for it. Every parameter below mirrors one of
/// upstream's boxed, nullable Java parameters (`Byte`/`Short`/
/// `Integer`/`Float`), each gated on its own `Settings` flag exactly
/// as upstream gates it -- including the one genuinely odd gate: the
/// `0x81` sub-container is written whenever `weatherIconSupported ||
/// windSupported`, *not* whenever `icon`/`windSpeed`/`windDirection`
/// are actually non-nil, so it's possible (if `weatherIconSupported`
/// is `true` but `icon` is `nil`, and `windSupported` is `false`) for
/// an empty `0x81` object to be sent -- confirmed directly from
/// source, not a bug this port introduces. Tag `0x0D` is skipped
/// (`0x0C` then `0x0E`), a real gap in upstream's own tag numbering.
public enum WeatherCurrentWeatherRequest {
    public static let commandId: UInt8 = WeatherCommand.currentWeatherRequest.rawValue

    public static func payload(
        settings: WeatherSettings,
        icon: WeatherIcon? = nil,
        windDirectionDegrees: Int? = nil,
        windSpeed: Int8? = nil,
        lowestTemperature: Int8? = nil,
        highestTemperature: Int8? = nil,
        pm25: Int16? = nil, // upstream comment: "TODO: might be float?"
        locationName: String? = nil,
        currentTemperature: Int8? = nil,
        temperatureUnit: WeatherTemperatureFormat? = nil,
        airQualityIndex: Int16? = nil,
        observationTime: Int32? = nil,
        uvIndex: Float? = nil,
        sourceName: String? = nil,
        humidity: Int8? = nil,
        windSpeedValue: Int32? = nil,
        feelLikeTemperature: Int32? = nil
    ) -> [UInt8] {
        let tlv = HuaweiTLV()
        let tlv81 = HuaweiTLV()

        if let icon, settings.weatherIconSupported {
            tlv81.put(0x02, icon.rawValue)
        }

        if settings.windSupported {
            var wind: Int16 = 0
            if let windSpeed {
                wind = Int16(windSpeed)
            }
            if let windDirectionDegrees {
                wind |= Int16(weatherConvertWindDirection(windDirectionDegrees) << 8)
            }
            tlv81.put(0x03, wind)
        }

        if settings.weatherIconSupported || settings.windSupported {
            tlv.put(0x81, object: tlv81)
        }

        if let lowestTemperature, let highestTemperature, settings.temperatureSupported {
            tlv.put(0x85, object: HuaweiTLV()
                .put(0x06, UInt8(bitPattern: lowestTemperature))
                .put(0x07, UInt8(bitPattern: highestTemperature)))
        }
        if let pm25, settings.pm25Supported {
            tlv.put(0x04, pm25)
        }
        if let locationName, settings.locationNameSupported {
            tlv.put(0x08, locationName)
        }
        if let currentTemperature, settings.currentTemperatureSupported {
            tlv.put(0x09, UInt8(bitPattern: currentTemperature))
        }
        if let temperatureUnit, settings.unitSupported {
            tlv.put(0x0A, temperatureUnit.rawValue)
        }
        if let airQualityIndex, settings.airQualityIndexSupported {
            tlv.put(0x0B, airQualityIndex)
        }
        if let observationTime, settings.timeSupported {
            tlv.put(0x0C, observationTime)
        }
        if let sourceName, settings.sourceSupported {
            tlv.put(0x0E, sourceName)
        }
        if let uvIndex, settings.uvIndexSupported {
            // Mirrors Java's `(byte) Math.round(uvIndex)`: a narrowing
            // cast that truncates/wraps silently on overflow rather
            // than trapping, unlike a direct `Int8(...)` conversion
            // would in Swift.
            tlv.put(0x0F, UInt8(bitPattern: Int8(truncatingIfNeeded: Int(uvIndex.rounded()))))
        }

        if settings.extendedHourlyForecast {
            if let humidity {
                tlv.put(0x10, UInt8(bitPattern: humidity))
            }
            if let windSpeedValue {
                tlv.put(0x11, windSpeedValue)
            }
            if let feelLikeTemperature {
                tlv.put(0x12, feelLikeTemperature)
            }
        }

        return tlv.serialize()
    }
}

// MARK: - WeatherSupport (command 0x02)

/// `Weather.WeatherSupport.Request` upstream: a bare query.
public enum WeatherSupportRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherSupport.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `Weather.WeatherSupport.Response` upstream. Upstream's own
/// `parseTlv()` explicitly checks `contains(0x01)` and throws
/// `MissingTagException` before calling `getByte(0x01)` -- redundant
/// with what `HuaweiTLV.byte(_:)` already throws on a missing tag by
/// itself, so this port (and its two `...Support` siblings below)
/// just calls the throwing accessor directly rather than reproducing
/// the now-pointless explicit guard.
public struct WeatherSupportResponse: Equatable {
    public var supportedBitmap: UInt8
    public var weatherSupported: Bool
    public var windSupported: Bool
    public var pm25Supported: Bool
    public var temperatureSupported: Bool
    public var locationNameSupported: Bool
    public var currentTemperatureSupported: Bool
    public var unitSupported: Bool
    public var airQualityIndexSupported: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> WeatherSupportResponse {
        let bitmap = try tlv.byte(0x01)
        return WeatherSupportResponse(
            supportedBitmap: bitmap,
            weatherSupported: bitmap & 0x01 != 0,
            windSupported: bitmap & 0x02 != 0,
            pm25Supported: bitmap & 0x04 != 0,
            temperatureSupported: bitmap & 0x08 != 0,
            locationNameSupported: bitmap & 0x10 != 0,
            currentTemperatureSupported: bitmap & 0x20 != 0,
            unitSupported: bitmap & 0x40 != 0,
            airQualityIndexSupported: bitmap & 0x80 != 0
        )
    }
}

// MARK: - WeatherDeviceRequest (command 0x04)

/// `Weather.WeatherDeviceRequest` upstream: phone -> watch only.
public enum WeatherDeviceRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherDeviceRequest.rawValue

    public static func payload(responseValue: Int32) -> [UInt8] {
        HuaweiTLV().put(0x01, responseValue).serialize()
    }
}

// MARK: - WeatherUnitRequest (command 0x05)

/// `Weather.WeatherUnitRequest` upstream: phone -> watch only.
public enum WeatherUnitRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherUnitRequest.rawValue

    public static func payload(temperatureFormat: WeatherTemperatureFormat) -> [UInt8] {
        HuaweiTLV().put(0x01, temperatureFormat.rawValue).serialize()
    }
}

// MARK: - WeatherExtendedSupport (command 0x06)

/// `Weather.WeatherExtendedSupport.Request` upstream: a bare query.
public enum WeatherExtendedSupportRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherExtendedSupport.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `Weather.WeatherExtendedSupport.Response` upstream. See
/// `WeatherSupportResponse`'s doc comment for why the explicit
/// `contains`-then-throw guard upstream isn't reproduced here.
public struct WeatherExtendedSupportResponse: Equatable {
    public var supportedBitmap: Int16
    public var timeSupported: Bool
    public var sourceSupported: Bool
    public var weatherIconSupported: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> WeatherExtendedSupportResponse {
        let bitmap = try tlv.int16(0x01)
        return WeatherExtendedSupportResponse(
            supportedBitmap: bitmap,
            timeSupported: bitmap & 0x01 != 0,
            sourceSupported: bitmap & 0x02 != 0,
            weatherIconSupported: bitmap & 0x04 != 0
        )
    }
}

// MARK: - WeatherErrorSimple (command 0x07)

/// `Weather.WeatherErrorSimple.Request` upstream: phone -> watch only.
public enum WeatherErrorSimpleRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherErrorSimple.rawValue

    public static func payload(errorCode: WeatherErrorCode) -> [UInt8] {
        HuaweiTLV().put(0x01, errorCode.rawValue).serialize()
    }
}

// MARK: - WeatherForecastData (command 0x08)

/// `Weather.WeatherForecastData.TimeData` upstream. `precipitation`/
/// `uvIndex` are only ever populated when building a request (see
/// `WeatherForecastDataRequest`) -- `WeatherForecastEcho.parse` below
/// (mirroring upstream's own `OutgoingRequest.parseTlv()`) never sets
/// them, confirmed directly from source, so they stay `nil` coming
/// from a parse.
public struct WeatherTimeData: Equatable {
    public var timestamp: Int32
    public var icon: WeatherIcon?
    public var temperature: Int8?
    public var precipitation: Int8?
    public var uvIndex: Int8?

    public init(
        timestamp: Int32,
        icon: WeatherIcon? = nil,
        temperature: Int8? = nil,
        precipitation: Int8? = nil,
        uvIndex: Int8? = nil
    ) {
        self.timestamp = timestamp
        self.icon = icon
        self.temperature = temperature
        self.precipitation = precipitation
        self.uvIndex = uvIndex
    }
}

/// `Weather.WeatherForecastData.DayData` upstream.
public struct WeatherDayData: Equatable {
    public var timestamp: Int32
    public var icon: WeatherIcon?
    public var highTemperature: Int8?
    public var lowTemperature: Int8?
    public var sunriseTime: Int32?
    public var sunsetTime: Int32?
    public var moonRiseTime: Int32?
    public var moonSetTime: Int32?
    public var moonPhase: WeatherMoonPhase?

    public init(
        timestamp: Int32,
        icon: WeatherIcon? = nil,
        highTemperature: Int8? = nil,
        lowTemperature: Int8? = nil,
        sunriseTime: Int32? = nil,
        sunsetTime: Int32? = nil,
        moonRiseTime: Int32? = nil,
        moonSetTime: Int32? = nil,
        moonPhase: WeatherMoonPhase? = nil
    ) {
        self.timestamp = timestamp
        self.icon = icon
        self.highTemperature = highTemperature
        self.lowTemperature = lowTemperature
        self.sunriseTime = sunriseTime
        self.sunsetTime = sunsetTime
        self.moonRiseTime = moonRiseTime
        self.moonSetTime = moonSetTime
        self.moonPhase = moonPhase
    }
}

/// `Weather.WeatherForecastData.Request` upstream: phone -> watch,
/// building the hourly (`0x81`/`0x82`) and daily (`0x90`/`0x91`)
/// forecast containers. Each container is only written when its list
/// is non-empty, matching upstream's own `!timeDataList.isEmpty()`/
/// `!dayDataList.isEmpty()` guards. The four day-level timestamp
/// fields (`sunriseTime`/`sunsetTime`/`moonRiseTime`/`moonSetTime`)
/// each require **both** a non-nil value *and* that value `!= 0` --
/// upstream treats an exact `0` the same as absent here, unlike every
/// other optional field in this request, which only checks for
/// `null`. Confirmed directly from source, not a guess. Upstream also
/// sets `this.isSliced = true` on this one request (alongside the
/// usual `isEncrypted`/`complete`), a framing-layer concern this
/// project's payload-building layer doesn't otherwise act on.
public enum WeatherForecastDataRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherForecastData.rawValue

    public static func payload(
        settings: WeatherSettings,
        timeDataList: [WeatherTimeData] = [],
        dayDataList: [WeatherDayData] = []
    ) -> [UInt8] {
        let tlv = HuaweiTLV()

        if !timeDataList.isEmpty {
            let timeDataTlv = HuaweiTLV()
            for timeData in timeDataList {
                let timeTlv = HuaweiTLV().put(0x03, timeData.timestamp)
                if let icon = timeData.icon, settings.weatherIconSupported {
                    timeTlv.put(0x04, icon.rawValue)
                }
                if let temperature = timeData.temperature,
                   settings.temperatureSupported || settings.currentTemperatureSupported {
                    timeTlv.put(0x05, UInt8(bitPattern: temperature))
                }
                if settings.extendedHourlyForecast {
                    if let precipitation = timeData.precipitation {
                        timeTlv.put(0x06, UInt8(bitPattern: precipitation))
                    }
                    if let uvIndex = timeData.uvIndex {
                        timeTlv.put(0x07, UInt8(bitPattern: uvIndex))
                    }
                }
                timeDataTlv.put(0x82, object: timeTlv)
            }
            tlv.put(0x81, object: timeDataTlv)
        }

        if !dayDataList.isEmpty {
            let dayDataTlv = HuaweiTLV()
            for dayData in dayDataList {
                let dayTlv = HuaweiTLV().put(0x12, dayData.timestamp)
                if let icon = dayData.icon, settings.weatherIconSupported {
                    dayTlv.put(0x13, icon.rawValue)
                }
                if settings.temperatureSupported {
                    if let highTemperature = dayData.highTemperature {
                        dayTlv.put(0x14, UInt8(bitPattern: highTemperature))
                    }
                    if let lowTemperature = dayData.lowTemperature {
                        dayTlv.put(0x15, UInt8(bitPattern: lowTemperature))
                    }
                }
                if settings.sunRiseSetSupported {
                    if let sunriseTime = dayData.sunriseTime, sunriseTime != 0 {
                        dayTlv.put(0x16, sunriseTime)
                    }
                    if let sunsetTime = dayData.sunsetTime, sunsetTime != 0 {
                        dayTlv.put(0x17, sunsetTime)
                    }
                    if let moonRiseTime = dayData.moonRiseTime, moonRiseTime != 0 {
                        dayTlv.put(0x1A, moonRiseTime)
                    }
                    if let moonSetTime = dayData.moonSetTime, moonSetTime != 0 {
                        dayTlv.put(0x1B, moonSetTime)
                    }
                }
                if let moonPhase = dayData.moonPhase, settings.moonPhaseSupported {
                    dayTlv.put(0x1E, moonPhase.rawValue)
                }
                dayDataTlv.put(0x91, object: dayTlv)
            }
            tlv.put(0x90, object: dayDataTlv)
        }

        return tlv.serialize()
    }
}

/// `Weather.WeatherForecastData.OutgoingRequest` upstream: inbound
/// (watch -> phone), despite the "Request" name -- the same
/// naming quirk already seen in `MusicControlUploadFileInfoRequest`.
/// **Flagged, not fixed**: upstream's `parseTlv()` reads
/// `this.tlv.getObject(0x81).getObjects(0x82)` and
/// `getObject(0x90).getObjects(0x91)` completely unconditionally, with
/// no `contains(0x81)`/`contains(0x90)` guard first -- unlike the
/// request builder above, which only writes either container when its
/// list is non-empty. A response that omits either container entirely
/// would throw `MissingTagException` out of this parse, confirmed
/// directly from source, not a gap this port introduces. Within each
/// entry, every field read is itself unguarded too (`getInteger`/
/// `getByte`, no `contains` checks), consistent with the "upstream
/// reads a tag unguarded -> Swift throws" convention used throughout
/// this project. Unlike `WeatherTimeData`'s construction for a
/// request, this parse only ever sets `timestamp`/`icon`/`temperature`
/// -- `precipitation`/`uvIndex` are never read here, confirmed
/// directly from source.
public struct WeatherForecastEcho: Equatable {
    public var timeDataList: [WeatherTimeData]
    public var dayDataList: [WeatherDayData]

    public static func parse(_ tlv: HuaweiTLV) throws -> WeatherForecastEcho {
        var timeDataList: [WeatherTimeData] = []
        for timeTlv in try tlv.object(0x81).objects(0x82) {
            timeDataList.append(
                WeatherTimeData(
                    timestamp: try timeTlv.int32(0x03),
                    icon: weatherIcon(fromByte: try timeTlv.byte(0x04)),
                    temperature: Int8(bitPattern: try timeTlv.byte(0x05))
                )
            )
        }

        var dayDataList: [WeatherDayData] = []
        for dayTlv in try tlv.object(0x90).objects(0x91) {
            dayDataList.append(
                WeatherDayData(
                    timestamp: try dayTlv.int32(0x12),
                    icon: weatherIcon(fromByte: try dayTlv.byte(0x13)),
                    highTemperature: Int8(bitPattern: try dayTlv.byte(0x14)),
                    lowTemperature: Int8(bitPattern: try dayTlv.byte(0x15)),
                    sunriseTime: try dayTlv.int32(0x16),
                    sunsetTime: try dayTlv.int32(0x17),
                    moonRiseTime: try dayTlv.int32(0x1A),
                    moonSetTime: try dayTlv.int32(0x1B),
                    moonPhase: weatherMoonPhase(fromByte: try dayTlv.byte(0x1E))
                )
            )
        }

        return WeatherForecastEcho(timeDataList: timeDataList, dayDataList: dayDataList)
    }
}

// MARK: - WeatherStart (command 0x09)

/// `Weather.WeatherStart.Request` upstream: phone -> watch only.
public enum WeatherStartRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherStart.rawValue

    /// Upstream's own comment on the hardcoded value: "TODO: find out
    /// what this means" -- preserved verbatim; this port doesn't guess
    /// at it either.
    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, UInt8(0x03)).serialize()
    }
}

/// `Weather.WeatherStart.Response` upstream: the exact call site
/// `ResultCode.swift`'s header documents as the one place known to
/// treat `HuaweiResultCode.weatherAlternateSuccess` (`0x000186A3`, the
/// shared `0x7F` tag's value "+3") as success alongside the ordinary
/// `.success`. Read **unguarded** (`getInteger(0x7f)`, no `contains`
/// check) -- confirmed directly from source -- so `parse` throws
/// rather than defaulting when the tag is missing.
public struct WeatherStartResult: Equatable {
    public var successCode: Int32
    public var success: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> WeatherStartResult {
        let code = try tlv.int32(huaweiResultCodeTag)
        return WeatherStartResult(successCode: code, success: HuaweiResultCode(rawValue: code).isKnownSuccess)
    }
}

// MARK: - WeatherSunMoonSupport (command 0x0A)

/// `Weather.WeatherSunMoonSupport.Request` upstream: a bare query.
public enum WeatherSunMoonSupportRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherSunMoonSupport.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `Weather.WeatherSunMoonSupport.Response` upstream. See
/// `WeatherSupportResponse`'s doc comment for why the explicit
/// `contains`-then-throw guard upstream isn't reproduced here. Worth
/// noting on its own: `supportedBitmap` is read as a full 4-byte
/// `getInteger(0x01)` here, unlike `WeatherSupportResponse`'s 1-byte
/// `getByte`/`WeatherExtendedSupportResponse`'s 2-byte `getShort` --
/// confirmed directly from source, even though only 2 bits of it are
/// ever actually used.
public struct WeatherSunMoonSupportResponse: Equatable {
    public var supportedBitmap: Int32
    public var sunRiseSetSupported: Bool
    public var moonPhaseSupported: Bool

    public static func parse(_ tlv: HuaweiTLV) throws -> WeatherSunMoonSupportResponse {
        let bitmap = try tlv.int32(0x01)
        return WeatherSunMoonSupportResponse(
            supportedBitmap: bitmap,
            sunRiseSetSupported: bitmap & 0x01 != 0,
            moonPhaseSupported: bitmap & 0x02 != 0
        )
    }
}

// MARK: - WeatherErrorExtended (command 0x0C)

/// `Weather.WeatherErrorExtended.Request` upstream: phone -> watch
/// only. Tag `0x03` (the "server error" flag) is only written for
/// `.networkError` specifically, and only when `serverError` is also
/// `true` -- transcribed exactly from upstream's combined condition.
public enum WeatherErrorExtendedRequest {
    public static let commandId: UInt8 = WeatherCommand.weatherErrorExtended.rawValue

    public static func payload(errorCode: WeatherErrorCode, serverError: Bool) -> [UInt8] {
        let inner = HuaweiTLV().put(0x02, errorCode.rawValue)
        if errorCode == .networkError && serverError {
            inner.put(0x03, UInt8(0x01))
        }
        return HuaweiTLV().put(0x81, object: inner).serialize()
    }
}
