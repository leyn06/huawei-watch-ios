import XCTest
@testable import AntipodeProtocol

final class HealthKitMappingTests: XCTestCase {

    // MARK: - Step samples

    func testStepSampleAllFieldsMapToFiveExportSamples() throws {
        let sample = try FitnessStepSample.parse(
            data: [
                0x02 | 0x04 | 0x08 | 0x40 | 0x80, // bitmap1: steps|calories|distance|heartRate|hasBitmap2
                0x01,                              // bitmap2: spo2
                0x04, 0xD2, // steps = 1234
                0x00, 0x38, // calories = 56
                0x03, 0x15, // distance = 789
                70,         // heartRate = 70
                96,         // spo2 = 96
            ],
            baseTimestamp: 1_700_000_000,
            timestampOffset: 0
        )

        let exported = HealthKitMapping.map(sample)
        XCTAssertEqual(exported.count, 5)

        // HealthKitSampleKind is deliberately only Equatable (its
        // .sleepAnalysis(HuaweiSleepStage) case has no need to be
        // Hashable elsewhere), so look up by kind with first(where:)
        // rather than keying a Dictionary by it.
        func value(for kind: HealthKitSampleKind) -> Double? {
            exported.first(where: { $0.kind == kind })?.value
        }
        XCTAssertEqual(value(for: .stepCount), 1234)
        XCTAssertEqual(value(for: .distanceWalkingRunning), 789)
        XCTAssertEqual(value(for: .activeEnergyBurned), 56)
        XCTAssertEqual(value(for: .heartRate), 70)
        // 96 out of 100 -> 0.96 fraction, matching what HKUnit.percent() expects.
        XCTAssertEqual(value(for: .oxygenSaturation), 0.96)

        let expectedDate = Date(timeIntervalSince1970: 1_700_000_000)
        for sample in exported {
            XCTAssertEqual(sample.start, expectedDate)
            XCTAssertEqual(sample.end, expectedDate)
        }
    }

    func testStepSamplePartialFieldsOnlyMapWhatsPresent() throws {
        // Only steps set (bitmap1 = 0x02, no bitmap2 byte since high bit unset).
        let sample = try FitnessStepSample.parse(
            data: [0x02, 0x00, 0x05],
            baseTimestamp: 1_700_000_000,
            timestampOffset: 2
        )

        let exported = HealthKitMapping.map(sample)
        XCTAssertEqual(exported.count, 1)
        XCTAssertEqual(exported[0].kind, .stepCount)
        XCTAssertEqual(exported[0].value, 5)
    }

    func testStepSampleWithNoKnownFieldsMapsToEmptyArray() throws {
        // bitmap1 = 0x01, an unassigned/unknown bit (2-byte value, per
        // FitnessStepSample.parse) — no known field set, so this should
        // land entirely in unknownValues and export nothing.
        let sample = try FitnessStepSample.parse(
            data: [0x01, 0x00, 0x09],
            baseTimestamp: 1_700_000_000,
            timestampOffset: 0
        )
        XCTAssertEqual(sample.unknownValues.count, 1)

        XCTAssertEqual(HealthKitMapping.map(sample), [])
    }

    // MARK: - Sleep samples

    func testSleepSampleMapsToSingleRangedCategorySample() throws {
        let sample = try FitnessSleepSample.parse(type: 0x07, rawTimestamp: [0x65, 0x00, 0x00, 0x00, 0x00, 0x5A])

        let exported = HealthKitMapping.map(sample)
        XCTAssertEqual(exported.kind, .sleepAnalysis(.deep))
        XCTAssertNil(exported.value)
        XCTAssertEqual(exported.start, Date(timeIntervalSince1970: TimeInterval(0x65000000)))
        XCTAssertEqual(exported.end, Date(timeIntervalSince1970: TimeInterval(0x65000000 + 90 * 60)))
    }

    func testSleepSampleUnknownStagePreservesRawValue() throws {
        let sample = try FitnessSleepSample.parse(type: 0x01, rawTimestamp: [0, 0, 0, 1, 0, 1])

        let exported = HealthKitMapping.map(sample)
        XCTAssertEqual(exported.kind, .sleepAnalysis(.unknown(0x01)))
    }
}
