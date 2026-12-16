import Foundation
import XCTest
@testable import AntipodeProtocol

final class HiChainPacketsTests: XCTestCase {

    private let context = HiChainContext(
        operation: .auth, requestId: 0x0102_0304_0506_0708,
        selfAuthId: Array("phone-id".utf8), groupId: "group-id")

    private var bindContext: HiChainContext {
        var c = context
        c.operation = .bind
        return c
    }

    // MARK: - operationCode / messageId

    func testHiChainOperationCode() {
        XCTAssertEqual(HuaweiHiChainOperation.auth.hiChainOperationCode, 0x01)
        XCTAssertEqual(HuaweiHiChainOperation.bind.hiChainOperationCode, 0x02)
    }

    func testMessageIdTable() {
        // The table documented on `hiChainMessageId` itself.
        XCTAssertEqual(hiChainMessageId(step: 1, operation: .auth), 1)
        XCTAssertEqual(hiChainMessageId(step: 1, operation: .bind), 0x11)
        XCTAssertEqual(hiChainMessageId(step: 2, operation: .auth), 2)
        XCTAssertEqual(hiChainMessageId(step: 2, operation: .bind), 0x12)
        XCTAssertEqual(hiChainMessageId(step: 3, operation: .auth), 3)
        XCTAssertEqual(hiChainMessageId(step: 4, operation: .auth), 4)
        // The quirk: .bind's own step 4 carries messageId 3 (OR 0x10 = 0x13),
        // not 4 (which would OR to 0x14) — see the doc comment for why.
        XCTAssertEqual(hiChainMessageId(step: 4, operation: .bind), 0x13)
        XCTAssertNotEqual(hiChainMessageId(step: 4, operation: .bind), 0x14)
    }

    // MARK: - Step 1 request

    func testStepOneRequestAuthShape() throws {
        let randSelf: [UInt8] = [0xAA, 0xBB]
        let seed: [UInt8] = [0x01, 0x02, 0x03]
        let tlv = try HiChainStepOneRequest(context: context, randSelf: randSelf, seed: seed).buildRequestTLV()

        XCTAssertEqual(try tlv.byte(0x02), 0x01)
        XCTAssertEqual(try tlv.int64(0x03), context.requestId)

        let (value, payload) = try decodeValueAndPayload(tlv)
        XCTAssertEqual(value["message"] as? Int, 1)
        XCTAssertEqual(value["authForm"] as? Int, 0)
        XCTAssertEqual(value["groupAndModuleVersion"] as? String, "2.0.1")
        XCTAssertEqual(value["requestId"] as? String, String(context.requestId))
        XCTAssertEqual(value["groupId"] as? String, "group-id")
        XCTAssertEqual(value["groupName"] as? String, "health_group_name")
        XCTAssertEqual(value["groupOp"] as? Int, 2)
        XCTAssertEqual(value["groupType"] as? Int, 256)
        XCTAssertEqual(value["peerDeviceId"] as? String, "phone-id")
        XCTAssertEqual(value["connDeviceId"] as? String, "phone-id")
        XCTAssertEqual(value["appId"] as? String, "com.huawei.health")
        XCTAssertEqual(value["ownerName"] as? String, "")
        XCTAssertNil(value["isDeviceLevel"], "auth cycle's step 1 never sets isDeviceLevel")

        XCTAssertEqual(payload["isoSalt"] as? String, HuaweiCrypto.hexdump(randSelf))
        XCTAssertEqual(payload["peerAuthId"] as? String, HuaweiCrypto.hexdump(context.selfAuthId))
        XCTAssertEqual(payload["operationCode"] as? Int, 1)
        XCTAssertEqual(payload["seed"] as? String, HuaweiCrypto.hexdump(seed))
        XCTAssertEqual(payload["peerUserType"] as? Int, 0)
        XCTAssertNil(payload["pkgName"])
        let version = payload["version"] as? [String: Any]
        XCTAssertEqual(version?["minVersion"] as? String, "1.0.0")
        XCTAssertEqual(version?["currentVersion"] as? String, "2.0.16")
    }

