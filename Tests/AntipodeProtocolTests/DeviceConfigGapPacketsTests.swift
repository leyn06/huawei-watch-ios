// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for these DeviceConfig.java
// commands. Test vectors below were computed independently with a
// Python TLV encoder.

import XCTest
@testable import AntipodeProtocol

final class DeviceConfigGapPacketsTests: XCTestCase {

    func testCommandIds() {
        XCTAssertEqual(ActivateOnLiftRequest.commandId, 0x09)
        XCTAssertEqual(DndDeleteRequest.commandId, 0x0B)
        XCTAssertEqual(DndAddRequest.commandId, 0x0C)
        XCTAssertEqual(FactoryResetRequest.commandId, 0x0D)
        XCTAssertEqual(PhoneInfoRequest.commandId, 0x10)
        XCTAssertEqual(NavigateOnRotateRequest.commandId, 0x1B)
        XCTAssertEqual(WearLocationRequest.commandId, 0x1A)
        XCTAssertEqual(DndLiftWristTypeRequest.commandId, 0x1D)
        XCTAssertEqual(GetDefaultSwitchRequest.commandId, 0x21)
        XCTAssertEqual(AcceptAgreementRequest.commandId, 0x30)
        XCTAssertEqual(ConnectStatusRequest.commandId, 0x35)
        XCTAssertEqual(ExpandCapabilityRequest.commandId, 0x37)
        XCTAssertEqual(WearStatusRequest.commandId, 0x3D)
        XCTAssertEqual(SetUpDeviceStatusRequest.commandId, 0x3E)
        XCTAssertEqual(ReverseCapabilitiesRequest.commandId, 0x3F)
        XCTAssertEqual(SupportedServicesRequest.commandId, 0x02)
        XCTAssertEqual(DateFormatRequest.commandId, 0x04)
        XCTAssertEqual(TimeRequest.commandId, 0x05)
        XCTAssertEqual(ProductInfoRequest.commandId, 0x07)
        XCTAssertEqual(BatteryLevelRequest.commandId, 0x08)
        XCTAssertEqual(TimeZoneIdRequest.commandId, 0x32)
        XCTAssertEqual(ActivityTypeRequest.commandId, 0x12)
        XCTAssertEqual(DeviceConfigCommand.batteryLevelChanged.rawValue, 0x27)
    }

    // MARK: - ActivateOnLiftRequest

    func testActivateOnLiftPayload() {
        XCTAssertEqual(ActivateOnLiftRequest.payload(activate: true), [0x01, 0x01, 0x01])
        XCTAssertEqual(ActivateOnLiftRequest.payload(activate: false), [0x01, 0x01, 0x00])
    }

    // MARK: - DndDeleteRequest / DndAddRequest

    func testDndDeletePayload() {
        XCTAssertEqual(DndDeleteRequest.payload(), [0x81, 0x03, 0x02, 0x01, 0x01])
    }

    func testDndAddPayloadWithLiftWrist() {
        let expected: [UInt8] = [
            0x81, 0x18, 0x02, 0x01, 0x01, 0x03, 0x01, 0x01, 0x04, 0x01, 0x00,
            0x05, 0x02, 0x07, 0x1E, 0x06, 0x02, 0x16, 0x00, 0x07, 0x01, 0x7F,
            0x08, 0x02, 0x00, 0x01,
        ]
        XCTAssertEqual(
            DndAddRequest.payload(
                dndEnable: true,
                start: [0x07, 0x1E],
                end: [0x16, 0x00],
                cycle: 0x7F,
                dndLiftWristType: 1,
                allowDndLiftWrist: true
            ),
            expected
        )
    }

    func testDndAddPayloadWithoutLiftWrist() {
        let expected: [UInt8] = [
            0x81, 0x14, 0x02, 0x01, 0x01, 0x03, 0x01, 0x00, 0x04, 0x01, 0x00,
            0x05, 0x02, 0x07, 0x1E, 0x06, 0x02, 0x16, 0x00, 0x07, 0x01, 0x7F,
        ]
        XCTAssertEqual(
            DndAddRequest.payload(
                dndEnable: false,
                start: [0x07, 0x1E],
                end: [0x16, 0x00],
                cycle: 0x7F,
                dndLiftWristType: 1,
                allowDndLiftWrist: false
            ),
            expected
        )
    }

