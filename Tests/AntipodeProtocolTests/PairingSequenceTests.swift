import XCTest
@testable import AntipodeProtocol

final class PairingSequenceTests: XCTestCase {

    // MARK: - isAlreadyBonded

    func testBLEIsAlwaysTreatedAsNotYetBonded() {
        XCTAssertFalse(HuaweiPairingSequence.isAlreadyBonded(deviceStatus: 99, deviceType: .ble))
        XCTAssertFalse(HuaweiPairingSequence.isAlreadyBonded(deviceStatus: nil, deviceType: .ble))
    }

    func testNonBLEStatusValuesMinusOneZeroOneMeanNotYetBonded() {
        for status in [-1, 0, 1] {
            XCTAssertFalse(HuaweiPairingSequence.isAlreadyBonded(deviceStatus: status, deviceType: .br))
        }
        XCTAssertFalse(HuaweiPairingSequence.isAlreadyBonded(deviceStatus: nil, deviceType: .br))
    }

    func testNonBLEOtherStatusValuesMeanAlreadyBonded() {
        XCTAssertTrue(HuaweiPairingSequence.isAlreadyBonded(deviceStatus: 2, deviceType: .br))
        XCTAssertTrue(HuaweiPairingSequence.isAlreadyBonded(deviceStatus: 42, deviceType: .aw))
    }

    // MARK: - HuaweiAuthModeResolver

    func testIsHiChainLiteOnlyMatchesExactlyTwo() {
        XCTAssertTrue(HuaweiAuthModeResolver.isHiChainLite(authMode: 0x02))
        // Upstream's own comment claims 2||3||8, but the code only
        // checks == 0x02 — ported faithfully to match the code.
        XCTAssertFalse(HuaweiAuthModeResolver.isHiChainLite(authMode: 0x03))
        XCTAssertFalse(HuaweiAuthModeResolver.isHiChainLite(authMode: 0x08))
    }

    func testIsHiChainCoversOneThreeFourAndHiChainLite() {
        for authMode in [0x01, 0x02, 0x03, 0x04] {
            XCTAssertTrue(HuaweiAuthModeResolver.isHiChain(authMode: authMode))
        }
        XCTAssertFalse(HuaweiAuthModeResolver.isHiChain(authMode: 0x00))
    }

    func testNeedsSecurityNegotiationMatchesIsHiChain() {
        XCTAssertFalse(HuaweiAuthModeResolver.needsSecurityNegotiation(authMode: 0x00))
        XCTAssertTrue(HuaweiAuthModeResolver.needsSecurityNegotiation(authMode: 0x01))
    }

    func testIsHiChain3MatchesTheXorCheck() {
        XCTAssertTrue(HuaweiAuthModeResolver.isHiChain3(authType: 5))
        XCTAssertTrue(HuaweiAuthModeResolver.isHiChain3(authType: 6))
        XCTAssertFalse(HuaweiAuthModeResolver.isHiChain3(authType: 7))
        XCTAssertFalse(HuaweiAuthModeResolver.isHiChain3(authType: 1))
    }

    func testResolveHiChainVariant() {
        XCTAssertEqual(HuaweiAuthModeResolver.resolveHiChainVariant(authType: 0x0186A0), .hiChain)
        XCTAssertEqual(HuaweiAuthModeResolver.resolveHiChainVariant(authType: 5), .hiChain)
        XCTAssertEqual(HuaweiAuthModeResolver.resolveHiChainVariant(authType: 6), .hiChain)
        XCTAssertEqual(HuaweiAuthModeResolver.resolveHiChainVariant(authType: 0x01), .hiChainLite)
        XCTAssertEqual(HuaweiAuthModeResolver.resolveHiChainVariant(authType: 0x02), .hiChainLite)
        XCTAssertNil(HuaweiAuthModeResolver.resolveHiChainVariant(authType: 0x99))
    }

    // MARK: - Normal mode

    func testNormalModeIsAuthAloneForNonBLENonAW() {
        let steps = HuaweiPairingSequence.bondingSteps(
            authMode: .normal, deviceType: .br, firstConnection: true,
            existingPinCode: nil, authVersion: 0x01
        )
        XCTAssertEqual(steps, [.auth])
    }

    func testNormalModeAddsBondParamsAndBondForBLEAndAW() {
        for deviceType in [HuaweiDeviceType.ble, .aw] {
            let steps = HuaweiPairingSequence.bondingSteps(
                authMode: .normal, deviceType: deviceType, firstConnection: true,
                existingPinCode: nil, authVersion: 0x01
            )
            XCTAssertEqual(steps, [.auth, .bondParams, .bond])
        }
    }

    // MARK: - HiChain-Lite mode

    func testHiChainLitePrependsPincodeWhenNoPinAndNotAuthVersion2() {
        let steps = HuaweiPairingSequence.bondingSteps(
            authMode: .hiChainLite, deviceType: .br, firstConnection: true,
            existingPinCode: nil, authVersion: 0x01
        )
        XCTAssertEqual(steps, [.pinCodeRequest, .auth, .bondParams, .bond])
    }

