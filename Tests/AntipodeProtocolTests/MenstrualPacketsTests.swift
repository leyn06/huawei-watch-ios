// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Menstrual.java. Test vectors
// below were computed independently with a Python TLV encoder.

import XCTest
@testable import AntipodeProtocol

final class MenstrualPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(MenstrualService.id, 0x32)
        XCTAssertEqual(MenstrualModifyTimeRequest.commandId, 0x02)
        XCTAssertEqual(MenstrualCapabilityRequest.commandId, 0x05)
    }

    func testModifyTimePayloadNoError() {
        // errorCode == 0: the time itself (an 8-byte big-endian value)
        // goes to tag 0x01.
        let payload = MenstrualModifyTimeRequest.payload(errorCode: 0, time: 1_734_000_000_000)
        XCTAssertEqual(payload, [
            0x01, 0x08, 0x00, 0x00, 0x01, 0x93, 0xBA, 0x74, 0x3C, 0x00,
        ])
    }

    func testModifyTimePayloadWithError() {
        // Any nonzero errorCode takes the same branch: the literal
        // 0x249F1 is written to the shared result-code tag 0x7F,
        // regardless of errorCode's actual value. `time` is ignored
        // entirely on this branch, matching upstream.
        let payload = MenstrualModifyTimeRequest.payload(errorCode: 5, time: 999)
        XCTAssertEqual(payload, [0x7F, 0x04, 0x00, 0x02, 0x49, 0xF1])
    }

    func testModifyTimePayloadWithDifferentNonzeroErrorCodeIsIdentical() {
        // Confirms the discarded-errorCode-value quirk: a different
        // nonzero errorCode produces byte-for-byte the same payload.
        let payloadA = MenstrualModifyTimeRequest.payload(errorCode: 5, time: 999)
        let payloadB = MenstrualModifyTimeRequest.payload(errorCode: 42, time: 0)
        XCTAssertEqual(payloadA, payloadB)
    }

    func testCapabilityPayload() {
        XCTAssertEqual(MenstrualCapabilityRequest.payload(), [0x01, 0x01, 0x02])
    }
}
