// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for ECG.java.

import XCTest
@testable import AntipodeProtocol

final class ECGPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(ECGService.id, 0x23)
        XCTAssertEqual(ECGSetECGOpenRequest.commandId, 0x10)
    }

    func testSetECGOpenPayload() {
        XCTAssertEqual(ECGSetECGOpenRequest.payload(state: 0x01), [0x01, 0x01, 0x01])
    }
}
