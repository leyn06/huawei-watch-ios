// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class ScreenshotP2PPacketsTests: XCTestCase {

    // MARK: - Service identity

    func testServiceIdentityConstants() {
        XCTAssertEqual(ScreenshotP2PService.module, "hw.unitedevice.screenshot")
        XCTAssertEqual(ScreenshotP2PService.package, "com.huawei.watch.screenshot")
        XCTAssertEqual(ScreenshotP2PService.fingerprint, "SystemApp")
    }

    // MARK: - ScreenshotDeviceInfo decoding

    func testDecodesAllFieldsWhenPresent() throws {
        let json = """
        {
            "bezierCurvePoint": {"inPoint": [[1.0, 2.0]], "outPoint": [[3.0, 4.0]]},
            "cutout": 1,
            "compressionAlgorithm": 1,
            "photoHeight": 454,
            "radius": [20.0, 20.0],
            "photoWidth": 454,
            "roundedCutType": 0,
            "startPointX": 5,
            "startPointY": 5,
            "watchType": 1
        }
        """
        let info = try JSONDecoder().decode(ScreenshotDeviceInfo.self, from: Data(json.utf8))
        XCTAssertEqual(info.bezierCurvePoint?.inPoint, [[1.0, 2.0]])
        XCTAssertEqual(info.bezierCurvePoint?.outPoint, [[3.0, 4.0]])
        XCTAssertEqual(info.cutout, 1)
        XCTAssertEqual(info.compressionAlgorithm, 1)
        XCTAssertEqual(info.photoHeight, 454)
        XCTAssertEqual(info.radius, [20.0, 20.0])
        XCTAssertEqual(info.photoWidth, 454)
        XCTAssertEqual(info.roundedCutType, 0)
        XCTAssertEqual(info.startPointX, 5)
        XCTAssertEqual(info.startPointY, 5)
        XCTAssertEqual(info.watchType, 1)
    }

    func testMissingIntFieldsDefaultToZeroRatherThanFailingToDecode() throws {
        let info = try JSONDecoder().decode(ScreenshotDeviceInfo.self, from: Data("{}".utf8))
        XCTAssertEqual(info.cutout, 0)
        XCTAssertEqual(info.compressionAlgorithm, 0)
        XCTAssertEqual(info.photoHeight, 0)
        XCTAssertEqual(info.photoWidth, 0)
        XCTAssertEqual(info.roundedCutType, 0)
        XCTAssertEqual(info.startPointX, 0)
        XCTAssertEqual(info.startPointY, 0)
        XCTAssertEqual(info.watchType, 0)
    }

    func testMissingObjectAndArrayFieldsBecomeNilRatherThanEmpty() throws {
        let info = try JSONDecoder().decode(ScreenshotDeviceInfo.self, from: Data("{}".utf8))
        XCTAssertNil(info.bezierCurvePoint)
        XCTAssertNil(info.radius)
    }

    func testPartialJsonMixesDefaultsAndRealValues() throws {
        let json = """
        {"compressionAlgorithm": 1, "watchType": 2}
        """
        let info = try JSONDecoder().decode(ScreenshotDeviceInfo.self, from: Data(json.utf8))
        XCTAssertEqual(info.compressionAlgorithm, 1)
        XCTAssertEqual(info.watchType, 2)
        XCTAssertEqual(info.cutout, 0)
        XCTAssertNil(info.bezierCurvePoint)
    }

    // MARK: - Outgoing envelopes

    func testNegotiateRequestEnvelope() throws {
        let data = try ScreenshotNegotiateRequest.envelope()
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(object["operateType"] as? Int, 1)
        XCTAssertEqual(object["statusCode"] as? Int, 1)
        XCTAssertEqual(object["hasPermission"] as? Int, 1)
    }

    func testConfigAckResponseEnvelopeAccepted() throws {
        let data = try ScreenshotConfigAckResponse(statusCode: .accepted).envelope()
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(object["operateType"] as? Int, 3)
        XCTAssertEqual(object["statusCode"] as? Int, 1)
    }

    func testConfigAckResponseEnvelopeRejected() throws {
        let data = try ScreenshotConfigAckResponse(statusCode: .rejected).envelope()
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(object["statusCode"] as? Int, 2)
    }

    func testDownloadResponseEnvelope() throws {
        let data = try ScreenshotDownloadResponse(fileName: "shot.png", statusCode: .accepted).envelope()
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(object["operateType"] as? Int, 2)
        XCTAssertEqual(object["fileName"] as? String, "shot.png")
        XCTAssertEqual(object["statusCode"] as? Int, 1)
    }

    // MARK: - screenshotConfigAckStatus

    func testNilDeviceInfoIsRejected() {
        let (status, accepted) = screenshotConfigAckStatus(for: nil)
        XCTAssertEqual(status, .rejected)
        XCTAssertNil(accepted)
    }

    func testUnsupportedCompressionAlgorithmIsRejectedAndDiscarded() {
        let info = ScreenshotDeviceInfo(compressionAlgorithm: 2, watchType: 1)
        let (status, accepted) = screenshotConfigAckStatus(for: info)
        XCTAssertEqual(status, .rejected)
        XCTAssertNil(accepted, "a parsed-but-unsupported config must not be retained")
    }

    func testCompressionAlgorithmOneIsAcceptedAndReturned() {
        let info = ScreenshotDeviceInfo(compressionAlgorithm: 1, watchType: 1)
        let (status, accepted) = screenshotConfigAckStatus(for: info)
        XCTAssertEqual(status, .accepted)
        XCTAssertEqual(accepted, info)
    }

    // MARK: - Crop geometry constants

    func testCropGeometryConstants() {
        XCTAssertEqual(ScreenshotCropGeometry.pixelsToCrop, 1)
        XCTAssertEqual(ScreenshotCropGeometry.cropBorderWidth, 2)
        XCTAssertEqual(ScreenshotCropGeometry.cropBorderColorARGB, 0xFF00_0000)
        XCTAssertEqual(ScreenshotCropGeometry.cropBackgroundColorARGB, 0xFFFF_FFFF)
    }
}
