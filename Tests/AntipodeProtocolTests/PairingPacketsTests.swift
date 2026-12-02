import XCTest
@testable import AntipodeProtocol

final class PairingPacketsTests: XCTestCase {

    // MARK: - LinkParams

    func testLinkParamsRequestForBROmitsTagSix() {
        let tlv = LinkParamsRequest(deviceType: .br).buildRequestTLV()
        XCTAssertTrue(tlv.contains(0x01))
        XCTAssertTrue(tlv.contains(0x02))
        XCTAssertTrue(tlv.contains(0x03))
        XCTAssertTrue(tlv.contains(0x04))
        XCTAssertFalse(tlv.contains(0x06))
    }

    func testLinkParamsRequestForAWIncludesTagSix() {
        let tlv = LinkParamsRequest(deviceType: .aw).buildRequestTLV()
        XCTAssertTrue(tlv.contains(0x06))
    }

    func testLinkParamsResponseUnpacksTagFive() throws {
        let packed: [UInt8] = [0xAA, 0x02] + (UInt8(3)...UInt8(18)).map { $0 } // byte0 unused, byte1=authVersion(2), bytes2..17 = nonce
        let tlv = HuaweiTLV()
            .put(0x01, UInt8(1))
            .put(0x05, packed)
            .put(0x07, UInt8(0x02))
            .put(0x08, UInt8(0x01))
            .put(0x09, UInt8(0x01))
            .put(0x0C, UInt8(0x01))
        let response = try LinkParamsResponse(tlv: tlv)
        XCTAssertEqual(response.protocolVersion, 1)
        XCTAssertEqual(response.authVersion, 2)
        XCTAssertEqual(response.serverNonce, Array((UInt8(3)...UInt8(18)).map { $0 }))
        XCTAssertEqual(response.deviceSupportType, 0x02)
        XCTAssertEqual(response.authAlgo, 0x01)
        XCTAssertEqual(response.bondState, 0x01)
        XCTAssertEqual(response.encryptMethod, 0x01)
    }

    func testLinkParamsResponseThrowsWhenTagFiveTooShort() {
        let tlv = HuaweiTLV().put(0x05, [0x01, 0x02])
        XCTAssertThrowsError(try LinkParamsResponse(tlv: tlv))
    }

    func testLinkParamsResponseAppliesDefaultsWhenOptionalTagsMissing() throws {
        let tlv = HuaweiTLV().put(0x05, [UInt8](repeating: 0, count: 18))
        let response = try LinkParamsResponse(tlv: tlv)
        XCTAssertEqual(response.sliceSize, 0x00f4)
        XCTAssertEqual(response.mtu, 0x0014)
        XCTAssertEqual(response.protocolVersion, 0)
        XCTAssertEqual(response.deviceSupportType, 0)
    }

    // MARK: - DeviceStatus

    func testDeviceStatusRequestAskStatusTrue() {
        let tlv = DeviceStatusRequest(askStatus: true).buildRequestTLV()
        XCTAssertTrue(tlv.contains(0x01))
        XCTAssertFalse(tlv.contains(0x02))
    }

    func testDeviceStatusRequestAskStatusFalse() {
        let tlv = DeviceStatusRequest(askStatus: false).buildRequestTLV()
        XCTAssertFalse(tlv.contains(0x01))
        XCTAssertEqual(try tlv.byte(0x02), 0x00)
    }

