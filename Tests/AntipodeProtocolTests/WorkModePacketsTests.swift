// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for WorkMode.java.

import XCTest
@testable import AntipodeProtocol

final class WorkModePacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(WorkModeService.id, 0x26)
        XCTAssertEqual(WorkModeSwitchStatusRequest.commandId, 0x02)
    }

    func testSetStatusConstantIsDeclaredButUnused() {
        // Mirrors upstream's own dead `setStatus` constant; recorded
        // here only so a future edit that starts actually using it
        // doesn't silently change this value without a test noticing.
        XCTAssertEqual(WorkModeSwitchStatusRequest.setStatus, 0x01)
    }

    func testSwitchStatusPayloadEnabled() {
        XCTAssertEqual(WorkModeSwitchStatusRequest.payload(autoWorkMode: true), [0x01, 0x01, 0x01])
    }

    func testSwitchStatusPayloadDisabled() {
        XCTAssertEqual(WorkModeSwitchStatusRequest.payload(autoWorkMode: false), [0x01, 0x01, 0x00])
    }
}
