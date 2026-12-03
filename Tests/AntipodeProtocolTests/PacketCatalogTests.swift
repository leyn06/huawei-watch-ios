// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class HuaweiPacketCatalogTests: XCTestCase {
    func testKnownServiceAndCommandGivesDottedName() {
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x01),
            "deviceConfig.linkParams"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x0F, commandId: 0x05),
            "weather.weatherUnitRequest"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x18, commandId: 0x07),
            "gpsAndTime.currentGpsRequest"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x17, commandId: 0x08),
            "workout.workoutTotals"
        )
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x07, commandId: 0x03),
            "fitnessData.fitnessTotals"
        )
    }

    func testKnownServiceWithUncatalogedCommandGivesServiceSlashHex() {
        // 0x01/0x38 -- seen repeatedly live (RESEARCH.md) but not yet a
        // named DeviceConfigCommand case.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x01, commandId: 0x38),
            "deviceConfig/0x38"
        )
        // 0x02/0x0C -- seen live on Notifications but not catalogued.
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x02, commandId: 0x0C),
            "notifications/0x0C"
        )
    }

    func testServiceWithNoPerCommandEnumGivesServiceSlashHexNotNil() {
        // p2p (0x34) is catalogued by name but has no per-command enum
        // yet -- describeCommand has nothing to look up for it, so this
        // falls through to the same "<service>/0xNN" shape as a known
        // service with an uncatalogued command (the service name is
        // still useful even with no command name to pair it with).
        XCTAssertEqual(
            HuaweiPacketCatalog.describe(serviceId: 0x34, commandId: 0x01),
            "p2p/0x01"
        )
    }

    func testUnknownServiceGivesNil() {
        // 0x1F and 0x2C are observed live (RESEARCH.md) but not in
        // HuaweiService at all -- must never fabricate a name for them.
        XCTAssertNil(HuaweiPacketCatalog.describe(serviceId: 0x1F, commandId: 0x01))
        XCTAssertNil(HuaweiPacketCatalog.describe(serviceId: 0x2C, commandId: 0x05))
    }
}
