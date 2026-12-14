// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for HrRriTest.java. Test vectors
// below were computed independently with a Python TLV encoder.

import XCTest
@testable import AntipodeProtocol

final class HrRriTestPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(HrRriTestService.id, 0x19)
        XCTAssertEqual(HrRriTestOpenOrCloseRequest.commandId, 0x01)
        XCTAssertEqual(HrRriTestCommand.rriData.rawValue, 0x05)
    }

    func testOpenOrClosePayload() {
        XCTAssertEqual(HrRriTestOpenOrCloseRequest.payload(type: 0x01), [0x01, 0x01, 0x01])
    }

    func testRriDataResponseParsesRepeatedSamples() throws {
        let tlv = try HuaweiTLV().parse([
            0x82, 0x12, 0x83, 0x07, 0x04, 0x02, 0x03, 0x52, 0x05, 0x01, 0x5F,
            0x83, 0x07, 0x04, 0x02, 0x03, 0x84, 0x05, 0x01, 0x50,
        ])
        let response = try HrRriTestRriDataResponse.parse(tlv)
        XCTAssertEqual(response.samples, [
            HrRriTestRriDataSample(rri: 850, sqi: 95),
            HrRriTestRriDataSample(rri: 900, sqi: 80),
        ])
    }

    func testRriDataResponseWithNoSamples() throws {
        let tlv = try HuaweiTLV().parse([0x82, 0x00])
        let response = try HrRriTestRriDataResponse.parse(tlv)
        XCTAssertEqual(response.samples, [])
    }

    func testRriDataResponseThrowsWhenOuterContainerMissing() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try HrRriTestRriDataResponse.parse(tlv))
    }
}
