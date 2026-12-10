// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// The hex vectors asserted against below were computed independently
// with a small Python TLV encoder, not built from the same
// `HuaweiTLV.put(...)` calls under test. No upstream JUnit test file
// exists for Notifications.java.

import XCTest
@testable import AntipodeProtocol

final class NotificationsPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(NotificationsService.id, 0x02)
        XCTAssertEqual(NotificationsService.defaultConstraints.count, 22)
        XCTAssertEqual(NotificationActionRequest.commandId, 0x01)
        XCTAssertEqual(NotificationConstraintsRequest.commandId, 0x02)
        XCTAssertEqual(NotificationStateRequest.commandId, 0x04)
        XCTAssertEqual(NotificationCapabilitiesRequest.commandId, 0x05)
        XCTAssertEqual(NotificationRemoveActionRequest.commandId, 0x06)
        XCTAssertEqual(WearMessagePushRequest.commandId, 0x08)
    }

    // MARK: - NotificationActionRequest

    func testNotificationActionRequestMinimal() {
        let hex = NotificationActionRequest.payload(
            msgId: 0x1234,
            notificationType: .sms,
            content: [],
            sourceAppId: nil
        ).map { String(format: "%02x", $0) }.joined()
        // No content -> bare tag 0x04 instead of a 0x84 text container.
        XCTAssertEqual(hex, "010212340201020301010400")
    }

    func testNotificationActionRequestWithTextAndSourceAppId() {
        let hex = NotificationActionRequest.payload(
            msgId: 0x1234,
            notificationType: .sms,
            content: [NotificationTextElement(textType: .text, encoding: 0, value: "Hello")],
            sourceAppId: "com.app"
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0102123402010203010184118c0f8d0d0e01010f0100100548656c6c6f1107636f6d2e617070")
    }

    func testNotificationActionRequestEmptyTextValueOmitsTag0x10() {
        // Upstream: `if(el.value != null && !el.value.isEmpty())` --
        // an empty string behaves the same as no value at all.
        let payload = NotificationActionRequest.payload(
            msgId: 0,
            notificationType: .sms,
            content: [NotificationTextElement(textType: .text, encoding: 0, value: "")],
            sourceAppId: nil
        )
        let hex = payload.map { String(format: "%02x", $0) }.joined()
        XCTAssertFalse(hex.contains("100548656c6c6f")) // no "Hello"-style 0x10 tag
        // 0x84 -> 0x8c -> 0x8d(0x0e,0x0f only, no 0x10) nesting, with no text value tag.
        XCTAssertTrue(hex.contains("840a8c088d060e01010f0100"))
    }

    func testNotificationActionRequestFullAdditionalParams() {
        var params = NotificationAdditionalParams()
        params.category = "cat"
        params.supportsReply = true
        params.replyKey = "key"
        params.supportsReplyActions = true
        params.subscriptionId = 1
        params.address = "123"
        params.supportsTimestamp = true
        params.supportsRepeatedNotify = true
        params.notificationKey = "nk"
        params.notificationId = 42
        params.channelId = "ch"
        params.voipType = 5
        params.when = 123_456_789
        params.pictureName = "pic.png"

        let hex = NotificationActionRequest.payload(
            msgId: 0x1234,
            notificationType: .sms,
            content: [],
            sourceAppId: nil,
            additionalParams: params,
            currentEpochSeconds: 1000
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(
            hex,
            "010212340201020301010400120363617418036b657914010117033132331504000003e819026e6b1a040000002a1b026368290105320800000000075bcd1534077069632e706e67"
        )
    }

    func testNotificationActionRequestReplyActionsIgnoredForNonSMS() {
        // Upstream: `addParams.supportsReplyActions && notificationType
        // == NotificationType.sms` -- both conditions required.
        var params = NotificationAdditionalParams()
        params.supportsReplyActions = true
        params.subscriptionId = 1
        params.address = "123"
        let hex = NotificationActionRequest.payload(
            msgId: 0,
            notificationType: .call,
            content: [],
            sourceAppId: nil,
            additionalParams: params
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertFalse(hex.contains("1401")) // tag 0x14 never emitted
        XCTAssertFalse(hex.contains("17033132")) // tag 0x17 never emitted
    }

    func testNotificationActionRequestSourceAppIdTruncatesAt127Utf16Units() {
        let longId = String(repeating: "a", count: 200)
        let hex = NotificationActionRequest.payload(
            msgId: 0,
            notificationType: .sms,
            content: [],
            sourceAppId: longId
        ).map { String(format: "%02x", $0) }.joined()
        // tag 0x11, length 127 (0x7f), followed by 127 "a" bytes (0x61).
        XCTAssertTrue(hex.hasSuffix("117f" + String(repeating: "61", count: 127)))
    }

    // MARK: - NotificationConstraints

    func testNotificationConstraintsRequestPayload() {
        let hex = NotificationConstraintsRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    func testNotificationConstraintsResponseContentFormatCase() throws {
        let subContainer = HuaweiTLV().put(0x12, UInt8(0x01)).put(0x14, [0x00, 0x0F])
        let container = HuaweiTLV().put(0x91, object: subContainer)
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object: container)))

        let result = try NotificationConstraintsResponse.parse(tlv)
        // contentFormat is hardcoded to 0x0002 regardless of what tag
        // 0x13 would have said (it's never even read for this case).
        XCTAssertEqual(result[NotificationConstraintsOffset.contentFormat], 0x00)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentFormat + 1], 0x02)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentLength], 0x00)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentLength + 1], 0x0F)
        // Untouched region stays zero.
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesSupport], 0x00)
    }

    func testNotificationConstraintsResponseYellowPagesOneByteFallback() throws {
        // A 1-byte format value exercises `putByteBuffer`'s fallback
        // branch: high byte forced to 0x00, low byte is the value's
        // *first* (and only) byte.
        let subContainer = HuaweiTLV().put(0x12, UInt8(0x05)).put(0x13, [0x01]).put(0x14, [0x00, 0x1E])
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object:
                    HuaweiTLV().put(0x91, object: subContainer))))

        let result = try NotificationConstraintsResponse.parse(tlv)
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesSupport], 0x00)
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesSupport + 1], 0x01)
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesFormat], 0x00)
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesFormat + 1], 0x01)
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesLength], 0x00)
        XCTAssertEqual(result[NotificationConstraintsOffset.yellowPagesLength + 1], 0x1E)
    }

    func testNotificationConstraintsResponseFourByteZeroHighBranch() throws {
        let subContainer = HuaweiTLV().put(0x12, UInt8(0x06)).put(0x13, [0x00, 0x00, 0x00, 0x02]).put(0x14, [0x00, 0x1E])
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object:
                    HuaweiTLV().put(0x91, object: subContainer))))

        let result = try NotificationConstraintsResponse.parse(tlv)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentSignSupport + 1], 0x01)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentSignFormat], 0x00)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentSignFormat + 1], 0x02)
    }

    func testNotificationConstraintsResponseFourByteNonZeroHighThrows() {
        let subContainer = HuaweiTLV().put(0x12, UInt8(0x05)).put(0x13, [0x00, 0x01, 0x00, 0x02]).put(0x14, [0x00, 0x1E])
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object:
                    HuaweiTLV().put(0x91, object: subContainer))))

        XCTAssertThrowsError(try NotificationConstraintsResponse.parse(tlv)) { error in
            XCTAssertTrue(error is NotificationConstraintsOverflowError)
        }
    }

    func testNotificationConstraintsResponseEmptyValueThrows() {
        let subContainer = HuaweiTLV().put(0x12, UInt8(0x05)).put(0x13, []).put(0x14, [0x00, 0x1E])
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object:
                    HuaweiTLV().put(0x91, object: subContainer))))

        XCTAssertThrowsError(try NotificationConstraintsResponse.parse(tlv)) { error in
            XCTAssertTrue(error is NotificationConstraintsEmptyValueError)
        }
    }

    func testNotificationConstraintsResponseUnrecognizedKindIgnoredSilently() throws {
        let subContainer = HuaweiTLV().put(0x12, UInt8(0x99))
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object:
                    HuaweiTLV().put(0x91, object: subContainer))))

        let result = try NotificationConstraintsResponse.parse(tlv)
        XCTAssertEqual(result, [UInt8](repeating: 0, count: 22))
    }

    func testNotificationConstraintsResponseTwoEntriesWriteDisjointRegions() throws {
        let sub1 = HuaweiTLV().put(0x12, UInt8(0x01)).put(0x14, [0x00, 0x0F])
        let sub2 = HuaweiTLV().put(0x12, UInt8(0x07)).put(0x13, [0x02]).put(0x14, [0x00, 0x1E])
        let container = HuaweiTLV().put(0x91, object: sub1).put(0x91, object: sub2)
        let tlv = HuaweiTLV().put(0x81, object:
            HuaweiTLV().put(0x82, object:
                HuaweiTLV().put(0x90, object: container)))

        let result = try NotificationConstraintsResponse.parse(tlv)
        XCTAssertEqual(result[NotificationConstraintsOffset.contentLength + 1], 0x0F)
        XCTAssertEqual(result[NotificationConstraintsOffset.incomingNumberSupport + 1], 0x01)
        XCTAssertEqual(result[NotificationConstraintsOffset.incomingNumberFormat + 1], 0x02)
        XCTAssertEqual(result[NotificationConstraintsOffset.incomingNumberLength + 1], 0x1E)
    }

    func testNotificationConstraintsResponseThrowsOnMissingContainer() {
        XCTAssertThrowsError(try NotificationConstraintsResponse.parse(HuaweiTLV()))
    }

    // MARK: - NotificationStateRequest

    func testNotificationStateRequestPayload() {
        let hex = NotificationStateRequest.payload(status: true).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "8106020101030101")
    }

    // MARK: - NotificationCapabilities

    func testNotificationCapabilitiesRequestPayload() {
        let hex = NotificationCapabilitiesRequest.payload().map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "0100")
    }

    func testNotificationCapabilitiesResponseDefaultsWhenTag01Absent() throws {
        let value = try NotificationCapabilitiesResponse.parse(HuaweiTLV())
        XCTAssertEqual(value, 0)
    }

    func testNotificationCapabilitiesResponsePresent() throws {
        let tlv = HuaweiTLV().put(0x01, UInt8(0x07))
        let value = try NotificationCapabilitiesResponse.parse(tlv)
        XCTAssertEqual(value, 7)
    }

    // MARK: - NotificationRemoveAction

    func testNotificationRemoveActionRequestWithCategory() {
        let hex = NotificationRemoveActionRequest.payload(
            msgType: 1,
            sourceAppId: "app",
            notificationKey: "key",
            notificationId: 42,
            notificationChannelId: "ch",
            notificationCategory: "cat"
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101020361707003036b657904040000002a050263680603636174")
    }

    func testNotificationRemoveActionRequestWithoutCategory() {
        let hex = NotificationRemoveActionRequest.payload(
            msgType: 1,
            sourceAppId: "app",
            notificationKey: "key",
            notificationId: 42,
            notificationChannelId: "ch"
        ).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(hex, "010101020361707003036b657904040000002a05026368")
    }

    // MARK: - WearMessagePushRequest

    func testWearMessagePushRequestInvertsStatus() {
        let onHex = WearMessagePushRequest.payload(status: true).map { String(format: "%02x", $0) }.joined()
        let offHex = WearMessagePushRequest.payload(status: false).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(onHex, "010100")
        XCTAssertEqual(offHex, "010101")
    }
}
