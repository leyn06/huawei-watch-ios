// Antipode — an independent iOS client for Huawei wearables
//
// Tests for `WeatherSyncSequence.swift`, verifying each pure function
// against `HuaweiWeatherManager.java`'s own behavior, including the
// discovered `0x186AA` watch-originated sync-request code and the
// "null forecast entry skips the day advance" quirk in `fixupWeather`.

import XCTest
@testable import AntipodeProtocol

final class WeatherSyncSequenceTests: XCTestCase {

    // MARK: - weatherIcon(forOpenWeatherMapConditionCode:)

    func testExactCodesTakePriorityOverRanges() {
        // 500-504/511 and 600/601/602/611 are all inside the coarser
        // 500..<600 / 600..<700 ranges checked afterward -- confirm the
        // exact-code branch wins, not the range.
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 500), .lightRain)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 501), .rain)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 502), .heavyRain)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 503), .rainStorm)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 504), .severeRainStorms)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 511), .freezingRain)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 600), .lightSnow)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 601), .snow)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 602), .heavySnow)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 611), .sleet)
    }

    func testCombinedExactCodeCases() {
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 701), .fog)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 741), .fog)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 801), .cloudy)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 802), .cloudy)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 803), .overcast)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 804), .overcast)
    }

    func testRangeFallbacks() {
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 210), .thunderstorms)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 310), .lightRain)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 520), .rain)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 620), .snow)
    }

    func testUnknownForAnythingElse() {
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 900), .unknown)
        XCTAssertEqual(weatherIcon(forOpenWeatherMapConditionCode: 0), .unknown)
    }

    // MARK: - isTimestampOutOfDayInterval / fixupSunMoonTimes

    func testTimestampAtExactlyDayStartIsOutOfInterval() {
        // Upstream: `<=`, not `<` -- the start instant itself is "out".
        XCTAssertTrue(isTimestampOutOfDayInterval(1000, dayStartMillis: 1_000_000, nextDayStartMillis: 2_000_000))
    }

    func testTimestampStrictlyAfterDayStartIsWithinInterval() {
        XCTAssertFalse(isTimestampOutOfDayInterval(1001, dayStartMillis: 1_000_000, nextDayStartMillis: 2_000_000))
    }

    func testTimestampAtExactlyNextDayStartIsWithinInterval() {
        // Upstream: `>`, not `>=` -- the end instant itself is still "in".
        XCTAssertFalse(isTimestampOutOfDayInterval(2000, dayStartMillis: 1_000_000, nextDayStartMillis: 2_000_000))
    }

    func testTimestampStrictlyAfterNextDayStartIsOutOfInterval() {
        XCTAssertTrue(isTimestampOutOfDayInterval(2001, dayStartMillis: 1_000_000, nextDayStartMillis: 2_000_000))
    }

    func testFixupZeroesOnlyTheOutOfBoundsFields() {
        let times = WeatherSunMoonTimes(sunRise: 1001, sunSet: 1000, moonRise: 2000, moonSet: 2001)
        let fixed = fixupSunMoonTimes(times, dayStartMillis: 1_000_000, nextDayStartMillis: 2_000_000)
        XCTAssertEqual(fixed.sunRise, 1001) // within bounds, kept
        XCTAssertEqual(fixed.sunSet, 0)     // == dayStart, zeroed
        XCTAssertEqual(fixed.moonRise, 2000) // == nextDayStart, kept
        XCTAssertEqual(fixed.moonSet, 0)     // past nextDayStart, zeroed
    }

    func testFixupLeavesEveryFieldWhenAllWithinBounds() {
        let times = WeatherSunMoonTimes(sunRise: 1001, sunSet: 1500, moonRise: 1600, moonSet: 1999)
        let fixed = fixupSunMoonTimes(times, dayStartMillis: 1_000_000, nextDayStartMillis: 2_000_000)
        XCTAssertEqual(fixed, times)
    }

    // MARK: - roundToSevenDecimalPlaces

    func testRoundingReturnsNilForNonFiniteInput() {
        XCTAssertNil(roundToSevenDecimalPlaces(.nan))
        XCTAssertNil(roundToSevenDecimalPlaces(.infinity))
        XCTAssertNil(roundToSevenDecimalPlaces(-.infinity))
    }

    func testRoundingToSevenDecimalPlaces() {
        // Chosen so the 8th-decimal digit is unambiguously 2 or 8 (far
        // from any .5 boundary), so floating-point representation noise
        // in the intermediate `value * 1e7` can't flip which way it
        // rounds -- a deliberately *not* near-tie example, unlike the
        // half-up-vs-banker's distinction this file's doc comment
        // already flags as a known, narrower fidelity gap.
        XCTAssertEqual(roundToSevenDecimalPlaces(3.14159262)!, 3.1415926, accuracy: 1e-9)
        XCTAssertEqual(roundToSevenDecimalPlaces(3.14159268)!, 3.1415927, accuracy: 1e-9)
        XCTAssertEqual(roundToSevenDecimalPlaces(-3.14159268)!, -3.1415927, accuracy: 1e-9)
    }

    func testRoundingPreservesAnAlreadyShortValue() {
        XCTAssertEqual(roundToSevenDecimalPlaces(45.5)!, 45.5, accuracy: 1e-9)
    }

    // MARK: - WeatherSyncSequence.steps

    private func capabilities(
        weather: Bool = true,
        unit: Bool = false,
        extended: Bool = false,
        moonRiseSet: Bool = false,
        uvIndex: Bool = false,
        extendedHourForecast: Bool = false,
        gpsAndTime: Bool = false,
        gpsPref: Bool = true,
        forecasts: Bool = false
    ) -> WeatherSyncCapabilities {
        WeatherSyncCapabilities(
            supportsWeather: weather,
            supportsWeatherUnit: unit,
            supportsWeatherExtended: extended,
            supportsWeatherMoonRiseSet: moonRiseSet,
            supportsWeatherUvIndex: uvIndex,
            supportsWeatherExtendedHourForecast: extendedHourForecast,
            supportsGpsAndTimeToDevice: gpsAndTime,
            gpsAndTimePreferenceEnabled: gpsPref,
            supportsWeatherForecasts: forecasts
        )
    }

    func testStepsReturnsNilWhenWeatherUnsupported() {
        let result = WeatherSyncSequence.steps(capabilities: capabilities(weather: false), location: nil, nowEpochSeconds: 1_700_000_000)
        XCTAssertNil(result)
    }

    func testMinimalChainIsStartThenSupportThenCurrentWeather() {
        let result = WeatherSyncSequence.steps(capabilities: capabilities(), location: nil, nowEpochSeconds: 1_700_000_000)
        XCTAssertEqual(result?.steps, [.start, .support, .currentWeather])
    }

    func testOptionalStepsAreInsertedInUpstreamOrder() {
        let caps = capabilities(unit: true, extended: true, moonRiseSet: true, forecasts: true)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: nil, nowEpochSeconds: 1_700_000_000)
        XCTAssertEqual(result?.steps, [.start, .unit, .support, .extendedSupport, .sunMoonSupport, .currentWeather, .forecast])
    }

    func testSettingsCarriesOnlyUvIndexAndExtendedHourlyForecastFlags() {
        let caps = capabilities(uvIndex: true, extendedHourForecast: true)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: nil, nowEpochSeconds: 1_700_000_000)
        var expected = WeatherSettings()
        expected.uvIndexSupported = true
        expected.extendedHourlyForecast = true
        XCTAssertEqual(result?.settings, expected)
        // Every other field upstream never touches in sendWeather stays
        // at its Java-default `false`.
        XCTAssertFalse(result!.settings.weatherSupported)
        XCTAssertFalse(result!.settings.sunRiseSetSupported)
    }

    func testGpsAndTimeStepOmittedWithoutCapability() {
        let caps = capabilities(gpsAndTime: false)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: (lat: 45.0, lon: 2.0), nowEpochSeconds: 1_700_000_000)
        XCTAssertFalse(result!.steps.contains { if case .gpsAndTime = $0 { return true }; return false })
    }

    func testGpsAndTimeStepOmittedWhenPreferenceDisabled() {
        let caps = capabilities(gpsAndTime: true, gpsPref: false)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: (lat: 45.0, lon: 2.0), nowEpochSeconds: 1_700_000_000)
        XCTAssertFalse(result!.steps.contains { if case .gpsAndTime = $0 { return true }; return false })
    }

    func testGpsAndTimeStepOmittedWithoutLocation() {
        let caps = capabilities(gpsAndTime: true, gpsPref: true)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: nil, nowEpochSeconds: 1_700_000_000)
        XCTAssertFalse(result!.steps.contains { if case .gpsAndTime = $0 { return true }; return false })
    }

    func testGpsAndTimeStepIncludedWithBackdatedTimestamp() {
        let caps = capabilities(gpsAndTime: true, gpsPref: true)
        let now: Int64 = 1_700_000_000
        let result = WeatherSyncSequence.steps(capabilities: caps, location: (lat: 45.123, lon: 2.456), nowEpochSeconds: now)
        guard case let .gpsAndTime(timestamp, lat, lon)? = result?.steps.first(where: { if case .gpsAndTime = $0 { return true }; return false }) else {
            XCTFail("expected a .gpsAndTime step")
            return
        }
        // Deliberately backdated by one day (86400s) -- upstream's own TODO.
        XCTAssertEqual(timestamp, Int32(truncatingIfNeeded: now - 86_400))
        XCTAssertEqual(lat, 45.123, accuracy: 1e-9)
        XCTAssertEqual(lon, 2.456, accuracy: 1e-9)
    }

    func testGpsAndTimeStepOmittedWhenRoundingFails() {
        // A non-finite coordinate can't be rounded -- matches upstream's
        // own `latitude != null && longitude != null` guard after a
        // failed `toBigDecimal`.
        let caps = capabilities(gpsAndTime: true, gpsPref: true)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: (lat: .nan, lon: 2.0), nowEpochSeconds: 1_700_000_000)
        XCTAssertFalse(result!.steps.contains { if case .gpsAndTime = $0 { return true }; return false })
    }

    func testGpsAndTimeStepComesBeforeForecastStep() {
        let caps = capabilities(gpsAndTime: true, gpsPref: true, forecasts: true)
        let result = WeatherSyncSequence.steps(capabilities: caps, location: (lat: 1.0, lon: 1.0), nowEpochSeconds: 1_700_000_000)
        let gpsIndex = result!.steps.firstIndex { if case .gpsAndTime = $0 { return true }; return false }
        let forecastIndex = result!.steps.firstIndex(of: .forecast)
        XCTAssertNotNil(gpsIndex)
        XCTAssertNotNil(forecastIndex)
        XCTAssertLessThan(gpsIndex!, forecastIndex!)
    }

    // MARK: - afterWeatherDeviceRequest

    func testWeatherSyncRequestCodeIsTheDocumentedConstant() {
        XCTAssertEqual(weatherSyncRequestCode, 0x0001_86AA)
    }

    func testSyncRequestWithAvailableSpecBeginsSync() {
        let action = WeatherSyncSequence.afterWeatherDeviceRequest(resultCodeTagValue: weatherSyncRequestCode, weatherSpecAvailable: true)
        XCTAssertEqual(action, .beginWeatherSync)
    }

    func testSyncRequestWithoutAvailableSpecSendsDisabledError() {
        let action = WeatherSyncSequence.afterWeatherDeviceRequest(resultCodeTagValue: weatherSyncRequestCode, weatherSpecAvailable: false)
        XCTAssertEqual(action, .sendWeatherDisabledError)
    }

    func testAnyOtherCodeIsJustAcknowledged() {
        XCTAssertEqual(
            WeatherSyncSequence.afterWeatherDeviceRequest(resultCodeTagValue: HuaweiResultCode.success.rawValue, weatherSpecAvailable: true),
            .acknowledgeDeviceRequest
        )
    }

    func testMissingTagDefaultIsJustAcknowledged() {
        // `nil` stands in for Java's `getInteger(0x7f, -1)` default.
        XCTAssertEqual(
            WeatherSyncSequence.afterWeatherDeviceRequest(resultCodeTagValue: nil, weatherSpecAvailable: true),
            .acknowledgeDeviceRequest
        )
    }
}
