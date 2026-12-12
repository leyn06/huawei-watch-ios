// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Earphones.java. Payload hex
// vectors were computed independently with a small Python TLV
// encoder; parse tests build their input TLVs directly with
// HuaweiTLV.put(...), which is non-circular here since those tests
// exercise parsing, never serialization.

import XCTest
@testable import AntipodeProtocol

final class EarphonesPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(EarphonesService.id, 0x2B)
        XCTAssertEqual(EarphonesCommand.inEarState.rawValue, 0x03)
        XCTAssertEqual(EarphonesSetAudioModeRequest.commandId, 0x04)
        XCTAssertEqual(EarphonesSetANCModeRequest.commandId, 0x04)
        XCTAssertEqual(EarphonesSetVoiceBoostRequest.commandId, 0x04)
        XCTAssertEqual(EarphonesSetPauseWhenRemovedFromEarRequest.commandId, 0x10)
        XCTAssertEqual(EarphonesGetAudioModeRequest.commandId, 0x2A)
        XCTAssertEqual(EarphonesSetBetterAudioQualityRequest.commandId, 0xA2)
        XCTAssertEqual(EarphonesGetBetterAudioQualityRequest.commandId, 0xA3)
    }

    // MARK: - InEarState

    func testInEarStateParsePresent() {
        let tlv = HuaweiTLV().put(0x08, UInt8(0x01)).put(0x09, UInt8(0x00))
        XCTAssertEqual(
            EarphonesInEarState.parse(tlv),
            EarphonesInEarState(leftState: 1, rightState: 0)
        )
    }

    func testInEarStateParseDefaultsToSentinelWhenMissing() {
        XCTAssertEqual(
            EarphonesInEarState.parse(HuaweiTLV()),
            EarphonesInEarState(leftState: 0xFF, rightState: 0xFF)
        )
    }

    // MARK: - SetAudioMode / SetANCMode / SetVoiceBoost (shared command 0x04)

    func testSetAudioModeOffPayloadHasZeroEnableFlag() {
        let hex = EarphonesSetAudioModeRequest.payload(mode: .off)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "01020000")
    }

    func testSetAudioModeAncPayloadHasFFEnableFlag() {
        let hex = EarphonesSetAudioModeRequest.payload(mode: .anc)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010201ff")
    }

    func testSetAudioModeTransparencyPayloadHasFFEnableFlag() {
        let hex = EarphonesSetAudioModeRequest.payload(mode: .transparency)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010202ff")
    }

    func testSetANCModePayloadUsesAncDiscriminator() {
        let hex = EarphonesSetANCModeRequest.payload(mode: .comfort)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "02020101")
    }

    func testSetANCModeDynamicPayload() {
        let hex = EarphonesSetANCModeRequest.payload(mode: .dynamic)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "02020103")
    }

    func testSetVoiceBoostOnPayloadUsesTransparencyDiscriminator() {
        let hex = EarphonesSetVoiceBoostRequest.payload(mode: .on)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "02020201")
    }

    func testSetVoiceBoostOffPayload() {
        // Confirms the non-monotonic on=1/off=2 codes are preserved,
        // not silently "normalized" to the usual 1/0 shape.
        let hex = EarphonesSetVoiceBoostRequest.payload(mode: .off)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "02020202")
    }

    // MARK: - SetPauseWhenRemovedFromEar

    func testSetPauseWhenRemovedFromEarPayloadTrue() {
        let hex = EarphonesSetPauseWhenRemovedFromEarRequest.payload(enabled: true)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testSetPauseWhenRemovedFromEarPayloadFalse() {
        let hex = EarphonesSetPauseWhenRemovedFromEarRequest.payload(enabled: false)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010100")
    }

    // MARK: - GetAudioMode

    func testGetAudioModeRequestPayloadIsEmpty() {
        XCTAssertEqual(EarphonesGetAudioModeRequest.payload(), [])
    }

    func testAudioModeStateParse() throws {
        let tlv = HuaweiTLV().put(0x01, Int16(0x0102))
        let result = try EarphonesAudioModeState.parse(tlv)
        XCTAssertEqual(result.fullState, 0x0102)
        XCTAssertEqual(result.state, 0x02) // low byte of 0x0102
    }

    func testAudioModeStateParseNegativeFullState() throws {
        let tlv = HuaweiTLV().put(0x01, Int16(bitPattern: 0xFF80))
        let result = try EarphonesAudioModeState.parse(tlv)
        XCTAssertEqual(result.fullState, Int16(bitPattern: 0xFF80))
        XCTAssertEqual(result.state, 0x80)
    }

    func testAudioModeStateParseThrowsOnMissingTag() {
        XCTAssertThrowsError(try EarphonesAudioModeState.parse(HuaweiTLV()))
    }

    // MARK: - SetBetterAudioQuality

    func testSetBetterAudioQualityOnPayload() {
        let hex = EarphonesSetBetterAudioQualityRequest.payload(mode: .on)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101")
    }

    func testSetBetterAudioQualityOffPayload() {
        let hex = EarphonesSetBetterAudioQualityRequest.payload(mode: .off)
            .map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010100")
    }

    // MARK: - GetBetterAudioQuality

    func testGetBetterAudioQualityRequestPayloadIsEmpty() {
        XCTAssertEqual(EarphonesGetBetterAudioQualityRequest.payload(), [])
    }

    func testGetBetterAudioQualityResponseParsesOn() {
        let tlv = HuaweiTLV().put(0x02, UInt8(1))
        XCTAssertEqual(EarphonesGetBetterAudioQualityResponse.parse(tlv), .on)
    }

    func testGetBetterAudioQualityResponseParsesOffForAnyOtherValue() {
        let tlv = HuaweiTLV().put(0x02, UInt8(0))
        XCTAssertEqual(EarphonesGetBetterAudioQualityResponse.parse(tlv), .off)
    }

    func testGetBetterAudioQualityResponseDefaultsToOffWhenMissing() {
        XCTAssertEqual(EarphonesGetBetterAudioQualityResponse.parse(HuaweiTLV()), .off)
    }
}
