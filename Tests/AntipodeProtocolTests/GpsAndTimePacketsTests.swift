// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below were each computed
// independently with a small Python TLV encoder (using Python's own
// `struct` module for the little-endian IEEE754 doubles) — not built
// with the same `HuaweiTLV.put(...)` calls under test — so these are
// genuine byte-exact checks, not the implementation checking itself.
// There's no upstream JUnit test file for GpsAndTime.java to validate
// against directly, unlike Alarms.java (see AlarmsPacketsTests.swift).

import XCTest
@testable import AntipodeProtocol

final class GpsAndTimePacketsTests: XCTestCase {

    // MARK: - Service / command ids

    func testServiceAndCommandIds() {
        XCTAssertEqual(GpsAndTimeService.id, 0x18)
        XCTAssertEqual(GpsParametersRequest.commandId, 0x01)
        XCTAssertEqual(GpsStatusRequest.commandId, 0x02)
        XCTAssertEqual(GpsDataRequest.commandId, 0x03)
        XCTAssertEqual(CurrentGPSRequest.commandId, 0x07)
    }

    // MARK: - GpsParametersRequest / GpsParameters

    func testGpsParametersRequestPayload() {
        let hex = GpsParametersRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    func testGpsParametersParsesAllBitmapBitsAndOptionalFields() throws {
        // bitmap = speed(0x01) | altitude(0x04) | marsLatLon(0x20) | precision(0x80)
        let subTlv = HuaweiTLV()
            .put(0x02, UInt8(0x01 | 0x04 | 0x20 | 0x80))
            .put(0x03, UInt8(2))
            .put(0x04, UInt8(5))
            .put(0x05, UInt8(10))
        let tlv = HuaweiTLV().put(0x81, object: subTlv)

        let parsed = try GpsParameters.parse(tlv)
        XCTAssertTrue(parsed.supportsSpeed)
        XCTAssertFalse(parsed.supportsDistance)
        XCTAssertTrue(parsed.supportsAltitude)
        XCTAssertFalse(parsed.supportsTotalDistance)
        XCTAssertFalse(parsed.supportsLatLon)
        XCTAssertTrue(parsed.supportsMarsLatLon)
        XCTAssertFalse(parsed.supportsDirection)
        XCTAssertTrue(parsed.supportsPrecision)
        XCTAssertEqual(parsed.format, 2)
        XCTAssertEqual(parsed.locationsPerMessage, 5)
        XCTAssertEqual(parsed.threshold, 10)
    }

    func testGpsParametersMissingOptionalFieldsDefaultToZero() throws {
        let subTlv = HuaweiTLV().put(0x02, UInt8(0))
        let tlv = HuaweiTLV().put(0x81, object: subTlv)

        let parsed = try GpsParameters.parse(tlv)
        XCTAssertEqual(parsed.format, 0)
        XCTAssertEqual(parsed.locationsPerMessage, 0)
        XCTAssertEqual(parsed.threshold, 0)
        XCTAssertFalse(parsed.supportsSpeed)
    }

    func testGpsParametersMissingSupportBitmapThrows() {
        let tlv = HuaweiTLV().put(0x81, object: HuaweiTLV())
        XCTAssertThrowsError(try GpsParameters.parse(tlv))
    }

    func testGpsParametersMissingOuterContainerThrows() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try GpsParameters.parse(tlv))
    }

    // MARK: - GpsStatusRequest / GpsStatusResponse

    func testGpsStatusRequestAlwaysSendsSuccessCode() {
        let hex = GpsStatusRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0")
    }

    func testGpsStatusResponseTrueWhenByteIsOne() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x01))
        XCTAssertTrue(try GpsStatusResponse.parse(tlv))
    }

    func testGpsStatusResponseFalseForAnyOtherByte() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x00))
        XCTAssertFalse(try GpsStatusResponse.parse(tlv))
    }

    func testGpsStatusResponseMissingTagThrows() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try GpsStatusResponse.parse(tlv))
    }

    // MARK: - GpsDataSample / GpsDataRequest

    func testGpsDataSampleDefaultsToAllFieldsAbsent() {
        let sample = GpsDataSample()
        XCTAssertEqual(sample.asTLV().serialize(), [])
    }

    func testGpsDataRequestEmptyListPayload() {
        let hex = GpsDataRequest.payload(samples: []).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8100")
    }

    func testGpsDataRequestOneSampleMatchesIndependentlyComputedVector() {
        let sample = GpsDataSample(speed: 300, latLon: GpsLatLon(lat: 1.5, lon: -2.25))
        let hex = GpsDataRequest.payload(samples: [sample]).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "811a82180302012c0908000000000000f83f0a0800000000000002c0")
    }

    func testGpsDataSampleOnlySetsFieldsThatArePresent() throws {
        var sample = GpsDataSample()
        sample.distance = 42
        let tlv = sample.asTLV()
        XCTAssertFalse(tlv.contains(0x03)) // speed
        XCTAssertEqual(try tlv.int32(0x04), 42) // distance
        XCTAssertFalse(tlv.contains(0x09)) // latLon
    }

    func testGpsDataSampleMarsLatLonUsesDistinctTags() throws {
        var sample = GpsDataSample()
        sample.marsLatLon = GpsLatLon(lat: 10, lon: 20)
        let tlv = sample.asTLV()
        XCTAssertFalse(tlv.contains(0x09))
        XCTAssertFalse(tlv.contains(0x0A))
        XCTAssertTrue(tlv.contains(0x0B))
        XCTAssertTrue(tlv.contains(0x0C))
    }

    // MARK: - GpsDataResponse

    func testGpsDataResponseNotStoppedOnSuccess() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, HuaweiResultCode.success.rawValue)
        XCTAssertFalse(try GpsDataResponse.parse(tlv))
    }

    func testGpsDataResponseStopsOnAnyOtherCode() throws {
        let tlv = HuaweiTLV().put(huaweiResultCodeTag, Int32(0x000186A4))
        XCTAssertTrue(try GpsDataResponse.parse(tlv))
    }

    func testGpsDataResponseMissingResultCodeThrows() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try GpsDataResponse.parse(tlv))
    }

    // MARK: - CurrentGPSRequest

    func testCurrentGPSRequestMatchesIndependentlyComputedVector() {
        let hex = CurrentGPSRequest.payload(timestamp: 1_700_000_000, lat: 48.8566, lon: 2.3522)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01046553f100020876e09c11a56d48400308a835cd3b4ed10240")
    }
}