    func testStepOneRequestBindShapeAddsDeviceLevelAndPkgFields() throws {
        let tlv = try HiChainStepOneRequest(context: bindContext, randSelf: [0x01], seed: [0x02]).buildRequestTLV()
        XCTAssertEqual(try tlv.byte(0x02), 0x02)

        let (value, payload) = try decodeValueAndPayload(tlv)
        XCTAssertEqual(value["message"] as? Int, 0x11)
        XCTAssertEqual(value["isDeviceLevel"] as? Bool, false)
        XCTAssertNil(value["requestId"], "bind cycle's step 1 never sets the .auth-only group-bootstrapping fields")

        XCTAssertEqual(payload["pkgName"] as? String, "com.huawei.devicegroupmanage")
        XCTAssertEqual(payload["serviceType"] as? String, "group-id")
        XCTAssertEqual(payload["keyLength"] as? Int, 0x20)
    }

    // MARK: - Step 2 request

    func testStepTwoRequestShape() throws {
        let selfToken: [UInt8] = [0xDE, 0xAD]
        let tlv = try HiChainStepTwoRequest(context: context, selfToken: selfToken).buildRequestTLV()
        let (value, payload) = try decodeValueAndPayload(tlv)
        XCTAssertEqual(value["message"] as? Int, 2)
        XCTAssertEqual(payload["peerAuthId"] as? String, HuaweiCrypto.hexdump(context.selfAuthId))
        XCTAssertEqual(payload["token"] as? String, HuaweiCrypto.hexdump(selfToken))

        let bindTLV = try HiChainStepTwoRequest(context: bindContext, selfToken: selfToken).buildRequestTLV()
        let (bindValue, _) = try decodeValueAndPayload(bindTLV)
        XCTAssertEqual(bindValue["message"] as? Int, 0x12)
        XCTAssertEqual(bindValue["isDeviceLevel"] as? Bool, false)
    }

    // MARK: - Step 3 request

    func testStepThreeRequestShape() throws {
        let nonce: [UInt8] = [0x01, 0x02, 0x03]
        let encData: [UInt8] = [0xFF, 0xEE]
        let tlv = try HiChainStepThreeRequest(context: context, nonce: nonce, encData: encData).buildRequestTLV()
        let (value, payload) = try decodeValueAndPayload(tlv)
        XCTAssertEqual(value["message"] as? Int, 3)
        XCTAssertNil(value["isDeviceLevel"], "step 3 never sets isDeviceLevel, unlike steps 1-2")
        XCTAssertEqual(payload["nonce"] as? String, HuaweiCrypto.hexdump(nonce))
        XCTAssertEqual(payload["encData"] as? String, HuaweiCrypto.hexdump(encData))
    }

    // MARK: - Step 4 request

    func testStepFourRequestAuthMessageIdIsFour() throws {
        let tlv = try HiChainStepFourRequest(context: context, nonce: [0x01], encResult: [0x02]).buildRequestTLV()
        let (value, payload) = try decodeValueAndPayload(tlv)
        XCTAssertEqual(value["message"] as? Int, 4)
        XCTAssertEqual(payload["operationCode"] as? Int, 1)
    }

    func testStepFourRequestBindMessageIdIsThreeOrTheQuirk() throws {
        // The quirk, exercised end-to-end through the request builder itself
        // (not just the standalone hiChainMessageId function above).
        let tlv = try HiChainStepFourRequest(context: bindContext, nonce: [0x01], encResult: [0x02]).buildRequestTLV()
        let (value, payload) = try decodeValueAndPayload(tlv)
        XCTAssertEqual(value["message"] as? Int, 0x13)
        XCTAssertEqual(payload["operationCode"] as? Int, 2)
    }

    // MARK: - Response: step 1-4 dispatch

    func testResponseParsesStepOne() throws {
        let json = #"{"payload":{"isoSalt":"AABB","peerAuthId":"CC","peerUserType":3,"token":"010203"}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        let response = try HiChainResponse(tlv: tlv)
        XCTAssertEqual(response.errorCode, 0)
        guard case .step1(let data) = response.data else {
            return XCTFail("expected .step1")
        }
        XCTAssertEqual(data.isoSalt, [0xAA, 0xBB])
        XCTAssertEqual(data.peerAuthId, [0xCC])
        XCTAssertEqual(data.peerUserType, 3)
        XCTAssertEqual(data.token, [0x01, 0x02, 0x03])
    }

