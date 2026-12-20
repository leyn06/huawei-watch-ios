// Antipode — an independent iOS client for Huawei wearables
//
// Tests for `P2PDispatchSequence.swift`, verifying each pure function
// against `HuaweiP2PManager.java`'s own behavior: the sequence-counter
// wraparound, the scheme/path guard in `handleLink`, the TLV-tag-0x04
// dispatch in `handleWakeApp` (including the deliberate fidelity
// divergence on a malformed-buffer parse failure), and the
// confirmed-from-source `cmdId == .ping` (not `.data`) gate in
// `handlePacket`'s own routing decision.

import XCTest
@testable import AntipodeProtocol

final class P2PDispatchSequenceTests: XCTestCase {

    // MARK: - nextSequence

    func testNextSequenceIncrementsByOne() {
        var state = P2PDispatchState()
        state.sequence = 5
        let (next, sequence) = P2PDispatchSequence.nextSequence(state)
        XCTAssertEqual(sequence, 6)
        XCTAssertEqual(next.sequence, 6)
    }

    func testNextSequenceWrapsJustBeforeShortMaxValue() {
        // Upstream: (sequence + 1) % (Short.MAX_VALUE - 1), i.e. mod
        // 32766 -- confirmed this never lets sequence reach 32767
        // (Short.MAX_VALUE) itself.
        var state = P2PDispatchState()
        state.sequence = Int16(Int(Int16.max) - 2) // 32765
        let (next, sequence) = P2PDispatchSequence.nextSequence(state)
        XCTAssertEqual(sequence, 0)
        XCTAssertEqual(next.sequence, 0)
    }

    // MARK: - handleLink

    func testHandleLinkRejectsEmptyLink() {
        XCTAssertEqual(P2PDispatchSequence.handleLink(""), .unsupported)
    }

    func testHandleLinkRejectsUnrecognizedScheme() {
        XCTAssertEqual(
            P2PDispatchSequence.handleLink("https://example.com/router/device/screenshot"),
            .unsupported
        )
    }

    func testHandleLinkExtractsPathUnderRouterPrefix() {
        XCTAssertEqual(
            P2PDispatchSequence.handleLink("huaweischeme://healthapp/router/device/screenshot"),
            .wakeAppPath("/router/device/screenshot")
        )
    }

    func testHandleLinkExtractsPathUnderHomePrefix() {
        XCTAssertEqual(
            P2PDispatchSequence.handleLink("huaweischeme://healthapp/home/dashboard"),
            .wakeAppPath("/home/dashboard")
        )
    }

    func testHandleLinkStripsQueryString() {
        XCTAssertEqual(
            P2PDispatchSequence.handleLink("huaweischeme://healthapp/router/device/screenshot?from=watch"),
            .wakeAppPath("/router/device/screenshot")
        )
    }

    func testHandleLinkStripsFragment() {
        XCTAssertEqual(
            P2PDispatchSequence.handleLink("huaweischeme://healthapp/home/dashboard#top"),
            .wakeAppPath("/home/dashboard")
        )
    }

    // MARK: - afterWakeAppPathLookup

    func testAfterWakeAppPathLookupSucceedsWhenRegisteredAndWakeSucceeded() {
        XCTAssertEqual(
            P2PDispatchSequence.afterWakeAppPathLookup(isRegisteredPath: true, wakeSucceeded: true),
            .success
        )
    }

    func testAfterWakeAppPathLookupFailsWhenRegisteredButWakeFailed() {
        XCTAssertEqual(
            P2PDispatchSequence.afterWakeAppPathLookup(isRegisteredPath: true, wakeSucceeded: false),
            .unsupportedLink
        )
    }

    func testAfterWakeAppPathLookupShortCircuitsWhenPathNotRegistered() {
        // Upstream's `&&`: an unregistered path never consults
        // wakeSucceeded at all -- confirmed here by passing true and
        // still expecting failure.
        XCTAssertEqual(
            P2PDispatchSequence.afterWakeAppPathLookup(isRegisteredPath: false, wakeSucceeded: true),
            .unsupportedLink
        )
    }

    // MARK: - handleWakeApp

