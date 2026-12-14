// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Stress.java. Test vectors
// below were computed independently with a Python TLV encoder.

import XCTest
@testable import AntipodeProtocol

final class StressPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(StressService.id, 0x20)
        XCTAssertEqual(StressAutomaticStressRequest.commandId, 0x09)
    }

    func testPayloadWithNilFeatureOnlyWritesStatus() {
        // score/time are silently dropped along with feature when
        // feature is nil, matching upstream exactly.
        let payload = StressAutomaticStressRequest.payload(status: 0x01, score: 0x50, feature: nil, time: 0x1234)
        XCTAssertEqual(payload, [0x01, 0x01, 0x01])
    }

    func testPayloadWithWrongSizedFeatureOnlyWritesStatus() {
        // 11 elements, not 12: also drops score/time, not just feature.
        let shortFeature = [Float](repeating: 1.0, count: 11)
        let payload = StressAutomaticStressRequest.payload(status: 0x01, score: 0x50, feature: shortFeature, time: 0x1234)
        XCTAssertEqual(payload, [0x01, 0x01, 0x01])
    }

    func testPayloadWithFullFeatureVector() {
        let feature: [Float] = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
        let payload = StressAutomaticStressRequest.payload(status: 0x01, score: 0x50, feature: feature, time: 0x12345678)
        XCTAssertEqual(payload, [
            0x01, 0x01, 0x01,
            0x02, 0x01, 0x50,
            0x03, 0x30,
            0x3F, 0x80, 0x00, 0x00,
            0x40, 0x00, 0x00, 0x00,
            0x40, 0x40, 0x00, 0x00,
            0x40, 0x80, 0x00, 0x00,
            0x40, 0xA0, 0x00, 0x00,
            0x40, 0xC0, 0x00, 0x00,
            0x40, 0xE0, 0x00, 0x00,
            0x41, 0x00, 0x00, 0x00,
            0x41, 0x10, 0x00, 0x00,
            0x41, 0x20, 0x00, 0x00,
            0x41, 0x30, 0x00, 0x00,
            0x41, 0x40, 0x00, 0x00,
            0x04, 0x04, 0x12, 0x34, 0x56, 0x78,
        ])
    }
}