    func testResponseParsesStepTwo() throws {
        let json = #"{"payload":{"returnCodeMac":"DEADBEEF"}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        let response = try HiChainResponse(tlv: tlv)
        guard case .step2(let data) = response.data else {
            return XCTFail("expected .step2")
        }
        XCTAssertEqual(data.returnCodeMac, [0xDE, 0xAD, 0xBE, 0xEF])
    }

    func testResponseParsesStepThree() throws {
        let json = #"{"payload":{"nonce":"010203040506070809","encAuthToken":"FF00"}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        let response = try HiChainResponse(tlv: tlv)
        guard case .step3(let data) = response.data else {
            return XCTFail("expected .step3")
        }
        XCTAssertEqual(data.nonce, [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09])
        XCTAssertEqual(data.encAuthToken, [0xFF, 0x00])
    }

    func testResponseParsesStepFourAsRawString() throws {
        let tlv = HuaweiTLV().put(0x04, UInt8(0x01)).put(0x01, "opaque-step-4-payload")
        let response = try HiChainResponse(tlv: tlv)
        XCTAssertEqual(response.errorCode, 0)
        guard case .step4(let data) = response.data else {
            return XCTFail("expected .step4")
        }
        XCTAssertEqual(data.data, "opaque-step-4-payload")
    }

    func testResponseCapturesErrorCodeAlongsideStepData() throws {
        let json = #"{"payload":{"isoSalt":"AA","peerAuthId":"BB","peerUserType":0,"token":"CC","errorCode":5}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        let response = try HiChainResponse(tlv: tlv)
        XCTAssertEqual(response.errorCode, 5)
    }

    func testResponseThrowsMalformedPayloadWhenPayloadKeyMissing() {
        let json = #"{"notPayload":{}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        XCTAssertThrowsError(try HiChainResponse(tlv: tlv)) { error in
            XCTAssertEqual(error as? HiChainResponseError, .malformedPayload)
        }
    }

    func testResponseThrowsUnrecognizedStepWhenNoKnownKeyPresent() {
        let json = #"{"payload":{"somethingElse":"X"}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        XCTAssertThrowsError(try HiChainResponse(tlv: tlv)) { error in
            XCTAssertEqual(error as? HiChainResponseError, .unrecognizedStep)
        }
    }

    func testResponseThrowsInvalidHexFieldForOddLengthHex() {
        let json = #"{"payload":{"isoSalt":"A","peerAuthId":"BB","peerUserType":0,"token":"CC"}}"#
        let tlv = HuaweiTLV().put(0x04, UInt8(0)).put(0x01, json)
        XCTAssertThrowsError(try HiChainResponse(tlv: tlv)) { error in
            XCTAssertEqual(error as? HiChainResponseError, .invalidHexField("A"))
        }
    }

    // MARK: - hiChainHexDecode

    func testHexDecodeRoundTrip() throws {
        let bytes: [UInt8] = [0x00, 0x7F, 0xFF, 0x10]
        XCTAssertEqual(try hiChainHexDecode(HuaweiCrypto.hexdump(bytes)), bytes)
        XCTAssertEqual(try hiChainHexDecode("deadbeef"), [0xDE, 0xAD, 0xBE, 0xEF], "lowercase hex must decode too")
    }

    func testHexDecodeThrowsOnOddLength() {
        XCTAssertThrowsError(try hiChainHexDecode("ABC")) { error in
            XCTAssertEqual(error as? HiChainResponseError, .invalidHexField("ABC"))
        }
    }

    func testHexDecodeThrowsOnNonHexCharacter() {
        XCTAssertThrowsError(try hiChainHexDecode("ZZ")) { error in
            XCTAssertEqual(error as? HiChainResponseError, .invalidHexField("ZZ"))
        }
    }

    // MARK: - Helpers

    private func decodeValueAndPayload(_ tlv: HuaweiTLV) throws -> ([String: Any], [String: Any]) {
        let json = try tlv.string(0x01)
        let value = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let payload = try XCTUnwrap(value["payload"] as? [String: Any])
        return (value, payload)
    }
}
