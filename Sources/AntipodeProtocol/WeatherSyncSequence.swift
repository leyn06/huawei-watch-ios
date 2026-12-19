// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiWeatherManager.java`'s own decision logic sitting on top of
// `WeatherPackets.swift` (service `0x0F`): which capability-gated chain
// of outgoing messages a weather push actually sends, the "erroneous
// sun/moon timestamp" cleanup that keeps the watch from refusing to
// display weather at all, an OpenWeatherMap condition-code mapping, and
// the dispatch logic for the watch's own unsolicited "do you have fresh
// weather for me?" check. Same spirit as `FileUploadSequence.swift`/
// `EphemerisUploadSequence.swift`/`OTAUpdateSequence.swift`: a pure
// decision layer, no I/O of its own.
//
// Unlike those three, most of this manager's logic is not
// response-driven at all -- `sendWeather` builds its whole chain of
// outgoing messages upfront from static capability flags, closer in
// shape to `PairingSequence.swift`'s precomputed step list than to a
// one-step-at-a-time transition function. `WeatherSyncSequence.steps`
// below follows that same precomputed-list style.
//
// What stays out of scope: resolving the device's actual location
// (`CurrentPosition.getLastKnownLocation()` -- confirmed, by reading
// its constructor directly, to never itself return `null`; it always
// falls back to a `Location` built from stored preferences, defaulting
// to `0`/`0` -- but still Android location-services/preferences
// plumbing this project has no equivalent of) and reading the
// weather forecast data itself (`WeatherSpec`, a Gadgetbridge app-layer
// model, not a wire shape `WeatherPackets.swift` ports).
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiWeatherManager.java
//                    service/devices/huawei/requests/SendWeather*.java
//                    service/devices/huawei/requests/SendGpsAndTimeToDeviceRequest.java
//     Copyright (C) 2024 Martin.JM and other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - Weather icon mapping

/// Upstream's `openWeatherMapConditionCodeToHuaweiIcon`: maps an
/// OpenWeatherMap condition code to this project's already-ported
/// `WeatherIcon`. Upstream checks exact codes first, then falls back to
/// four coarse numeric ranges, in this exact order -- transcribed in
/// the same order here rather than reshuffled into one combined
/// `switch`, since upstream's own range checks (`200..<300`,
/// `300..<400`, `500..<600`, `600..<700`) are reached only once every
/// listed exact code has already failed to match, and three of those
/// four ranges fully contain an exact code already handled above them
/// (`500`/`501`/`502`/`503`/`504`/`511` inside `500..<600`,
/// `600`/`601`/`602`/`611` inside `600..<700`) -- collapsing the order
/// would silently change which `WeatherIcon` those codes map to.
public func weatherIcon(forOpenWeatherMapConditionCode conditionCode: Int) -> WeatherIcon {
    switch conditionCode {
    case 500: return .lightRain
    case 501: return .rain
    case 502: return .heavyRain
    case 503: return .rainStorm
    case 504: return .severeRainStorms
    case 511: return .freezingRain
    case 600: return .lightSnow
    case 601: return .snow
    case 602: return .heavySnow
    case 611: return .sleet
    case 701, 741: return .fog
    case 721: return .hazy
    case 751: return .sand
    case 761: return .dust
    case 800: return .sunny
    case 801, 802: return .cloudy
    case 803, 804: return .overcast
    default: break
    }
    if conditionCode >= 200 && conditionCode < 300 { return .thunderstorms }
    if conditionCode >= 300 && conditionCode < 400 { return .lightRain }
    if conditionCode >= 500 && conditionCode < 600 { return .rain }
    if conditionCode >= 600 && conditionCode < 700 { return .snow }
    return .unknown
}

// MARK: - Sun/moon timestamp fixup

/// Upstream's `timeOutOfDateInterval`: `true` when `epochSeconds`
/// (converted to millis, matching upstream's own `check * 1000L`) falls
/// at or before `dayStartMillis`, or strictly after `nextDayStartMillis`
/// -- i.e. `true` means "not genuinely within this one calendar day."
public func isTimestampOutOfDayInterval(
    _ epochSeconds: Int,
    dayStartMillis: Int64,
    nextDayStartMillis: Int64
) -> Bool {
    let millis = Int64(epochSeconds) * 1000
    return millis <= dayStartMillis || millis > nextDayStartMillis
}

