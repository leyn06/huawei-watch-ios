// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Weather.java. Payload hex
// vectors were computed independently with a small Python TLV
// encoder; parse tests build their input TLVs directly with
// HuaweiTLV.put(...), which is non-circular here since those tests
// exercise parsing, never serialization.

import XCTest
@testable import AntipodeProtocol

final class WeatherPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(WeatherService.id, 0x0F)
        XCTAssertEqual(WeatherCurrentWeatherRequest.commandId, 0x01)
        XCTAssertEqual(WeatherSupportRequest.commandId, 0x02)
        XCTAssertEqual(WeatherDeviceRequest.commandId, 0x04)
        XCTAssertEqual(WeatherUnitRequest.commandId, 0x05)
        XCTAssertEqual(WeatherExtendedSupportRequest.commandId, 0x06)
        XCTAssertEqual(WeatherErrorSimpleRequest.commandId, 0x07)
        XCTAssertEqual(WeatherForecastDataRequest.commandId, 0x08)
        XCTAssertEqual(WeatherStartRequest.commandId, 0x09)
        XCTAssertEqual(WeatherSunMoonSupportRequest.commandId, 0x0A)
        XCTAssertEqual(WeatherErrorExtendedRequest.commandId, 0x0C)
    }

    // MARK: - WeatherIcon

    func testWeatherIconKnownBytesRoundTrip() {
        XCTAssertEqual(weatherIcon(fromByte: 0x08), .rain)
        XCTAssertEqual(WeatherIcon.rain.rawValue, 0x08)
        XCTAssertEqual(weatherIcon(fromByte: 0x23), .windy)
        XCTAssertEqual(weatherIcon(fromByte: 0x35), .hazy)
    }

    func testWeatherIconUnmappedByteDecodesToUnknown() {
        // 0x24 falls in the confirmed unused gap between .windy (0x23)
        // and .hazy (0x35).
        XCTAssertEqual(weatherIcon(fromByte: 0x24), .unknown)
        XCTAssertEqual(weatherIcon(fromByte: 0x63), .unknown)
        XCTAssertEqual(weatherIcon(fromByte: 0xFF), .unknown)
    }

    // MARK: - WeatherMoonPhase

    func testWeatherMoonPhaseKnownBytes() {
        XCTAssertEqual(weatherMoonPhase(fromByte: 1), .newMoon)
        XCTAssertEqual(weatherMoonPhase(fromByte: 8), .waningCrescent)
    }

    func testWeatherMoonPhaseUnmappedByteIsNil() {
        XCTAssertNil(weatherMoonPhase(fromByte: 0))
        XCTAssertNil(weatherMoonPhase(fromByte: 9))
    }

    func testDegreesToMoonPhaseOutOfRangeIsNil() {
        XCTAssertNil(weatherDegreesToMoonPhase(-1))
        XCTAssertNil(weatherDegreesToMoonPhase(361))
    }

    func testDegreesToMoonPhaseBoundaries() {
        XCTAssertEqual(weatherDegreesToMoonPhase(0), .newMoon)
        XCTAssertEqual(weatherDegreesToMoonPhase(360), .newMoon)
        XCTAssertEqual(weatherDegreesToMoonPhase(354), .newMoon) // 360 - leeway
        XCTAssertEqual(weatherDegreesToMoonPhase(45), .waxingCrescent)
        XCTAssertEqual(weatherDegreesToMoonPhase(96), .firstQuarter) // 90 + leeway
        XCTAssertEqual(weatherDegreesToMoonPhase(135), .waxingGibbous)
        XCTAssertEqual(weatherDegreesToMoonPhase(186), .fullMoon) // 180 + leeway
        XCTAssertEqual(weatherDegreesToMoonPhase(225), .waningGibbous)
        XCTAssertEqual(weatherDegreesToMoonPhase(276), .thirdQuarter) // 270 + leeway
        XCTAssertEqual(weatherDegreesToMoonPhase(300), .waningCrescent)
    }

    // MARK: - WeatherSupport / WeatherDeviceRequest / WeatherUnitRequest

    func testWeatherSupportRequestPayload() {
        let hex = WeatherSupportRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    func testWeatherSupportResponseDecodesBitmap() throws {
        // 0xFF: every bit set.
        let tlv = HuaweiTLV().put(0x01, UInt8(0xFF))
        let result = try WeatherSupportResponse.parse(tlv)
        XCTAssertEqual(result.supportedBitmap, 0xFF)
        XCTAssertTrue(result.weatherSupported)
        XCTAssertTrue(result.windSupported)
        XCTAssertTrue(result.pm25Supported)
        XCTAssertTrue(result.temperatureSupported)
        XCTAssertTrue(result.locationNameSupported)
        XCTAssertTrue(result.currentTemperatureSupported)
        XCTAssertTrue(result.unitSupported)
        XCTAssertTrue(result.airQualityIndexSupported)
    }

    func testWeatherSupportResponseSomeBitsClear() throws {
        // Only weatherSupported (0x01) and unitSupported (0x40) set.
        let tlv = HuaweiTLV().put(0x01, UInt8(0x41))
        let result = try WeatherSupportResponse.parse(tlv)
        XCTAssertTrue(result.weatherSupported)
        XCTAssertFalse(result.windSupported)
        XCTAssertTrue(result.unitSupported)
        XCTAssertFalse(result.airQualityIndexSupported)
    }

    func testWeatherSupportResponseThrowsWhenMissing() {
        XCTAssertThrowsError(try WeatherSupportResponse.parse(HuaweiTLV()))
    }

    func testWeatherDeviceRequestPayload() {
        let hex = WeatherDeviceRequest.payload(responseValue: 5).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010400000005")
    }

    func testWeatherUnitRequestPayload() {
        let hex = WeatherUnitRequest.payload(temperatureFormat: .fahrenheit)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    // MARK: - WeatherExtendedSupport

    func testWeatherExtendedSupportRequestPayload() {
        let hex = WeatherExtendedSupportRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    func testWeatherExtendedSupportResponseDecodesBitmap() throws {
        let tlv = HuaweiTLV().put(0x01, Int16(0x07))
        let result = try WeatherExtendedSupportResponse.parse(tlv)
        XCTAssertEqual(result.supportedBitmap, 7)
        XCTAssertTrue(result.timeSupported)
        XCTAssertTrue(result.sourceSupported)
        XCTAssertTrue(result.weatherIconSupported)
    }

    func testWeatherExtendedSupportResponseThrowsWhenMissing() {
        XCTAssertThrowsError(try WeatherExtendedSupportResponse.parse(HuaweiTLV()))
    }

    // MARK: - WeatherErrorSimple

    func testWeatherErrorSimpleRequestPayload() {
        let hex = WeatherErrorSimpleRequest.payload(errorCode: .gpsPermissionError)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    // MARK: - WeatherStart

    func testWeatherStartRequestPayload() {
        let hex = WeatherStartRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010103")
    }

    func testWeatherStartResultSuccess() throws {
        let tlv = HuaweiTLV().put(0x7F, Int32(0x000186A0))
        let result = try WeatherStartResult.parse(tlv)
        XCTAssertEqual(result.successCode, 0x000186A0)
        XCTAssertTrue(result.success)
    }

    func testWeatherStartResultAlternateSuccessIsAlsoSuccess() throws {
        let tlv = HuaweiTLV().put(0x7F, Int32(0x000186A3))
        let result = try WeatherStartResult.parse(tlv)
        XCTAssertTrue(result.success)
    }

    func testWeatherStartResultUnknownCodeIsNotSuccess() throws {
        let tlv = HuaweiTLV().put(0x7F, Int32(0x01))
        let result = try WeatherStartResult.parse(tlv)
        XCTAssertFalse(result.success)
    }

    func testWeatherStartResultThrowsWhenMissing() {
        XCTAssertThrowsError(try WeatherStartResult.parse(HuaweiTLV()))
    }

    // MARK: - WeatherSunMoonSupport

    func testWeatherSunMoonSupportRequestPayload() {
        let hex = WeatherSunMoonSupportRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    func testWeatherSunMoonSupportResponseDecodesFullIntBitmap() throws {
        let tlv = HuaweiTLV().put(0x01, Int32(0x03))
        let result = try WeatherSunMoonSupportResponse.parse(tlv)
        XCTAssertEqual(result.supportedBitmap, 3)
        XCTAssertTrue(result.sunRiseSetSupported)
        XCTAssertTrue(result.moonPhaseSupported)
    }

    func testWeatherSunMoonSupportResponseThrowsWhenMissing() {
        XCTAssertThrowsError(try WeatherSunMoonSupportResponse.parse(HuaweiTLV()))
    }

    // MARK: - WeatherErrorExtended

    func testWeatherErrorExtendedRequestNetworkErrorWithServerFlag() {
        let hex = WeatherErrorExtendedRequest.payload(errorCode: .networkError, serverError: true)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8106020100030101")
    }

    func testWeatherErrorExtendedRequestOnlyAddsServerFlagForNetworkError() {
        // .weatherDisabled + serverError: true must NOT add tag 0x03 --
        // upstream's condition requires both NETWORK_ERROR *and*
        // serverError.
        let hex = WeatherErrorExtendedRequest.payload(errorCode: .weatherDisabled, serverError: true)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8103020102")
    }

    func testWeatherErrorExtendedRequestNoServerFlagWhenFalse() {
        let hex = WeatherErrorExtendedRequest.payload(errorCode: .networkError, serverError: false)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8103020100")
    }

    // MARK: - CurrentWeatherRequest

    func testCurrentWeatherRequestFullPayload() {
        var settings = WeatherSettings()
        settings.weatherIconSupported = true
        settings.windSupported = true
        settings.temperatureSupported = true
        settings.pm25Supported = true
        settings.locationNameSupported = true
        settings.currentTemperatureSupported = true
        settings.unitSupported = true
        settings.airQualityIndexSupported = true
        settings.timeSupported = true
        settings.sourceSupported = true
        settings.uvIndexSupported = true
        settings.extendedHourlyForecast = true

        let hex = WeatherCurrentWeatherRequest.payload(
            settings: settings,
            icon: .rain,
            windDirectionDegrees: 90,
            windSpeed: 5,
            lowestTemperature: -5,
            highestTemperature: 20,
            pm25: 42,
            locationName: "Paris",
            currentTemperature: 18,
            temperatureUnit: .celsius,
            airQualityIndex: 55,
            observationTime: 1_700_000_000,
            uvIndex: 7.6,
            sourceName: "OWM",
            humidity: 65,
            windSpeedValue: 12,
            feelLikeTemperature: 15
        ).map { String(format: "%02x", $0) }.joined()

        XCTAssertEqual(
            hex,
            "81070201080302020585060601fb0701140402002a080550617269730901120a01000b0200370c046553f1000e034f574d0f010810014111040000000c12040000000f"
        )
    }

    func testCurrentWeatherRequestOmitsUnsupportedFields() {
        // No settings flags enabled at all -- every optional field
        // should be skipped, including the 0x81 container (neither
        // weatherIconSupported nor windSupported is set).
        let hex = WeatherCurrentWeatherRequest.payload(
            settings: WeatherSettings(),
            icon: .rain,
            windSpeed: 5,
            pm25: 42
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "")
    }

    func testCurrentWeatherRequestEmpty81ContainerWhenIconSupportedButIconNil() {
        // weatherIconSupported is set but no icon is passed, and
        // windSupported is false -- upstream's own gate on the 0x81
        // container is "weatherIconSupported || windSupported", not
        // "icon != null", so an empty 0x81 object is still sent.
        var settings = WeatherSettings()
        settings.weatherIconSupported = true
        let hex = WeatherCurrentWeatherRequest.payload(settings: settings)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    // MARK: - WeatherForecastData

    func testForecastDataRequestPayload() {
        var settings = WeatherSettings()
        settings.weatherIconSupported = true
        settings.temperatureSupported = true
        settings.extendedHourlyForecast = true
        settings.sunRiseSetSupported = true
        settings.moonPhaseSupported = true

        let timeData = WeatherTimeData(
            timestamp: 1_700_000_001,
            icon: .cloudy,
            temperature: 22,
            precipitation: 3,
            uvIndex: 5
        )
        let dayData = WeatherDayData(
            timestamp: 1_700_000_002,
            icon: .sunny,
            highTemperature: 25,
            lowTemperature: 10,
            sunriseTime: 0, // must be skipped -- see next test
            sunsetTime: 1_700_000_500,
            moonRiseTime: nil,
            moonSetTime: 1_700_000_600,
            moonPhase: .fullMoon
        )

        let hex = WeatherForecastDataRequest.payload(
            settings: settings,
            timeDataList: [timeData],
            dayDataList: [dayData]
        ).map { String(format: "%02x", $0) }.joined()

        XCTAssertEqual(
            hex,
            "8114821203046553f1010401010501160601030701059020911e12046553f10213010014011915010a17046553f2f41b046553f3581e0105"
        )
    }

    func testForecastDataRequestEmptyListsProduceEmptyPayload() {
        let hex = WeatherForecastDataRequest.payload(settings: WeatherSettings())
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "")
    }

    func testForecastEchoParsesBothContainers() throws {
        let timeTlv = HuaweiTLV()
            .put(0x03, Int32(1_700_000_001))
            .put(0x04, UInt8(0x01))
            .put(0x05, UInt8(22))
        let timeDataTlv = HuaweiTLV().put(0x82, object: timeTlv)

        let dayTlv = HuaweiTLV()
            .put(0x12, Int32(1_700_000_002))
            .put(0x13, UInt8(0x00))
            .put(0x14, UInt8(25))
            .put(0x15, UInt8(10))
            .put(0x16, Int32(1_700_000_050))
            .put(0x17, Int32(1_700_000_500))
            .put(0x1A, Int32(1_700_000_060))
            .put(0x1B, Int32(1_700_000_600))
            .put(0x1E, UInt8(5))
        let dayDataTlv = HuaweiTLV().put(0x91, object: dayTlv)

        let tlv = HuaweiTLV()
            .put(0x81, object: timeDataTlv)
            .put(0x90, object: dayDataTlv)

        let result = try WeatherForecastEcho.parse(tlv)
        XCTAssertEqual(result.timeDataList, [
            WeatherTimeData(timestamp: 1_700_000_001, icon: .cloudy, temperature: 22)
        ])
        XCTAssertEqual(result.dayDataList, [
            WeatherDayData(
                timestamp: 1_700_000_002,
                icon: .sunny,
                highTemperature: 25,
                lowTemperature: 10,
                sunriseTime: 1_700_000_050,
                sunsetTime: 1_700_000_500,
                moonRiseTime: 1_700_000_060,
                moonSetTime: 1_700_000_600,
                moonPhase: .fullMoon
            )
        ])
    }

    func testForecastEchoThrowsWhenContainerMissing() {
        // Upstream reads both 0x81 and 0x90 completely unconditionally
        // -- a response with neither container must throw rather than
        // defaulting to empty lists.
        XCTAssertThrowsError(try WeatherForecastEcho.parse(HuaweiTLV()))
    }

    func testForecastEchoNeverPopulatesPrecipitationOrUvIndex() throws {
        let timeTlv = HuaweiTLV()
            .put(0x03, Int32(1))
            .put(0x04, UInt8(0x00))
            .put(0x05, UInt8(10))
        let timeDataTlv = HuaweiTLV().put(0x82, object: timeTlv)
        let dayTlv = HuaweiTLV()
            .put(0x12, Int32(1))
            .put(0x13, UInt8(0x00))
            .put(0x14, UInt8(1))
            .put(0x15, UInt8(1))
            .put(0x16, Int32(0))
            .put(0x17, Int32(0))
            .put(0x1A, Int32(0))
            .put(0x1B, Int32(0))
            .put(0x1E, UInt8(1))
        let dayDataTlv = HuaweiTLV().put(0x91, object: dayTlv)
        let tlv = HuaweiTLV().put(0x81, object: timeDataTlv).put(0x90, object: dayDataTlv)

        let result = try WeatherForecastEcho.parse(tlv)
        XCTAssertNil(result.timeDataList.first?.precipitation)
        XCTAssertNil(result.timeDataList.first?.uvIndex)
    }
}
