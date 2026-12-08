// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below (the two-alarm
// EventAlarmsRequest, the empty-list disable-all case, and the
// SmartAlarmRequest plaintext) were each computed independently with a
// small Python TLV encoder — not copied from, or built with, the same
// `HuaweiTLV.put(...)` calls under test — so these are genuine
// byte-exact checks rather than the implementation checking itself.
// The fully-encrypted SmartAlarmRequest vector further down is
// `TestAlarms.testSmartAlarmRequest` upstream, verbatim.

import XCTest
@testable import AntipodeProtocol

final class AlarmsPacketsTests: XCTestCase {

    // MARK: - Service / command ids

    func testServiceAndCommandIds() {
        XCTAssertEqual(AlarmsService.id, 0x08)
        XCTAssertEqual(EventAlarmsRequest.commandId, 0x01)
        XCTAssertEqual(SmartAlarmRequest.commandId, 0x02)
        XCTAssertEqual(EventAlarmsListRequest.commandId, 0x03)
        XCTAssertEqual(SmartAlarmListRequest.commandId, 0x04)
    }

    // MARK: - EventAlarm

    func testEventAlarmDefaultsMatchUpstreamFieldInitializers() {
        let alarm = EventAlarm(index: 1)
        XCTAssertEqual(alarm.status, false)
        XCTAssertEqual(alarm.startHour, -1)
        XCTAssertEqual(alarm.startMinute, -1)
        XCTAssertEqual(alarm.repeatByte, 0)
        XCTAssertEqual(alarm.name, "Alarm")
    }

    func testEventAlarmPackHourMinutePositiveValues() {
        XCTAssertEqual(EventAlarm.packHourMinute(0x13, 0x37), 0x1337)
    }

    func testEventAlarmPackHourMinuteSignedByteValues() {
        // Matches TestAlarms.testEventAlarmsRequest's second alarm:
        // startHour=(byte)0xCA, startMinute=(byte)0xFE -> packed (short)0xCAFE.
        let hour = Int8(bitPattern: 0xCA)
        let minute = Int8(bitPattern: 0xFE)
        XCTAssertEqual(EventAlarm.packHourMinute(hour, minute), Int16(bitPattern: 0xCAFE))
    }

    func testEventAlarmPackHourMinuteSentinelRoundTrips() {
        XCTAssertEqual(EventAlarm.packHourMinute(-1, -1), -1)
    }

    func testEventAlarmAsTLVRoundTrip() throws {
        let alarm = EventAlarm(index: 1, status: true, startHour: 0x13, startMinute: 0x37, repeatByte: 0, name: "Alarm1")
        let roundTripped = try EventAlarm(tlv: alarm.asTLV())
        XCTAssertEqual(roundTripped, alarm)
    }

    func testEventAlarmParseDisabledWithNoTimeTagKeepsSentinel() throws {
        let tlv = HuaweiTLV().put(0x03, UInt8(3)).put(0x04, false)
        let alarm = try EventAlarm(tlv: tlv)
        XCTAssertEqual(alarm.startHour, -1)
        XCTAssertEqual(alarm.startMinute, -1)
    }

    func testEventAlarmParseDisabledButTimeTagPresentStillReadsTime() throws {
        // Upstream's own rationale is "if it is enabled, it should have
        // the time set" -- but conversely, a *disabled* alarm that
        // still carries tag 0x05 has its time read anyway.
        let tlv = HuaweiTLV().put(0x03, UInt8(3)).put(0x04, false).put(0x05, Int16(0x0A1E))
        let alarm = try EventAlarm(tlv: tlv)
        XCTAssertEqual(alarm.startHour, 0x0A)
        XCTAssertEqual(alarm.startMinute, 0x1E)
    }

    func testEventAlarmParseMissingOptionalTagsUseDefaults() throws {
        let tlv = HuaweiTLV().put(0x03, UInt8(5))
        let alarm = try EventAlarm(tlv: tlv)
        XCTAssertEqual(alarm.status, false)
        XCTAssertEqual(alarm.startHour, -1)
        XCTAssertEqual(alarm.startMinute, -1)
        XCTAssertEqual(alarm.repeatByte, 0)
        XCTAssertEqual(alarm.name, "Alarm")
    }

    func testEventAlarmParseMissingIndexThrows() {
        let tlv = HuaweiTLV().put(0x04, true)
        XCTAssertThrowsError(try EventAlarm(tlv: tlv)) { error in
            XCTAssertEqual((error as? MissingTagError)?.tag, 0x03)
        }
    }

    // MARK: - SmartAlarm

    func testSmartAlarmPlainInitAlwaysIndexesOne() {
        let alarm = SmartAlarm(status: true, startHour: 1, startMinute: 2, repeatByte: 3, aheadTime: 4)
        XCTAssertEqual(alarm.index, 1)
    }

    func testSmartAlarmParseMissingOptionalTagsUseDefaults() throws {
        let tlv = HuaweiTLV().put(0x03, UInt8(9))
        let alarm = try SmartAlarm(tlv: tlv)
        XCTAssertEqual(alarm.index, 9)
        XCTAssertEqual(alarm.status, false)
        XCTAssertEqual(alarm.startHour, 0)
        XCTAssertEqual(alarm.startMinute, 0)
        XCTAssertEqual(alarm.repeatByte, 0)
        XCTAssertEqual(alarm.aheadTime, 0)
    }

    func testSmartAlarmParseMissingIndexThrows() {
        let tlv = HuaweiTLV().put(0x04, true)
        XCTAssertThrowsError(try SmartAlarm(tlv: tlv)) { error in
            XCTAssertEqual((error as? MissingTagError)?.tag, 0x03)
        }
    }