/// One day's worth of the four upstream fields `fixupWeather` can zero
/// out: `WeatherSpec`'s own `sunRise`/`sunSet`/`moonRise`/`moonSet` (for
/// "today") and `WeatherSpec.Daily`'s identically-named fields (for each
/// forecast day).
public struct WeatherSunMoonTimes: Equatable {
    public var sunRise: Int
    public var sunSet: Int
    public var moonRise: Int
    public var moonSet: Int

    public init(sunRise: Int, sunSet: Int, moonRise: Int, moonSet: Int) {
        self.sunRise = sunRise
        self.sunSet = sunSet
        self.moonRise = moonRise
        self.moonSet = moonSet
    }
}

/// Upstream's `fixupWeather`, for one calendar day's worth of fields at
/// a time: "Some erroneous data will stop the watch from showing any
/// weather data at all, this attempts to remove such data" — any of the
/// four timestamps not genuinely falling within `[dayStartMillis,
/// nextDayStartMillis]` is reset to `0`, upstream's own "absent" value.
///
/// Upstream calls this once for "today" (`DateTimeUtils.dayStart(
/// DateTimeUtils.todayUTC())` / the following day), then loops over
/// `weatherSpec.getForecasts()` applying the same check with the day
/// boundary shifted forward by one day each iteration — **except**
/// a `null` forecast entry is `continue`d *before* that shift happens,
/// so a `null` entry's day slot is silently skipped without the day
/// boundary ever advancing for it, pulling every subsequent real entry
/// one calendar day earlier than its own position in the list would
/// suggest. Confirmed directly from source, not a transcription
/// gap — a faithful caller driving a live forecast loop needs to
/// reproduce this "don't advance past a gap" behavior itself; this
/// function only knows about the one day it's given.
public func fixupSunMoonTimes(
    _ times: WeatherSunMoonTimes,
    dayStartMillis: Int64,
    nextDayStartMillis: Int64
) -> WeatherSunMoonTimes {
    var fixed = times
    if isTimestampOutOfDayInterval(times.sunRise, dayStartMillis: dayStartMillis, nextDayStartMillis: nextDayStartMillis) {
        fixed.sunRise = 0
    }
    if isTimestampOutOfDayInterval(times.sunSet, dayStartMillis: dayStartMillis, nextDayStartMillis: nextDayStartMillis) {
        fixed.sunSet = 0
    }
    if isTimestampOutOfDayInterval(times.moonRise, dayStartMillis: dayStartMillis, nextDayStartMillis: nextDayStartMillis) {
        fixed.moonRise = 0
    }
    if isTimestampOutOfDayInterval(times.moonSet, dayStartMillis: dayStartMillis, nextDayStartMillis: nextDayStartMillis) {
        fixed.moonSet = 0
    }
    return fixed
}

// MARK: - GPS coordinate rounding

/// Upstream's `toBigDecimal(double).setScale(7, RoundingMode.HALF_UP)`
/// pair, used to round a `Location`'s latitude/longitude before
/// building `CurrentGPSRequest`. Returns `nil` exactly when upstream's
/// own `catch (NumberFormatException)` does: `BigDecimal(double)` is
/// documented to reject a non-finite (`NaN`/infinite) input this way;
/// any finite `Double` converts and rounds without error.
///
/// **Known fidelity gap**: `BigDecimal(double)` rounds the *exact*
/// binary value of the `Double` (which can carry many more significant
/// digits than its decimal literal suggests) using true decimal
/// arithmetic, not floating-point. This port instead scales, rounds,
/// and un-scales using `Double` arithmetic throughout — correct for
/// every ordinary GPS coordinate, but not a bit-for-bit reproduction of
/// `BigDecimal`'s exact-decimal rounding in every conceivable edge
/// case, since Swift has no built-in arbitrary-precision decimal type
/// this project already depends on. Flagged here rather than silently
/// assumed equivalent.
public func roundToSevenDecimalPlaces(_ value: Double) -> Double? {
    guard value.isFinite else { return nil }
    return (value * 1e7).rounded(.toNearestOrAwayFromZero) / 1e7
}

// MARK: - sendWeather's chain