    func testHiChainLiteSkipsPincodeWhenPinAlreadyKnown() {
        let steps = HuaweiPairingSequence.bondingSteps(
            authMode: .hiChainLite, deviceType: .br, firstConnection: true,
            existingPinCode: Data([0x01, 0x02]), authVersion: 0x01
        )
        XCTAssertEqual(steps, [.auth, .bondParams, .bond])
    }

    func testHiChainLiteSkipsPincodeWhenAuthVersionIsTwo() {
        let steps = HuaweiPairingSequence.bondingSteps(
            authMode: .hiChainLite, deviceType: .br, firstConnection: true,
            existingPinCode: nil, authVersion: 0x02
        )
        XCTAssertEqual(steps, [.auth, .bondParams, .bond])
    }

    // MARK: - HiChain (full) mode

    func testHiChainFirstConnectionRunsPinThenAuthCycleThenBindCycle() {
        let steps = HuaweiPairingSequence.bondingSteps(
            authMode: .hiChain, deviceType: .br, firstConnection: true,
            existingPinCode: nil, authVersion: 0x01
        )
        XCTAssertEqual(steps, [
            .pinCodeRequest,
            .hiChainExchange(operation: .auth, step: 1),
            .hiChainExchange(operation: .auth, step: 2),
            .hiChainExchange(operation: .auth, step: 3),
            .hiChainExchange(operation: .auth, step: 4),
            .hiChainExchange(operation: .bind, step: 1),
            .hiChainExchange(operation: .bind, step: 2),
            .hiChainExchange(operation: .bind, step: 3),
            .hiChainExchange(operation: .bind, step: 4),
        ])
    }

    func testHiChainReconnectRunsOnlyTheBindCycleWithNoPin() {
        let steps = HuaweiPairingSequence.bondingSteps(
            authMode: .hiChain, deviceType: .br, firstConnection: false,
            existingPinCode: Data([0x01]), authVersion: 0x01
        )
        XCTAssertEqual(steps, [
            .hiChainExchange(operation: .bind, step: 1),
            .hiChainExchange(operation: .bind, step: 2),
            .hiChainExchange(operation: .bind, step: 3),
            .hiChainExchange(operation: .bind, step: 4),
        ])
    }

    // MARK: - Full sequence assembly

    func testAlreadyBondedSkipsTheBondingBranchEntirely() {
        let steps = HuaweiPairingSequence.steps(
            alreadyBonded: true, authMode: .normal, deviceType: .br,
            firstConnection: false, existingPinCode: nil, authVersion: 0x01
        )
        XCTAssertFalse(steps.contains(.auth))
        XCTAssertFalse(steps.contains(.securityNegotiation))
        XCTAssertEqual(Array(steps.prefix(2)), [.linkParams, .deviceStatus])
        XCTAssertEqual(Array(steps.dropFirst(2)), HuaweiPairingSequence.postBondConfigurationQueue)
    }

    func testFreshPairingAppendsPostBondQueueAfterTheBondingBranch() {
        let steps = HuaweiPairingSequence.steps(
            alreadyBonded: false, authMode: .normal, deviceType: .br,
            firstConnection: true, existingPinCode: nil, authVersion: 0x01
        )
        let expectedBranch = HuaweiPairingSequence.bondingSteps(
            authMode: .normal, deviceType: .br, firstConnection: true,
            existingPinCode: nil, authVersion: 0x01
        )
        XCTAssertEqual(
            Array(steps.dropFirst(2).prefix(expectedBranch.count)),
            expectedBranch
        )
        XCTAssertEqual(
            Array(steps.suffix(HuaweiPairingSequence.postBondConfigurationQueue.count)),
            HuaweiPairingSequence.postBondConfigurationQueue
        )
    }

    // MARK: - Post-bond queue ordering

    func testCoreConfigurationQueueOrderMatchesInitializeDeviceConfigure() {
        XCTAssertEqual(
            HuaweiPairingSequence.coreConfigurationQueue,
            [.productInfo, .setTime, .batteryLevel, .supportedServices]
        )
    }

    func testSupportedServicesIsLastInCoreConfigurationQueue() {
        XCTAssertEqual(HuaweiPairingSequence.coreConfigurationQueue.last, .supportedServices)
    }

    func testPostBondConfigurationQueueIsCorePlusDynamic() {
        XCTAssertEqual(
            HuaweiPairingSequence.postBondConfigurationQueue,
            HuaweiPairingSequence.coreConfigurationQueue + HuaweiPairingSequence.dynamicServicesQueue
        )
    }

