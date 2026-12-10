// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for FitnessData.java. Hex vectors
// below were computed independently with a small Python TLV encoder,
// not built from the same HuaweiTLV.put(...) calls under test.

import XCTest
@testable import AntipodeProtocol

final class FitnessDataExtrasPacketsTests: XCTestCase {

    func testCommandIds() {
        XCTAssertEqual(ActivityReminderRequest.commandId, 0x07)
        XCTAssertEqual(DeviceReportThresholdRequest.commandId, 0x0E)
        XCTAssertEqual(TruSleepRequest.commandId, 0x16)
        XCTAssertEqual(EnableAutomaticHeartRateRequest.commandId, 0x17)
        XCTAssertEqual(EnableRealtimeHeartRateRequest.commandId, 0x1C)
        XCTAssertEqual(HighHeartRateAlertRequest.commandId, 0x1D)
        XCTAssertEqual(LowHeartRateAlertRequest.commandId, 0x22)
        XCTAssertEqual(NotifyRestHeartRateRequest.commandId, 0x23)
        XCTAssertEqual(EnableAutomaticSpoRequest.commandId, 0x24)
        XCTAssertEqual(LowSpoAlertRequest.commandId, 0x25)
        XCTAssertEqual(RunPaceConfigRequest.commandId, 0x28)
        XCTAssertEqual(MediumToStrengthThresholdRequest.commandId, 0x29)
        XCTAssertEqual(SkinTemperatureMeasurementRequest.commandId, 0x2A)
    }

    func testActivityReminderPayload() {
        let hex = ActivityReminderRequest.payload(
            longSitSwitch: true,
            longSitInterval: 0x3C,
            longSitStart: [0x08, 0x00],
            longSitEnd: [0x14, 0x00],
            cycle: 0x7F
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "811102010103013c040208000502140006017f")
    }

    func testDeviceReportThresholdDefaultsAndPayload() {
        let thresholds = HuaweiReportThreshold.defaultThresholds(currentHour: 10)
        XCTAssertEqual(thresholds.count, 3)
        XCTAssertEqual(thresholds[2].value, 3600) // hour >= 6
        let morning = HuaweiReportThreshold.defaultThresholds(currentHour: 3)
        XCTAssertEqual(morning[2].value, 21600) // hour < 6

        let hex = DeviceReportThresholdRequest.payload(thresholds: thresholds)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "81150205010301f40202050303006402020504030e1002")
    }

    func testReportThresholdBytesShape() {
        let t = HuaweiReportThreshold(dataType: 1, valueType: 3, value: 500, action: 2)
        XCTAssertEqual(t.bytes, [0x01, 0x03, 0x01, 0xF4, 0x02])
    }

    func testTruSleepPayload() {
        let hex = TruSleepRequest.payload(enabled: true).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testEnableAutomaticHeartRatePayload() {
        let hex = EnableAutomaticHeartRateRequest.payload(enabled: true).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testEnableRealtimeHeartRatePayload() {
        let hex = EnableRealtimeHeartRateRequest.payload(enabled: false).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010100")
    }

    func testHighHeartRateAlertEnabledIncludesThreshold() {
        let hex = HighHeartRateAlertRequest.payload(enabled: true, threshold: 0xB4)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0101010201b4")
    }

    func testHighHeartRateAlertDisabledOmitsThreshold() {
        let hex = HighHeartRateAlertRequest.payload(enabled: false, threshold: 0xB4)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010100")
    }

    func testLowHeartRateAlertEnabled() {
        let hex = LowHeartRateAlertRequest.payload(enabled: true, threshold: 40)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101020128")
    }

    func testNotifyRestHeartRatePayloadIsFourByteInt() {
        // Confirms the Java-overload-resolution quirk: tag 0x01 carries
        // a 4-byte 0x00000001, not a single 0x01 byte.
        let hex = NotifyRestHeartRateRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010400000001")
    }

    func testEnableAutomaticSpoPayload() {
        let hex = EnableAutomaticSpoRequest.payload(enabled: true).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testLowSpoAlertEnabled() {
        let hex = LowSpoAlertRequest.payload(enabled: true, threshold: 90)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01010102015a")
    }

    func testRunPaceConfigDefaultsPayload() {
        let hex = RunPaceConfigRequest.payload(HuaweiRunPaceConfig())
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010201c2020201a403020186040201680502014a0602012c")
    }

    func testRunPaceConfigResponseParsesSuccess() throws {
        let tlv = HuaweiTLV().put(0x7F, HuaweiResultCode.success.rawValue)
        XCTAssertTrue(try RunPaceConfigResponse.parse(tlv))
    }

    func testRunPaceConfigResponseParsesFailure() throws {
        let tlv = HuaweiTLV().put(0x7F, Int32(0))
        XCTAssertFalse(try RunPaceConfigResponse.parse(tlv))
    }

    func testRunPaceConfigResponseThrowsOnMissingTag() {
        XCTAssertThrowsError(try RunPaceConfigResponse.parse(HuaweiTLV()))
    }

    func testMediumToStrengthThresholdInRangePassesThrough() {
        let hex = MediumToStrengthThresholdRequest.payload(
            walkRun: 100, climb: 80, heartRate: 70, cycleSpeed: 90, sample: 5, countLength: 7
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01016402015003014604015a050105060107")
    }

    func testMediumToStrengthThresholdWithOptionalParams() {
        let hex = MediumToStrengthThresholdRequest.payload(
            walkRun: 100, climb: 80, heartRate: 70, cycleSpeed: 90, sample: 5, countLength: 7,
            walkRunSpeed: 10, walkRunWithHeartRate: 20
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01016402015003014604015a05010506010707010a080114")
    }

    func testMediumToStrengthThresholdClampsNegativeAndOutOfRange() {
        // walkRun/climb/cycleSpeed negative -> clamp to defaults;
        // heartRate=120 (>100) -> clamp to default; sample/countLength=0
        // (<1) -> clamp to defaults, and countLength's post-clamp value
        // (5) already >= sample's post-clamp value (3), so no raise.
        let hex = MediumToStrengthThresholdRequest.payload(
            walkRun: -1, climb: -1, heartRate: 120, cycleSpeed: -1, sample: 0, countLength: 0
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01016e02013c030140040150050103060105")
    }

    func testMediumToStrengthThresholdRaisesCountLengthToSample() {
        // countLength=2 is individually in-range (1...10), so its own
        // clamp leaves it at 2 -- but 2 < sample (8), so the second,
        // independent check raises it to 8 on the wire.
        let hex = MediumToStrengthThresholdRequest.payload(
            walkRun: 50, climb: 50, heartRate: 50, cycleSpeed: 50, sample: 8, countLength: 2
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010132020132030132040132050108060108")
    }

    func testSkinTemperatureMeasurementEnabled() {
        let hex = SkinTemperatureMeasurementRequest.payload(enabled: true)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101020101")
    }

    func testSkinTemperatureMeasurementDisabled() {
        let hex = SkinTemperatureMeasurementRequest.payload(enabled: false)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101020100")
    }
}