/// The device-capability flags (and one stored preference) `sendWeather`
/// gates its whole chain on. Named after each upstream
/// `supportProvider.getDeviceState().supportsX()` call site, in the
/// order `sendWeather` checks them.
public struct WeatherSyncCapabilities: Equatable {
    public var supportsWeather: Bool
    public var supportsWeatherUnit: Bool
    public var supportsWeatherExtended: Bool
    public var supportsWeatherMoonRiseSet: Bool
    public var supportsWeatherUvIndex: Bool
    public var supportsWeatherExtendedHourForecast: Bool
    public var supportsGpsAndTimeToDevice: Bool
    /// The stored device preference `"pref_huawei_gps_and_time"` —
    /// upstream reads it with a default of `true` when unset
    /// (`getBoolean("pref_huawei_gps_and_time", true)`).
    public var gpsAndTimePreferenceEnabled: Bool
    public var supportsWeatherForecasts: Bool

    public init(
        supportsWeather: Bool,
        supportsWeatherUnit: Bool,
        supportsWeatherExtended: Bool,
        supportsWeatherMoonRiseSet: Bool,
        supportsWeatherUvIndex: Bool,
        supportsWeatherExtendedHourForecast: Bool,
        supportsGpsAndTimeToDevice: Bool,
        gpsAndTimePreferenceEnabled: Bool,
        supportsWeatherForecasts: Bool
    ) {
        self.supportsWeather = supportsWeather
        self.supportsWeatherUnit = supportsWeatherUnit
        self.supportsWeatherExtended = supportsWeatherExtended
        self.supportsWeatherMoonRiseSet = supportsWeatherMoonRiseSet
        self.supportsWeatherUvIndex = supportsWeatherUvIndex
        self.supportsWeatherExtendedHourForecast = supportsWeatherExtendedHourForecast
        self.supportsGpsAndTimeToDevice = supportsGpsAndTimeToDevice
        self.gpsAndTimePreferenceEnabled = gpsAndTimePreferenceEnabled
        self.supportsWeatherForecasts = supportsWeatherForecasts
    }
}

/// One step in the `sendWeather` chain. The actual current-weather/
/// forecast payloads need the caller's own `WeatherSpec` data (out of
/// scope, as this file's header explains) — `.currentWeather`/
/// `.forecast` only say *that* the already-ported
/// `WeatherCurrentWeatherRequest`/`WeatherForecastDataRequest` should go
/// out next, using the `settings` this function also returns.
public enum WeatherSyncStep: Equatable {
    case start
    case unit
    case support
    case extendedSupport
    case sunMoonSupport
    case currentWeather
    /// `timestamp` is upstream's own deliberately-backdated value —
    /// see `steps(...)`'s doc comment for why.
    case gpsAndTime(timestamp: Int32, lat: Double, lon: Double)
    case forecast
}

public enum WeatherSyncSequence {
    /// Upstream's `sendWeather`, minus `fixupWeather` (call
    /// `fixupSunMoonTimes` separately, per day, before this), the
    /// `syncInProgress` guard (mutable session state a live caller
    /// tracks itself, the same "caller owns the session state" split
    /// used throughout this project), and `GB.toast`/logging.
    ///
    /// Returns `nil` when `!capabilities.supportsWeather` — upstream
    /// logs an error and returns without sending anything.
    ///
    /// `nowEpochSeconds` stands in for upstream's own inline
    /// `Calendar.getInstance().getTime().getTime() / 1000L` clock read
    /// — not read from inside this pure function, this project's usual
    /// convention (see `OTANotifyNewVersionRequest.payload` in
    /// `OTAPackets.swift`). The GPS/time step's own timestamp is this
    /// value **minus 86400** (one day) — upstream's own `TODO`,
    /// verbatim: "should be timestamp when location is set, set old
    /// enough to prevent override location determined by workout" — a
    /// deliberate backdating, not an off-by-one.
    ///
    /// `location` stands in for upstream's own always-non-nil
    /// `CurrentPosition().getLastKnownLocation()` (see this file's
    /// header for why that's confirmed never actually `null` upstream,
    /// even though this port still allows `nil` here, since this
    /// project has no equivalent location-resolution layer at all). A
    /// `nil` location, or one whose rounded latitude/longitude fails
    /// (see `roundToSevenDecimalPlaces`), simply omits the `.gpsAndTime`
    /// step — matching upstream's own `if (latitude != null && longitude
    /// != null)` guard around the identical rounding calls.
    public static func steps(
        capabilities: WeatherSyncCapabilities,
        location: (lat: Double, lon: Double)?,
        nowEpochSeconds: Int64
    ) -> (settings: WeatherSettings, steps: [WeatherSyncStep])? {
        guard capabilities.supportsWeather else { return nil }

        var settings = WeatherSettings()
        settings.uvIndexSupported = capabilities.supportsWeatherUvIndex
        settings.extendedHourlyForecast = capabilities.supportsWeatherExtendedHourForecast

        var steps: [WeatherSyncStep] = [.start]
        if capabilities.supportsWeatherUnit {
            steps.append(.unit)
        }
        steps.append(.support)
        if capabilities.supportsWeatherExtended {
            steps.append(.extendedSupport)
        }
        if capabilities.supportsWeatherMoonRiseSet {
            steps.append(.sunMoonSupport)
        }

        // "End of initialization and start of actually sending weather"
        // -- upstream's own comment, marking this exact point.
        steps.append(.currentWeather)

        if capabilities.supportsGpsAndTimeToDevice, capabilities.gpsAndTimePreferenceEnabled,
           let location,
           let lat = roundToSevenDecimalPlaces(location.lat),
           let lon = roundToSevenDecimalPlaces(location.lon) {
            let timestamp = Int32(truncatingIfNeeded: nowEpochSeconds - 86_400)
            steps.append(.gpsAndTime(timestamp: timestamp, lat: lat, lon: lon))
        }

        if capabilities.supportsWeatherForecasts {
            steps.append(.forecast)
        }

        return (settings, steps)
    }

