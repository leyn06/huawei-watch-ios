import XCTest
@testable import AntipodeProtocol

final class FitnessConfigurationTests: XCTestCase {

    // MARK: - HuaweiUserInfo

    func testMinimalUserInfoOnlySendsHeightWeightAgeAndCoefficients() throws {
        let info = HuaweiUserInfo(heightCm: 180, weightKg: 70, age: 30)
        let parsed = try HuaweiTLV().parse(info.buildRequestTLV().serialize())

        XCTAssertEqual(try parsed.byte(0x01), 180)
        XCTAssertEqual(try parsed.byte(0x02), 70)
        XCTAssertEqual(try parsed.byte(0x03), 30)
        XCTAssertFalse(parsed.contains(0x04), "no birthday was given, so tag 0x04 must be absent")
        XCTAssertFalse(parsed.contains(0x05), "no gender was given, so tag 0x05 must be absent")
        // 0.42 * 180 = 75.6 -> rounds to 76 ; 0.83 * 180 = 149.4 -> rounds to 149
        XCTAssertEqual(try parsed.byte(0x06), 76)
        XCTAssertEqual(try parsed.byte(0x07), 149)
        XCTAssertFalse(parsed.contains(0x08))
        XCTAssertFalse(parsed.contains(0x09))
        XCTAssertFalse(parsed.contains(0x0b))
    }

    func testZeroOrNegativeHeightAndWeightFallBackToDefaults() throws {
        let info = HuaweiUserInfo(heightCm: 0, weightKg: -5, age: 30)
        let parsed = try HuaweiTLV().parse(info.buildRequestTLV().serialize())

        XCTAssertEqual(try parsed.byte(0x01), UInt8(HuaweiUserInfo.defaultHeightCm))
        XCTAssertEqual(try parsed.byte(0x02), UInt8(HuaweiUserInfo.defaultWeightKg))
    }

    func testBirthdayIsPackedAsYearMonthDayIntoASingleBigEndianInt32() throws {
        let info = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, birthday: (year: 1998, month: 4, day: 17))
        let parsed = try HuaweiTLV().parse(info.buildRequestTLV().serialize())

        let encoded = try parsed.int32(0x04)
        XCTAssertEqual(encoded, Int32((1998 << 16) | (4 << 8) | 17))
    }

    func testKnownGenderIsAlwaysSentRegardlessOfUnknownGenderSupport() throws {
        let male = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, gender: .male, unknownGenderSupported: false)
        let parsedMale = try HuaweiTLV().parse(male.buildRequestTLV().serialize())
        XCTAssertEqual(try parsedMale.byte(0x05), HuaweiGender.male.rawValue)

        let female = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, gender: .female, unknownGenderSupported: false)
        let parsedFemale = try HuaweiTLV().parse(female.buildRequestTLV().serialize())
        XCTAssertEqual(try parsedFemale.byte(0x05), HuaweiGender.female.rawValue)
    }

    func testUnknownGenderIsOnlySentWhenTheDeviceSupportsIt() throws {
        let unsupported = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, gender: .unknown, unknownGenderSupported: false)
        let parsedUnsupported = try HuaweiTLV().parse(unsupported.buildRequestTLV().serialize())
        XCTAssertFalse(parsedUnsupported.contains(0x05), "device doesn't support reporting unknown gender, so the tag must be omitted")

        let supported = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, gender: .unknown, unknownGenderSupported: true)
        let parsedSupported = try HuaweiTLV().parse(supported.buildRequestTLV().serialize())
        XCTAssertEqual(try parsedSupported.byte(0x05), HuaweiGender.unknown.rawValue)
    }

    func testVo2AndPrecisionWeightAreOmittedWhenNotSupported() throws {
        let info = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25)
        let parsed = try HuaweiTLV().parse(info.buildRequestTLV().serialize())
        XCTAssertFalse(parsed.contains(0x08))
        XCTAssertFalse(parsed.contains(0x09))
        XCTAssertFalse(parsed.contains(0x0b))
    }

    func testVo2MaxAndTimeAreSentTogetherWhenSupported() throws {
        let info = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, vo2: (max: 42, time: 1200))
        let parsed = try HuaweiTLV().parse(info.buildRequestTLV().serialize())
        XCTAssertEqual(try parsed.int32(0x08), 42)
        XCTAssertEqual(try parsed.int32(0x09), 1200)
    }

    func testPrecisionWeightIsSentAsKilogramsTimesOneHundredRounded() throws {
        let info = HuaweiUserInfo(heightCm: 170, weightKg: 60, age: 25, precisionWeightKg: 68.37)
        let parsed = try HuaweiTLV().parse(info.buildRequestTLV().serialize())
        XCTAssertEqual(try parsed.int32(0x0b), 6837)
    }

    // MARK: - HuaweiFitnessGoal

    func testFitnessGoalWrapsStepCountInTheNestedContainerTags() throws {
        let goal = HuaweiFitnessGoal(stepGoal: 10_000)
        let parsed = try HuaweiTLV().parse(goal.buildRequestTLV().serialize())

        let container = try parsed.object(0x81)
        let subContainer = try container.object(0x82)
        XCTAssertEqual(try subContainer.byte(0x03), 0x01, "goalType must always be FitnessData.Type.goal (0x01), matching the real call site")
        XCTAssertEqual(try subContainer.byte(0x04), 0x00, "frameType must always be FitnessData.Type.motion (0x00), matching the real call site")
        XCTAssertEqual(try subContainer.int32(0x05), 10_000)
    }

    func testFitnessGoalNeverSendsCalorieDistanceOrDurationTags() throws {
        // Documents the upstream dead-code finding: FitnessData.MotionGoal
        // .Request's Java constructor *looks* like it can send calorie
        // (0x06), distance (0x07) and duration (0x08) goals too, but the
        // bitmask it checks them against is a hardcoded constant that
        // never includes them, and the real call site never passes the
        // one frameType value that would unlock the fallback branches
        // either — see the file-level note in FitnessConfiguration.swift.
        let goal = HuaweiFitnessGoal(stepGoal: 5_000)
        let parsed = try HuaweiTLV().parse(goal.buildRequestTLV().serialize())
        let subContainer = try parsed.object(0x81).object(0x82)

        XCTAssertFalse(subContainer.contains(0x06))
        XCTAssertFalse(subContainer.contains(0x07))
        XCTAssertFalse(subContainer.contains(0x08))
    }
}