    func testSmartAlarmAsTLVRoundTrip() throws {
        let alarm = SmartAlarm(status: true, startHour: 0x13, startMinute: 0x37, repeatByte: 1, aheadTime: 2)
        let roundTripped = try SmartAlarm(tlv: alarm.asTLV())
        XCTAssertEqual(roundTripped, alarm)
    }

    func testSmartAlarmTag07IsAheadTimeNotName() throws {
        // Confirms the schema divergence from EventAlarm's tag 0x07
        // (name, a String) documented on the struct itself.
        let alarm = SmartAlarm(status: true, startHour: 0, startMinute: 0, repeatByte: 0, aheadTime: 9)
        XCTAssertEqual(try alarm.asTLV().byte(0x07), UInt8(9))
    }

    // MARK: - EventAlarmsRequest

    func testEventAlarmsRequestEmptyListDisablesAll() {
        let hex = EventAlarmsRequest.payload(alarms: []).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "81058203030101")
    }

    func testEventAlarmsRequestMatchesUpstreamTwoAlarmVector() {
        // Reproduces TestAlarms.testEventAlarmsRequest's two alarms.
        let alarm1 = EventAlarm(index: 1, status: true, startHour: 0x13, startMinute: 0x37, repeatByte: 0, name: "Alarm1")
        let alarm2 = EventAlarm(
            index: 2, status: false,
            startHour: Int8(bitPattern: 0xCA), startMinute: Int8(bitPattern: 0xFE),
            repeatByte: 1, name: "Alarm2"
        )
        let hex = EventAlarmsRequest.payload(alarms: [alarm1, alarm2]).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(
            hex,
            "812e8215030101040101050213370601000706416c61726d3182150301020401000502cafe0601010706416c61726d32"
        )
    }

    // MARK: - SmartAlarmRequest

    func testSmartAlarmRequestPlaintextMatchesUpstreamVector() {
        // TestAlarms.testSmartAlarmRequest's `expectedTlv`, before
        // encryption.
        let smartAlarm = SmartAlarm(status: true, startHour: 0x13, startMinute: 0x37, repeatByte: 1, aheadTime: 2)
        let hex = SmartAlarmRequest.payload(smartAlarm).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8112821003010104010105021337060101070102")
    }

#if canImport(CryptoKit) && canImport(CommonCrypto)
    // MARK: - Full pipeline, byte-exact against TestAlarms.testSmartAlarmRequest
    // (needs CryptoKit/CommonCrypto -- macOS CI only, like EncryptedEnvelopeTests.)

    func testSmartAlarmRequestMatchesUpstreamByteExactVector() throws {
        let smartAlarm = SmartAlarm(status: true, startHour: 0x13, startMinute: 0x37, repeatByte: 1, aheadTime: 2)
        let plaintext = try HuaweiTLV().parse(SmartAlarmRequest.payload(smartAlarm))

        // The test's stub ParamsProvider never sets encryptMethod=0x01
        // nor deviceSupportType=0x04, so upstream's own `useGCM` check
        // is false here -- plain AES-128-CBC/PKCS7, not GCM.
        let zeroKey = [UInt8](repeating: 0, count: 16)
        let zeroIV = [UInt8](repeating: 0, count: 16)
        let envelope = try HuaweiEnvelope.wrap(plaintext, useGCM: false, key: zeroKey, iv: zeroIV)

        let frames = HuaweiPacketSerializer.serialize(
            serviceId: AlarmsService.id,
            commandId: SmartAlarmRequest.commandId,
            payload: envelope.serialize()
        )

        XCTAssertEqual(frames.count, 1)
        let hex = frames[0].map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(
            hex,
            "5a003a0008027c01017d10000000000000000000000000000000007e20cd7f8067028d46fbc10bed6c46b759ba08fdde3bee54bd4f27f6529aaebf55d9e0a6"
        )
    }
#endif

    // MARK: - EventAlarmsList / SmartAlarmList request/response

    func testEventAlarmsListRequestPayloadIsTagOnly() {
        XCTAssertEqual(EventAlarmsListRequest.payload(), HuaweiTLV().put(0x01).serialize())
    }

    func testSmartAlarmListRequestPayloadIsTagOnly() {
        XCTAssertEqual(SmartAlarmListRequest.payload(), HuaweiTLV().put(0x01).serialize())
    }

    func testEventAlarmsListResponseParsesMultipleAlarms() throws {
        let alarm1 = EventAlarm(index: 1, status: true, startHour: 7, startMinute: 30, repeatByte: 0, name: "A")
        let alarm2 = EventAlarm(index: 2, status: false, name: "B")
        let tlv = HuaweiTLV().put(0x81, object: HuaweiTLV()
            .put(0x82, object: alarm1.asTLV())
            .put(0x82, object: alarm2.asTLV())
        )
        let parsed = try EventAlarmsListResponse.parse(tlv)
        XCTAssertEqual(parsed, [alarm1, alarm2])
    }

    func testSmartAlarmListResponseParsesPresentAlarm() throws {
        let alarm = SmartAlarm(status: true, startHour: 6, startMinute: 0, repeatByte: 0, aheadTime: 10)
        let tlv = HuaweiTLV().put(0x81, object: HuaweiTLV().put(0x82, object: alarm.asTLV()))
        let parsed = try SmartAlarmListResponse.parse(tlv)
        XCTAssertEqual(parsed, alarm)
    }

    func testSmartAlarmListResponseNilWhenAbsent() throws {
        let tlv = HuaweiTLV().put(0x81, object: HuaweiTLV())
        let parsed = try SmartAlarmListResponse.parse(tlv)
        XCTAssertNil(parsed)
    }
}
