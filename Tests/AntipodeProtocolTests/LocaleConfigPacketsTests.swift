// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for LocaleConfig.java.

import XCTest
@testable import AntipodeProtocol

final class LocaleConfigPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(LocaleConfigService.id, 0x0C)
        XCTAssertEqual(LocaleConfigSetLanguageSettingRequest.commandId, 0x01)
        XCTAssertEqual(LocaleConfigSetTemperatureUnitSettingRequest.commandId, 0x05)
    }

    func testSetLanguageSettingPayload() {
        let locale: [UInt8] = Array("en_US".utf8)
        let payload = LocaleConfigSetLanguageSettingRequest.payload(locale: locale, measurement: .imperial)
        XCTAssertEqual(payload, [
            0x01, 0x05, 0x65, 0x6E, 0x5F, 0x55, 0x53, 0x02, 0x01, 0x01,
        ])
    }

    func testSetLanguageSettingPayloadMetric() {
        let locale: [UInt8] = Array("fr_FR".utf8)
        let payload = LocaleConfigSetLanguageSettingRequest.payload(locale: locale, measurement: .metric)
        XCTAssertEqual(payload, [
            0x01, 0x05, 0x66, 0x72, 0x5F, 0x46, 0x52, 0x02, 0x01, 0x00,
        ])
    }

    func testSetTemperatureUnitSettingPayload() {
        XCTAssertEqual(LocaleConfigSetTemperatureUnitSettingRequest.payload(isFahrenheit: 1), [0x01, 0x01, 0x01])
        XCTAssertEqual(LocaleConfigSetTemperatureUnitSettingRequest.payload(isFahrenheit: 0), [0x01, 0x01, 0x00])
    }
}