    func testFitnessGoalComesAfterFitnessThresholdsNotRightAfterUserInfo() {
        let queue = HuaweiPairingSequence.dynamicServicesQueue
        let userInfoIndex = try! XCTUnwrap(queue.firstIndex(of: .fitnessUserInfo))
        let thresholdsIndex = try! XCTUnwrap(queue.firstIndex(of: .fitnessThresholds))
        let goalIndex = try! XCTUnwrap(queue.firstIndex(of: .fitnessGoal))
        XCTAssertLessThan(userInfoIndex, thresholdsIndex)
        XCTAssertLessThan(thresholdsIndex, goalIndex)
    }

    func testDynamicServicesQueueEndsWithNotificationSettingsThenWearMessagePush() {
        XCTAssertEqual(
            Array(HuaweiPairingSequence.dynamicServicesQueue.suffix(2)),
            [.notificationSettings, .wearMessagePushSetting]
        )
    }

    func testExpandCapabilityIsNotInTheConfirmedQueues() {
        XCTAssertFalse(HuaweiPairingSequence.coreConfigurationQueue.contains(.expandCapability))
        XCTAssertFalse(HuaweiPairingSequence.dynamicServicesQueue.contains(.expandCapability))
    }

    // MARK: - confirmedWireIdentifier

    func testBondingStepsHaveTheirConfirmedWireIdentifiers() {
        XCTAssertEqual(HuaweiPairingStep.linkParams.confirmedWireIdentifier?.serviceId, 0x01)
        XCTAssertEqual(HuaweiPairingStep.linkParams.confirmedWireIdentifier?.commandId, 0x01)
        XCTAssertEqual(HuaweiPairingStep.deviceStatus.confirmedWireIdentifier?.commandId, 0x16)
        XCTAssertEqual(HuaweiPairingStep.securityNegotiation.confirmedWireIdentifier?.commandId, 0x33)
        XCTAssertEqual(HuaweiPairingStep.pinCodeRequest.confirmedWireIdentifier?.commandId, 0x2C)
        XCTAssertEqual(HuaweiPairingStep.auth.confirmedWireIdentifier?.commandId, 0x13)
        XCTAssertEqual(HuaweiPairingStep.bondParams.confirmedWireIdentifier?.commandId, 0x0F)
        XCTAssertEqual(HuaweiPairingStep.bond.confirmedWireIdentifier?.commandId, 0x0E)
    }

    func testCoreConfigurationStepsHaveTheirConfirmedWireIdentifiers() {
        XCTAssertEqual(HuaweiPairingStep.productInfo.confirmedWireIdentifier?.commandId, 0x07)
        XCTAssertEqual(HuaweiPairingStep.batteryLevel.confirmedWireIdentifier?.commandId, 0x08)
        XCTAssertEqual(HuaweiPairingStep.supportedServices.confirmedWireIdentifier?.commandId, 0x02)
        // All DeviceConfig (service 0x01), consistent with everything
        // else mapped on this branch.
        for step in [HuaweiPairingStep.productInfo, .batteryLevel, .supportedServices] {
            XCTAssertEqual(step.confirmedWireIdentifier?.serviceId, 0x01)
        }
    }

    func testDynamicServiceStepsOutsideDeviceConfigHaveTheirConfirmedWireIdentifiers() {
        // Tuples aren't Equatable, so compare each field rather than
        // the whole pair with XCTAssertEqual.
        func assertIdentifier(_ step: HuaweiPairingStep, _ serviceId: UInt8, _ commandId: UInt8, line: UInt = #line) {
            XCTAssertEqual(step.confirmedWireIdentifier?.serviceId, serviceId, line: line)
            XCTAssertEqual(step.confirmedWireIdentifier?.commandId, commandId, line: line)
        }

        assertIdentifier(.activateOnLift, 0x01, 0x09)
        assertIdentifier(.wearLocation, 0x01, 0x1A)
        assertIdentifier(.navigateOnRotate, 0x01, 0x1B)
        assertIdentifier(.notificationCapabilities, 0x02, 0x05)
        assertIdentifier(.notificationConstraints, 0x02, 0x02)
        assertIdentifier(.wearMessagePushSetting, 0x02, 0x08)
        assertIdentifier(.runPaceConfig, 0x07, 0x28)
        assertIdentifier(.expandCapability, 0x01, 0x37)
    }

    func testStepsWithNoSourcedIdentifierReturnNilRatherThanGuessing() {
        // Every one of these either has no confirmed numeric ID
        // anywhere in this project, or (hiChainExchange) genuinely has
        // no single id to report -- none should be guessed at.
        XCTAssertNil(HuaweiPairingStep.setTime.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.hiChainExchange(operation: .auth, step: 1).confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.acceptAgreements.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.activityType.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.wearStatus.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.connectStatus.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.doNotDisturbSettings.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.menstrualCapability.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.heartRateNotifyCapability.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.fitnessUserInfo.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.fitnessThresholds.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.fitnessGoal.confirmedWireIdentifier)
        XCTAssertNil(HuaweiPairingStep.notificationSettings.confirmedWireIdentifier)
    }
}