    func testHandleWakeAppReturnsNoResponseDataForNilRespData() {
        XCTAssertEqual(P2PDispatchSequence.handleWakeApp(respData: nil), .result(.noResponseData))
    }

    func testHandleWakeAppReturnsNoResponseDataForEmptyRespData() {
        XCTAssertEqual(P2PDispatchSequence.handleWakeApp(respData: []), .result(.noResponseData))
    }

    func testHandleWakeAppReturnsNoRecognizedTlvWhenTagMissing() {
        let respData = HuaweiTLV().put(0x09, "irrelevant").serialize()
        XCTAssertEqual(P2PDispatchSequence.handleWakeApp(respData: respData), .result(.noRecognizedTlv))
    }

    func testHandleWakeAppReturnsNoRecognizedTlvWhenLinkIsEmpty() {
        let respData = HuaweiTLV().put(0x04, "").serialize()
        XCTAssertEqual(P2PDispatchSequence.handleWakeApp(respData: respData), .result(.noRecognizedTlv))
    }

    func testHandleWakeAppReturnsNoRecognizedTlvOnMalformedBuffer() {
        // A deliberate fidelity divergence (documented in
        // P2PDispatchSequence.swift): upstream's own `tlv.parse(...)`
        // call is entirely unguarded and would propagate a runtime
        // exception here; this port has no such unchecked-exception
        // equivalent to propagate into, so a parse failure folds into
        // the same not-recognized result as a missing tag.
        let garbage: [UInt8] = [0xFF, 0xFF, 0xFF]
        XCTAssertEqual(P2PDispatchSequence.handleWakeApp(respData: garbage), .result(.noRecognizedTlv))
    }

    func testHandleWakeAppDispatchesUnsupportedLinkThroughHandleLink() {
        let respData = HuaweiTLV().put(0x04, "https://example.com/not-ours").serialize()
        XCTAssertEqual(P2PDispatchSequence.handleWakeApp(respData: respData), .result(.unsupportedLink))
    }

    func testHandleWakeAppDispatchesRecognizedWakeAppPath() {
        let respData = HuaweiTLV().put(0x04, "huaweischeme://healthapp/router/device/screenshot").serialize()
        XCTAssertEqual(
            P2PDispatchSequence.handleWakeApp(respData: respData),
            .wakeAppPath("/router/device/screenshot")
        )
    }

    // MARK: - handlePacket

    func testHandlePacketRecognizesWakeAppRequestOnPingCommand() {
        XCTAssertEqual(
            P2PDispatchSequence.handlePacket(
                cmdId: P2PCommandId.ping.rawValue,
                srcPackage: "com.huawei.health",
                dstPackage: "com.app.wakeapp.screenshot"
            ),
            .wakeAppRequest
        )
    }

    func testHandlePacketRoutesToServiceWhenDstPackageDoesNotMatchWakeapp() {
        XCTAssertEqual(
            P2PDispatchSequence.handlePacket(
                cmdId: P2PCommandId.ping.rawValue,
                srcPackage: "com.huawei.health",
                dstPackage: "com.app.other"
            ),
            .routeToService(srcPackage: "com.huawei.health")
        )
    }

    func testHandlePacketRoutesToServiceWhenDstPackageHasTooFewSegments() {
        // "com.wakeapp" only has two dot-separated segments, so
        // split[2] is out of bounds -- confirmed upstream's own
        // `split.length > 2` guard exists for exactly this.
        XCTAssertEqual(
            P2PDispatchSequence.handlePacket(
                cmdId: P2PCommandId.ping.rawValue,
                srcPackage: "com.huawei.health",
                dstPackage: "com.wakeapp"
            ),
            .routeToService(srcPackage: "com.huawei.health")
        )
    }

    func testHandlePacketNeverTreatsDataCommandAsWakeAppRequest() {
        // Confirmed directly from source: the wake-app check is gated
        // on cmdId == .ping specifically, not .data, even though a
        // "wakeapp" dstPackage might suggest a data message.
        XCTAssertEqual(
            P2PDispatchSequence.handlePacket(
                cmdId: P2PCommandId.data.rawValue,
                srcPackage: "com.huawei.health",
                dstPackage: "com.app.wakeapp.screenshot"
            ),
            .routeToService(srcPackage: "com.huawei.health")
        )
    }
}
