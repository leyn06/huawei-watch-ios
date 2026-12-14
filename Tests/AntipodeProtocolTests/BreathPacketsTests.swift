// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Breath.java.

import XCTest
@testable import AntipodeProtocol

final class BreathPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(BreathService.id, 0x2D)
        XCTAssertEqual(BreathSleepBreathRequest.commandId, 0x01)
    }

    func testSleepBreathPayload() {
        XCTAssertEqual(BreathSleepBreathRequest.payload(type: 0x02), [0x01, 0x01, 0x02])
    }
}