    // MARK: - FactoryResetRequest

    func testFactoryResetPayload() {
        XCTAssertEqual(FactoryResetRequest.payload(), [0x01, 0x01, 0x01])
    }

    // MARK: - PhoneInfoRequest / PhoneInfoResponse

    func testPhoneInfoRequestPayloadCoversEveryBranch() {
        let expected: [UInt8] = [
            0x02, 0x00, 0x04, 0x00, 0x08, 0x02, 0x31, 0x34, 0x11, 0x04, 0x5F, 0x5E, 0x30, 0x6C,
            0x15, 0x00,
            0x10, 0x01, 0x00, 0x13, 0x01, 0x00, 0x14, 0x01, 0x00, 0x16, 0x01, 0x00, 0x99, 0x01, 0x00,
        ]
        XCTAssertEqual(
            PhoneInfoRequest.payload(phoneInfo: [
                0x00, 0x02, 0x04, 0x08, 0x0F, 0x11, 0x15, 0x10, 0x13, 0x14, 0x16, 0x99,
            ]),
            expected
        )
    }

    func testPhoneInfoResponseIsAck() throws {
        let tlv = try HuaweiTLV().parse([0x7F, 0x04, 0x00, 0x01, 0x86, 0xA0])
        let response = PhoneInfoResponse.parse(tlv)
        XCTAssertTrue(response.isAck)
        XCTAssertNil(response.info)
    }

    func testPhoneInfoResponseOverallocatesInfoArray() throws {
        // Two elements, tags 0x02 (empty value) and 0x08 (2-byte value
        // "14"): serialized byte length is (1+1+0) + (1+1+2) = 6, but
        // only 2 elements exist -- `info` should be 6 bytes long with
        // only the first two slots meaningful, per upstream's own
        // over-allocation quirk (see this type's doc comment).
        let tlv = try HuaweiTLV().parse([0x02, 0x00, 0x08, 0x02, 0x31, 0x34])
        let response = PhoneInfoResponse.parse(tlv)
        XCTAssertFalse(response.isAck)
        XCTAssertEqual(response.info, [0x02, 0x08, 0x00, 0x00, 0x00, 0x00])
    }

    // MARK: - NavigateOnRotateRequest / WearLocationRequest

    func testNavigateOnRotatePayload() {
        XCTAssertEqual(NavigateOnRotateRequest.payload(navigate: true), [0x01, 0x01, 0x01])
    }

    func testWearLocationPayload() {
        XCTAssertEqual(WearLocationRequest.payload(location: 0x02), [0x01, 0x01, 0x02])
    }

    // MARK: - DndLiftWristType

    func testDndLiftWristTypeRequestPayload() {
        XCTAssertEqual(DndLiftWristTypeRequest.payload(), [0x01, 0x00])
    }

