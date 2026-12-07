// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class DirectionP2PPacketsTests: XCTestCase {

    // MARK: - Service identity

    func testServiceIdentityConstants() {
        XCTAssertEqual(DirectionP2PService.module, "com.huawei.maps.app")
        XCTAssertEqual(DirectionP2PService.package, "com.huawei.ohos.maps.app")
        XCTAssertEqual(DirectionP2PService.localFingerprint, "DDAB0C1DB857B116AB1F7A41583F8B452A609CDBD9A2EF088F5592D6FADB5CFF")
        XCTAssertEqual(DirectionP2PService.pingPackage, DirectionP2PService.module, "overrides the base class's default ping identity")
    }

    func testPingAckCodeOverridesTheSharedDefault() {
        // The shared base class default (onPingPacket) is 0xcf;
        // Direction deliberately overrides it.
        XCTAssertEqual(DirectionP2PService.pingAckCode, 0xcd)
        XCTAssertNotEqual(DirectionP2PService.pingAckCode, 0xcf)
    }

    func testAcceptedPingResponseCodes() {
        let expected: Set<Int> = [0xca, 0xc9]
        XCTAssertEqual(DirectionP2PService.acceptedPingResponseCodes, expected)
    }

    // MARK: - Ack-code checks, including the confirmed bug

    func testStartAndEndNavigationAckIsPlainIntComparison() {
        XCTAssertTrue(DirectionP2PService.isStartOrEndNavigationAckSuccessful(0xcf))
        XCTAssertFalse(DirectionP2PService.isStartOrEndNavigationAckSuccessful(0x00))
        XCTAssertFalse(DirectionP2PService.isStartOrEndNavigationAckSuccessful(-49), "a real ack never arrives negative")
    }

    func testInstructionAckBugAlwaysRejectsARealAck() {
        // This is the confirmed upstream bug, transcribed exactly: a
        // genuine 0xcf (207) ack - which is how HuaweiTLV.getAsInteger
        // always parses a single unsigned response byte - never equals
        // the signed byte-cast value (-49) this check actually compares
        // against. So a real, successful ack is reported as a failure.
        XCTAssertFalse(DirectionP2PService.isInstructionAckSuccessful(0xcf))
        XCTAssertTrue(DirectionP2PService.isInstructionAckSuccessful(-49), "the only value this check accepts, which a real ack never is")
    }

    // MARK: - Outgoing literal commands

    func testOutgoingCommandsAreLiteralASCIIBytes() {
        XCTAssertEqual(String(bytes: DirectionP2PService.startNavigationCommand, encoding: .ascii), "start navigation")
        XCTAssertEqual(String(bytes: DirectionP2PService.endNavigationCommand, encoding: .ascii), "end navigation")
    }

    func testResendTimingConstants() {
        XCTAssertEqual(DirectionP2PService.resendIntervalMillis, 3_000)
        XCTAssertEqual(DirectionP2PService.resendCountBeforeAutoEnd, 10)
    }

    // MARK: - NavigationInstruction

    func testNavigationInstructionSerializesRoadNameAsOneElementArray() throws {
        let instruction = NavigationInstruction(distance: "250m", iconId: "turn_left", roadName: "Main Street")
        let data = Data(try instruction.serialize())
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]

        XCTAssertEqual(object["distance"] as? String, "250m")
        XCTAssertEqual(object["iconId"] as? String, "turn_left")
        XCTAssertEqual(object["roadName"] as? [String], ["Main Street"])
    }

    // MARK: - actionToIconId

    func testActionToIconIdMatchesEveryKnownAction() {
        XCTAssertEqual(actionToIconId(NavigationAction.continueStraight.rawValue), "straight")
        XCTAssertEqual(actionToIconId(NavigationAction.turnLeft.rawValue), "turn_left")
        XCTAssertEqual(actionToIconId(NavigationAction.turnLeftSlightly.rawValue), "turn_slight_left")
        XCTAssertEqual(actionToIconId(NavigationAction.turnLeftSharply.rawValue), "turn_sharp_left")
        XCTAssertEqual(actionToIconId(NavigationAction.turnRight.rawValue), "turn_right")
        XCTAssertEqual(actionToIconId(NavigationAction.turnRightSlightly.rawValue), "turn_slight_right")
        XCTAssertEqual(actionToIconId(NavigationAction.turnRightSharply.rawValue), "turn_sharp_right")
        XCTAssertEqual(actionToIconId(NavigationAction.keepLeft.rawValue), "fork_left_3")
        XCTAssertEqual(actionToIconId(NavigationAction.keepRight.rawValue), "fork_right_3")
        XCTAssertEqual(actionToIconId(NavigationAction.uturnLeft.rawValue), "uturn_left")
        XCTAssertEqual(actionToIconId(NavigationAction.uturnRight.rawValue), "uturn_right")
        XCTAssertEqual(actionToIconId(NavigationAction.offRoute.rawValue), "default")
        XCTAssertEqual(actionToIconId(NavigationAction.roundaboutRight.rawValue), "roundabout_right_5")
        XCTAssertEqual(actionToIconId(NavigationAction.roundaboutUTurn.rawValue), "roundabout_right_8")
        XCTAssertEqual(actionToIconId(NavigationAction.finish.rawValue), "end")
        XCTAssertEqual(actionToIconId(NavigationAction.merge.rawValue), "merge")
    }

    func testActionToIconIdRoundaboutLeftAndStraightBothMapToRightFamily() {
        // The confirmed upstream naming oddity: neither of these two
        // produces a "roundabout_left_*" icon id - there isn't one.
        XCTAssertEqual(actionToIconId(NavigationAction.roundaboutLeft.rawValue), "roundabout_right_4")
        XCTAssertEqual(actionToIconId(NavigationAction.roundaboutStraight.rawValue), "roundabout_right_1")
    }

    func testActionToIconIdFallsBackToUnknownForUnrecognizedValues() {
        XCTAssertEqual(actionToIconId(0), "unknown")
        XCTAssertEqual(actionToIconId(19), "unknown")
        XCTAssertEqual(actionToIconId(-1), "unknown")
    }
}
