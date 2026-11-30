import XCTest
@testable import AntipodeProtocol

final class PairingSequenceTests: XCTestCase {
    func testFreshHiChainPairingStartsWithLinkParamsAndDeviceStatus() {
        let steps = HuaweiPairingSequence.steps(
            alreadyBonded: false,
            mode: .hiChain(requiresPinConfirmation: false)
        )
        XCTAssertEqual(Array(steps.prefix(2)), [.linkParams, .deviceStatus])
    }

    func testHiChainBranchHasFourExchangeStepsInOrder() {
        let steps = HuaweiPairingSequence.bondingSteps(mode: .hiChain(requiresPinConfirmation: false))
        XCTAssertEqual(steps, [
            .securityNegotiation,
            .hiChainExchange(step: 1),
            .hiChainExchange(step: 2),
            .hiChainExchange(step: 3),
            .hiChainExchange(step: 4),
        ])
    }

    func testHiChainBranchAppendsPinConfirmationOnlyWhenRequired() {
        let withPin = HuaweiPairingSequence.bondingSteps(mode: .hiChain(requiresPinConfirmation: true))
        XCTAssertEqual(withPin.last, .pinCodeConfirmation)
        XCTAssertEqual(withPin.count, 6)

        let withoutPin = HuaweiPairingSequence.bondingSteps(mode: .hiChain(requiresPinConfirmation: false))
        XCTAssertFalse(withoutPin.contains(.pinCodeConfirmation))
        XCTAssertEqual(withoutPin.count, 5)
    }

    func testSimpleBranchIsAuthBondParamsBond() {
        let steps = HuaweiPairingSequence.bondingSteps(mode: .simple)
        XCTAssertEqual(steps, [.auth, .bondParams, .bond])
    }

    func testAlreadyBondedSkipsTheBondingBranchEntirely() {
        let steps = HuaweiPairingSequence.steps(alreadyBonded: true, mode: .simple)
        XCTAssertFalse(steps.contains(.auth))
        XCTAssertFalse(steps.contains(.securityNegotiation))
        XCTAssertEqual(Array(steps.prefix(2)), [.linkParams, .deviceStatus])
        XCTAssertEqual(Array(steps.dropFirst(2)), HuaweiPairingSequence.postBondConfigurationQueue)
    }

    func testFreshPairingAppendsPostBondQueueAfterTheBondingBranch() {
        let steps = HuaweiPairingSequence.steps(alreadyBonded: false, mode: .simple)
        let expectedBranch = HuaweiPairingSequence.bondingSteps(mode: .simple)
        XCTAssertEqual(
            Array(steps.dropFirst(2).prefix(expectedBranch.count)),
            expectedBranch
        )
        XCTAssertEqual(
            Array(steps.suffix(HuaweiPairingSequence.postBondConfigurationQueue.count)),
            HuaweiPairingSequence.postBondConfigurationQueue
        )
    }

    func testSupportedServicesIsLastInItsLeadingSubgroup() throws {
        let queue = HuaweiPairingSequence.postBondConfigurationQueue
        let leadingSubgroup: [HuaweiPairingStep] = [.batteryLevel, .productInfo, .setTime, .supportedServices]
        XCTAssertEqual(Array(queue.prefix(leadingSubgroup.count)), leadingSubgroup)

        let supportedServicesIndex = try XCTUnwrap(queue.firstIndex(of: .supportedServices))
        XCTAssertEqual(supportedServicesIndex, leadingSubgroup.count - 1)
    }

    func testPostBondConfigurationQueueEndsWithNotificationSettingsThenWearMessagePush() {
        XCTAssertEqual(
            Array(HuaweiPairingSequence.postBondConfigurationQueue.suffix(2)),
            [.notificationSettings, .wearMessagePushSetting]
        )
    }
}
