// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class CameraRemotePacketsTests: XCTestCase {

    // MARK: - Shared service id

    func testSharesServiceIdWithDeviceConfig() {
        // Confirmed from source: CameraRemote.id == DeviceConfig.id == 0x01.
        XCTAssertEqual(CameraRemoteSetupRequest.serviceId, HuaweiService.deviceConfig.rawValue)
        XCTAssertEqual(CameraRemoteStatusRequest.serviceId, HuaweiService.deviceConfig.rawValue)
        XCTAssertEqual(CameraRemoteSetupRequest.serviceId, 0x01)
    }

    func testCommandIds() {
        XCTAssertEqual(CameraRemoteStatusRequest.commandId, 0x29)
        XCTAssertEqual(CameraRemoteSetupRequest.commandId, 0x2A)
    }

    // MARK: - CameraRemoteSetupRequest

    func testCameraRemoteSetupEventRawValues() {
        XCTAssertEqual(CameraRemoteSetupEvent.enableCamera.rawValue, 0x00)
        XCTAssertEqual(CameraRemoteSetupEvent.cameraStarted.rawValue, 0x01)
        XCTAssertEqual(CameraRemoteSetupEvent.cameraStopped.rawValue, 0x02)
    }

    func testCameraRemoteSetupPayloadEncodesEventByte() throws {
        for event in [CameraRemoteSetupEvent.enableCamera, .cameraStarted, .cameraStopped] {
            let tlv = try HuaweiTLV().parse(CameraRemoteSetupRequest.payload(event: event))
            XCTAssertEqual(try tlv.byte(0x01), event.rawValue)
        }
    }

    func testCameraRemoteSetupPayloadMatchesIndependentHex() {
        // tag 0x01, len 1, value 0x01 (cameraStarted).
        let hex = CameraRemoteSetupRequest.payload(event: .cameraStarted)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    // MARK: - CameraRemoteStatusRequest

    func testCameraRemoteStatusRequestAlwaysSendsSuccessCode() {
        let hex = CameraRemoteStatusRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "7f04000186a0")
    }

    // MARK: - CameraRemoteStatusResponse

    func testCameraRemoteStatusResponseParsesAllThreeEvents() throws {
        XCTAssertEqual(try CameraRemoteStatusResponse.parse(HuaweiTLV().put(0x01, UInt8(1))), .openCamera)
        XCTAssertEqual(try CameraRemoteStatusResponse.parse(HuaweiTLV().put(0x01, UInt8(2))), .takePicture)
        XCTAssertEqual(try CameraRemoteStatusResponse.parse(HuaweiTLV().put(0x01, UInt8(3))), .closeCamera)
    }

    func testCameraRemoteStatusResponseUnrecognizedByteIsNilNotThrow() throws {
        // Mirrors upstream's own switch with no default branch: an
        // out-of-range byte silently leaves the field unset, not an
        // error.
        let parsed = try CameraRemoteStatusResponse.parse(HuaweiTLV().put(0x01, UInt8(9)))
        XCTAssertNil(parsed)
    }

    func testCameraRemoteStatusResponseMissingTagThrows() {
        XCTAssertThrowsError(try CameraRemoteStatusResponse.parse(HuaweiTLV()))
    }
}