    func testDeviceStatusResponseStatusPresent() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(1))
        XCTAssertEqual(try DeviceStatusResponse(tlv: tlv).status, 1)
    }

    func testDeviceStatusResponseStatusAbsentIsNil() throws {
        let tlv = HuaweiTLV()
        XCTAssertNil(try DeviceStatusResponse(tlv: tlv).status)
    }

    // MARK: - SecurityNegotiation

    func testSecurityNegotiationRequestPlainMode() {
        let tlv = SecurityNegotiationRequest(
            authMode: 0x01, deviceUUID: [0x01, 0x02], phoneModel: "iPhone", encryptMethod: 0
        ).buildRequestTLV()
        XCTAssertEqual(try tlv.byte(0x01), 0x01)
        XCTAssertFalse(tlv.contains(0x02))
        XCTAssertFalse(tlv.contains(0x06))
        XCTAssertFalse(tlv.contains(0x0d))
    }

    func testSecurityNegotiationRequestModeTwoAddsTagTwo() {
        let tlv = SecurityNegotiationRequest(
            authMode: 0x02, deviceUUID: [0x01], phoneModel: "iPhone", encryptMethod: 0
        ).buildRequestTLV()
        XCTAssertEqual(try! tlv.byte(0x02), 0x01)
    }

    func testSecurityNegotiationRequestModeFourAddsPhoneModel() {
        let tlv = SecurityNegotiationRequest(
            authMode: 0x04, deviceUUID: [0x01], phoneModel: "iPhone 17", encryptMethod: 0
        ).buildRequestTLV()
        XCTAssertTrue(tlv.contains(0x06))
        XCTAssertEqual(try tlv.string(0x07), "iPhone 17")
    }

    func testSecurityNegotiationRequestEncryptMethodOneAddsTagD() {
        let tlv = SecurityNegotiationRequest(
            authMode: 0x01, deviceUUID: [0x01], phoneModel: "", encryptMethod: 1
        ).buildRequestTLV()
        XCTAssertEqual(try tlv.byte(0x0d), 0x01)
    }

    func testSecurityNegotiationResponseTagOneValueOne() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x01))
        XCTAssertEqual(try SecurityNegotiationResponse(tlv: tlv).authType, 0x0186A0)
    }

    func testSecurityNegotiationResponseTagOneValueFourXorsTagTwo() throws {
        // tag 0x01 == 4 sets pw=4; tag 0x02 byte is then XORed with pw.
        let tlv = HuaweiTLV().put(0x01, UInt8(0x04)).put(0x02, UInt8(0x01))
        XCTAssertEqual(try SecurityNegotiationResponse(tlv: tlv).authType, 0x01 ^ 4)
    }

    func testSecurityNegotiationResponseTagTwoAloneNoXor() throws {
        let tlv = HuaweiTLV().put(0x02, UInt8(0x02))
        XCTAssertEqual(try SecurityNegotiationResponse(tlv: tlv).authType, 0x02)
    }

    func testSecurityNegotiationResponseTagSevenFOverridesEverything() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x01)).put(0x02, UInt8(0x02)).put(0x7F, UInt8(0x09))
        XCTAssertEqual(try SecurityNegotiationResponse(tlv: tlv).authType, 0x09)
    }

    func testSecurityNegotiationResponseDefaultsToMinusOne() throws {
        let tlv = HuaweiTLV()
        XCTAssertEqual(try SecurityNegotiationResponse(tlv: tlv).authType, -1)
    }

    // MARK: - PinCode

    func testPinCodeRequestTag() {
        XCTAssertTrue(PinCodeRequest().buildRequestTLV().contains(0x01))
    }

    func testPinCodeResponseDecryptsThroughHuaweiCrypto() throws {
        let pin: [UInt8] = [0x31, 0x32, 0x33, 0x34] // "1234"
        let iv = [UInt8](repeating: 0x07, count: 16)
        let sealed = try HuaweiCrypto.encrypt(useGCM: false, message: pin, key: HuaweiCrypto.digestSecretV2, iv: iv)
        let tlv = HuaweiTLV().put(0x01, sealed).put(0x02, iv)
        let crypto = HuaweiCrypto(authVersion: 2)
        let response = try PinCodeResponse(tlv: tlv, crypto: crypto, encryptMethod: 0)
        XCTAssertEqual(response.pinCode, pin)
    }

    // MARK: - Auth

    func testAuthRequestOmitsAuthAlgoWhenNil() {
        let tlv = AuthRequest(challenge: [0x01], nonce: [0x02], authAlgo: nil).buildRequestTLV()
        XCTAssertFalse(tlv.contains(0x03))
    }

    func testAuthRequestIncludesAuthAlgoWhenProvided() {
        let tlv = AuthRequest(challenge: [0x01], nonce: [0x02], authAlgo: 0x09).buildRequestTLV()
        XCTAssertEqual(try tlv.byte(0x03), 0x09)
    }

    func testAuthResponseParsesChallengeResponse() throws {
        let tlv = HuaweiTLV().put(0x01, [0xAA, 0xBB])
        XCTAssertEqual(try AuthResponse(tlv: tlv).challengeResponse, [0xAA, 0xBB])
    }

    // MARK: - BondParams

    func testBondParamsRequestShape() {
        let tlv = BondParamsRequest(clientSerial: [0x01, 0x02], mac: [0xAA]).buildRequestTLV()
        XCTAssertTrue(tlv.contains(0x01))
        XCTAssertEqual(try tlv.bytes(0x03), [0x01, 0x02])
        XCTAssertEqual(try tlv.byte(0x04), 0x02)
        XCTAssertTrue(tlv.contains(0x05))
        XCTAssertEqual(try tlv.bytes(0x07), [0xAA])
        XCTAssertTrue(tlv.contains(0x09))
    }

    func testBondParamsResponseParsing() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(1)).put(0x09, Int32(42))
        let response = try BondParamsResponse(tlv: tlv)
        XCTAssertEqual(response.status, 1)
        XCTAssertEqual(response.encryptionCounter, 42)
    }

    func testShouldSkipBondOnlyWhenNotHiChainLiteAndStatusIsOne() throws {
        let statusOne = try BondParamsResponse(tlv: HuaweiTLV().put(0x01, UInt8(1)).put(0x09, Int32(0)))
        XCTAssertTrue(statusOne.shouldSkipBond(authMode: 0x00))
        XCTAssertFalse(statusOne.shouldSkipBond(authMode: 0x02)) // HiChain-Lite never short-circuits here

        let statusZero = try BondParamsResponse(tlv: HuaweiTLV().put(0x01, UInt8(0)).put(0x09, Int32(0)))
        XCTAssertFalse(statusZero.shouldSkipBond(authMode: 0x00))
    }

    // MARK: - Bond

    func testBondRequestShape() {
        let tlv = BondRequest(clientSerial: [0x01], key: [0x02, 0x03], iv: [0x04]).buildRequestTLV()
        XCTAssertTrue(tlv.contains(0x01))
        XCTAssertEqual(try tlv.byte(0x03), 0x00)
        XCTAssertEqual(try tlv.bytes(0x05), [0x01])
        XCTAssertEqual(try tlv.bytes(0x06), [0x02, 0x03])
        XCTAssertEqual(try tlv.bytes(0x07), [0x04])
    }
}