    /// `resultCodeTagValue` mirrors upstream's own `response.getTlv().
    /// getInteger(0x7f, -1)` — `nil` here stands in for the `-1`
    /// default Java supplies when tag `0x7F` itself is absent, not for
    /// the tag being present with some other value.
    public static func afterWeatherDeviceRequest(
        resultCodeTagValue: Int32?,
        weatherSpecAvailable: Bool
    ) -> WeatherDeviceRequestAction {
        guard resultCodeTagValue == weatherSyncRequestCode else {
            return .acknowledgeDeviceRequest
        }
        return weatherSpecAvailable ? .beginWeatherSync : .sendWeatherDisabledError
    }
}

// MARK: - handleAsyncMessage

/// Upstream's own bare literal, compared against `response.getTlv().
/// getInteger(0x7f, -1)` in `handleAsyncMessage` — a **third** value
/// `ResultCode.swift`'s header documents this tag carrying beyond
/// `success` (`0x186A0`) and `weatherAlternateSuccess` (`+3`): `+10`.
/// Unlike those two, this one is confirmed **not** a success/error
/// result code at all — reading `AsynchronousResponse.
/// handleWeatherCheck` directly shows this handler fires for *any*
/// incoming message on `Weather.WeatherDeviceRequest`'s own command id,
/// the same id this project's `WeatherDeviceRequest.payload` already
/// sends phone → watch. The watch reuses that same command id in the
/// other direction too, as an unsolicited "do you have fresh weather
/// for me?" check — distinguished from an ordinary acknowledgment only
/// by this tag happening to carry `0x186AA` instead of the ack value
/// the phone itself would send back. No distinct parsed wire shape
/// exists upstream for this watch-originated message (it's read via the
/// raw TLV directly in `handleAsyncMessage`, never through a
/// `Response`-suffixed class the way every other incoming message in
/// this project is), so this port doesn't invent one either.
public let weatherSyncRequestCode: Int32 = 0x0001_86AA

/// What to do in response to one incoming `WeatherDeviceRequest`-tagged
/// message.
public enum WeatherDeviceRequestAction: Equatable {
    /// No weather data is available host-side to answer the watch's
    /// sync check with — upstream: `SendWeatherErrorRequest(...,
    /// WEATHER_DISABLED)`.
    case sendWeatherDisabledError
    /// The watch is asking for fresh weather and the host has some —
    /// upstream calls `sendWeather(weatherSpec)` (see `steps(...)`
    /// above) directly from here.
    case beginWeatherSync
    /// Any other incoming message on this command id — upstream just
    /// echoes `WeatherDeviceRequest` back with `HuaweiConstants.
    /// RESULT_SUCCESS_INT` (confirmed from `SendWeatherDeviceRequest`'s
    /// own source), the same value this project's `HuaweiResultCode.
    /// success` already names.
    case acknowledgeDeviceRequest
}