    func testDndLiftWristTypeResponseParsesSignExtendingWiden() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x02, 0x00, 0x02])
        let response = try DndLiftWristTypeResponse.parse(tlv)
        XCTAssertEqual(response.dndLiftWristType, 2)
    }

    // MARK: - GetDefaultSwitchRequest

    func testGetDefaultSwitchPayload() {
        XCTAssertEqual(GetDefaultSwitchRequest.payload(), [0x01, 0x00])
    }

    // MARK: - AcceptAgreementRequest

    func testAcceptAgreementPayload() {
        let expected: [UInt8] = [
            // The inner container's content is 219 bytes, which is
            // >= 128, so it needs the project's 2-byte big-endian
            // base-128 VarInt length encoding (see TLV.swift) rather
            // than a single length byte: 219 = 0b1_1011011, so
            // 0x81 (continuation + high 7 bits = 1), 0x5B (low 7
            // bits = 0x5B = 91) -- not a single 0xDB byte.
            0x81, 0x81, 0x5B,
            0x82, 0x4C,
            0x03, 0x21, 0x73, 0x6F, 0x66, 0x74, 0x77, 0x61, 0x72, 0x65, 0x5F, 0x75, 0x70,
            0x64, 0x61, 0x74, 0x65, 0x5F, 0x73, 0x65, 0x72, 0x76, 0x69, 0x63, 0x65, 0x5F,
            0x73, 0x74, 0x61, 0x74, 0x65, 0x6D, 0x65, 0x6E, 0x74,
            0x04, 0x01, 0x01,
            0x05, 0x15, 0x32, 0x30, 0x32, 0x33, 0x30, 0x35, 0x30, 0x38, 0x2D, 0x32, 0x30,
            0x32, 0x33, 0x30, 0x35, 0x30, 0x38, 0x2D, 0x30, 0x2D, 0x30,
            0x06, 0x0D, 0x31, 0x37, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30,
            0x82, 0x48,
            0x03, 0x1D, 0x64, 0x65, 0x76, 0x69, 0x63, 0x65, 0x5F, 0x69, 0x6E, 0x66, 0x6F,
            0x72, 0x6D, 0x61, 0x74, 0x69, 0x6F, 0x6E, 0x5F, 0x6D, 0x61, 0x6E, 0x61, 0x67,
            0x65, 0x6D, 0x65, 0x6E, 0x74,
            0x04, 0x01, 0x01,
            0x05, 0x15, 0x32, 0x30, 0x32, 0x33, 0x30, 0x35, 0x30, 0x38, 0x2D, 0x32, 0x30,
            0x32, 0x33, 0x30, 0x35, 0x30, 0x38, 0x2D, 0x30, 0x2D, 0x30,
            0x06, 0x0D, 0x31, 0x37, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30,
            0x82, 0x41,
            0x03, 0x16, 0x75, 0x73, 0x65, 0x72, 0x5F, 0x6C, 0x69, 0x63, 0x65, 0x6E, 0x73,
            0x65, 0x5F, 0x61, 0x67, 0x72, 0x65, 0x65, 0x6D, 0x65, 0x6E, 0x74,
            0x04, 0x01, 0x01,
            0x05, 0x15, 0x32, 0x30, 0x32, 0x33, 0x30, 0x35, 0x30, 0x38, 0x2D, 0x32, 0x30,
            0x32, 0x33, 0x30, 0x35, 0x30, 0x38, 0x2D, 0x30, 0x2D, 0x30,
            0x06, 0x0D, 0x31, 0x37, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30, 0x30,
        ]
        XCTAssertEqual(AcceptAgreementRequest.payload(timestampMillis: 1_700_000_000_000), expected)
    }

    // MARK: - ConnectStatusRequest

    func testConnectStatusPayload() {
        XCTAssertEqual(ConnectStatusRequest.payload(), [0x01, 0x01, 0x01])
    }

    // MARK: - ExpandCapability

    func testExpandCapabilityRequestPayload() {
        XCTAssertEqual(ExpandCapabilityRequest.payload(), [0x01, 0x00])
    }

    func testExpandCapabilityResponseParsesUnguardedRawBytes() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x04, 0xFD, 0xF7, 0x73, 0x7A])
        let response = try ExpandCapabilityResponse.parse(tlv)
        XCTAssertEqual(response.expandCapabilities, [0xFD, 0xF7, 0x73, 0x7A])
    }

    func testExpandCapabilityResponseThrowsWhenMissing() {
        XCTAssertThrowsError(try ExpandCapabilityResponse.parse(HuaweiTLV()))
    }

    // MARK: - WearStatusRequest

    func testWearStatusPayload() {
        XCTAssertEqual(WearStatusRequest.payload(), [0x01, 0x00])
    }

    // MARK: - SetUpDeviceStatusRequest

    func testSetUpDeviceStatusPayload() {
        let expected: [UInt8] = [0x01, 0x01, 0x03, 0x02, 0x07, 0x50, 0x69, 0x78, 0x65, 0x6C, 0x20, 0x38, 0x03, 0x01, 0x00]
        XCTAssertEqual(SetUpDeviceStatusRequest.payload(relationShip: 3, deviceName: "Pixel 8"), expected)
    }

    // MARK: - ReverseCapabilitiesRequest

    func testReverseCapabilitiesPayload() {
        XCTAssertEqual(ReverseCapabilitiesRequest.payload(), [0x01, 0x04, 0xFD, 0xF7, 0x73, 0x7A])
    }

    // MARK: - SupportedServices

    func testSupportedServicesRequestPayload() {
        XCTAssertEqual(
            SupportedServicesRequest.payload(allSupportedServices: [0x02, 0x03]),
            [0x01, 0x02, 0x02, 0x03]
        )
    }

    func testSupportedServicesResponseParsesUnguarded() throws {
        let tlv = try HuaweiTLV().parse([0x02, 0x02, 0x02, 0x03])
        let response = try SupportedServicesResponse.parse(tlv)
        XCTAssertEqual(response.supportedServices, [0x02, 0x03])
    }

    func testSupportedServicesEchoParsesUnguarded() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x02, 0x02, 0x03])
        let echo = try SupportedServicesEcho.parse(tlv)
        XCTAssertEqual(echo.allSupportedServices, [0x02, 0x03])
    }

    func testKnownSupportedServicesConstantIsConfirmedTable() {
        XCTAssertEqual(SupportedServicesService.knownSupportedServices.count, 43)
        XCTAssertEqual(SupportedServicesService.knownSupportedServices.first, 0x02)
        XCTAssertEqual(SupportedServicesService.knownSupportedServices.last, 0x35)
    }

    // MARK: - DateFormat

    func testDateFormatRequestPayload() {
        XCTAssertEqual(
            DateFormatRequest.payload(dateFormat: 1, timeFormat: 0),
            [0x81, 0x06, 0x02, 0x01, 0x01, 0x03, 0x01, 0x00]
        )
    }

    func testDateFormatEchoUsesDefaultsWhenMissing() {
        let tlv = HuaweiTLV()
        let echo = DateFormatEcho.parse(tlv)
        XCTAssertEqual(echo.dateFormat, 0)
        XCTAssertEqual(echo.timeFormat, 0)
    }

    func testDateFormatEchoParsesPresentValues() throws {
        let tlv = try HuaweiTLV().parse([0x02, 0x01, 0x01, 0x03, 0x01, 0x02])
        let echo = DateFormatEcho.parse(tlv)
        XCTAssertEqual(echo.dateFormat, 1)
        XCTAssertEqual(echo.timeFormat, 2)
    }

    // MARK: - TimeRequest

    func testTimeRequestPayloadPositiveWholeHourOffset() {
        // 2023-11-14T22:13:20Z (epoch 1700000000), UTC+1, no DST.
        XCTAssertEqual(
            TimeRequest.payload(epochSeconds: 1_700_000_000, utcOffsetSeconds: 3600),
            [0x01, 0x04, 0x65, 0x53, 0xF1, 0x00, 0x02, 0x02, 0x01, 0x00]
        )
    }

    func testTimeRequestPayloadNegativeHalfHourOffset() {
        // -4:30 (-16200s): hour byte is (4 + 128) truncated to a
        // signed byte (132 -> -124, i.e. 0x84), minute byte keeps
        // Java's truncating-toward-zero sign (-30, i.e. 0xE2).
        XCTAssertEqual(
            TimeRequest.payload(epochSeconds: 1_700_000_000, utcOffsetSeconds: -16200),
            [0x01, 0x04, 0x65, 0x53, 0xF1, 0x00, 0x02, 0x02, 0x84, 0xE2]
        )
    }

    func testTimeRequestResponseDefaultsToZeroWhenMissing() {
        let response = TimeRequestResponse.parse(HuaweiTLV())
        XCTAssertEqual(response.deviceTime, 0)
    }

    func testTimeRequestResponseParsesPresentValue() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x04, 0x65, 0x53, 0xF1, 0x00])
        let response = TimeRequestResponse.parse(tlv)
        XCTAssertEqual(response.deviceTime, 1_700_000_000)
    }

    // MARK: - ProductInfo

    func testProductInfoRequestPayloadForAWDevice() {
        let expected: [UInt8] = [
            0x01, 0x00, 0x02, 0x00, 0x03, 0x00, 0x07, 0x00, 0x09, 0x00, 0x0A, 0x00, 0x0C, 0x00, 0x11, 0x00,
        ]
        XCTAssertEqual(ProductInfoRequest.payload(deviceType: .aw), expected)
    }

    func testProductInfoRequestPayloadForOtherDeviceTypes() {
        let expected: [UInt8] = [
            0x01, 0x00, 0x02, 0x00, 0x07, 0x00, 0x09, 0x00, 0x0A, 0x00, 0x11, 0x00, 0x12, 0x00,
            0x16, 0x00, 0x1A, 0x00, 0x1D, 0x00, 0x1E, 0x00, 0x1F, 0x00, 0x20, 0x00, 0x21, 0x00,
            0x22, 0x00, 0x23, 0x00,
        ]
        XCTAssertEqual(ProductInfoRequest.payload(deviceType: .br), expected)
        XCTAssertEqual(ProductInfoRequest.payload(deviceType: .ble), expected)
        XCTAssertEqual(ProductInfoRequest.payload(deviceType: .other), expected)
    }

    func testProductInfoResponseTrimsProductModelAndDefaultsOtaLength() throws {
        let tlv = try HuaweiTLV().parse([
            0x07, 0x01, 0x31,
            0x0A, 0x05, 0x20, 0x41, 0x42, 0x43, 0x20,
        ])
        let response = try ProductInfoResponse.parse(tlv)
        XCTAssertNil(response.hardwareVersion)
        XCTAssertEqual(response.softwareVersion, "1")
        XCTAssertNil(response.serialNumber)
        XCTAssertEqual(response.productModel, "ABC")
        XCTAssertNil(response.packageName)
        XCTAssertNil(response.deviceName)
        XCTAssertEqual(response.regionCode, 0)
        XCTAssertEqual(response.otaSignatureLength, 256)
    }

    func testProductInfoResponseThrowsWhenSoftwareVersionMissing() {
        let tlv = HuaweiTLV()
        XCTAssertThrowsError(try ProductInfoResponse.parse(tlv))
    }

    // MARK: - BatteryLevel

    func testBatteryLevelRequestPayload() {
        XCTAssertEqual(BatteryLevelRequest.payload(), [0x01, 0x00])
    }

    func testBatteryLevelResponseWithOptionalFieldsAbsent() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0x4B])
        let response = try BatteryLevelResponse.parse(tlv)
        XCTAssertEqual(response.level, 0x4B)
        XCTAssertNil(response.multiLevel)
        XCTAssertNil(response.status)
    }

    func testBatteryLevelResponseWithOptionalFieldsPresent() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0x4B, 0x02, 0x01, 0x01, 0x03, 0x01, 0x02])
        let response = try BatteryLevelResponse.parse(tlv)
        XCTAssertEqual(response.level, 0x4B)
        XCTAssertEqual(response.multiLevel, [0x01])
        XCTAssertEqual(response.status, [0x02])
    }

    // MARK: - TimeZoneIdRequest

    func testTimeZoneIdRequestPayload() {
        let expected: [UInt8] = [
            0x01, 0x04, 0x65, 0x53, 0xF1, 0x00,
            0x02, 0x02, 0x01, 0x00,
            0x03, 0x0C, 0x45, 0x75, 0x72, 0x6F, 0x70, 0x65, 0x2F, 0x50, 0x61, 0x72, 0x69, 0x73,
        ]
        XCTAssertEqual(
            TimeZoneIdRequest.payload(epochSeconds: 1_700_000_000, utcOffsetSeconds: 3600, zoneId: "Europe/Paris"),
            expected
        )
    }

    // MARK: - ActivityTypeRequest

    func testActivityTypePayload() {
        XCTAssertEqual(ActivityTypeRequest.payload(), [0x01, 0x00])
    }
}
