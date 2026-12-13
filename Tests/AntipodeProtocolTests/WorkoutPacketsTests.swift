// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for Workout.java. Payload hex
// vectors were computed independently with a small Python TLV encoder
// (non-circular, since it's a separate implementation from the Swift
// code under test); parse tests build their input TLVs directly from
// hand-computed byte arrays and parse them with HuaweiTLV.parse(_:).

import XCTest
@testable import AntipodeProtocol

final class WorkoutPacketsTests: XCTestCase {

    func testServiceAndCommandIds() {
        XCTAssertEqual(WorkoutService.id, 0x17)
        XCTAssertEqual(WorkoutCountRequest.commandId, 0x07)
        XCTAssertEqual(WorkoutTotalsRequest.commandId, 0x08)
        XCTAssertEqual(WorkoutDataRequest.commandId, 0x0A)
        XCTAssertEqual(WorkoutPaceRequest.commandId, 0x0C)
        XCTAssertEqual(WorkoutSwimSegmentsRequest.commandId, 0x0E)
        XCTAssertEqual(WorkoutSpO2Request.commandId, 0x14)
        XCTAssertEqual(WorkoutCapabilityRequest.commandId, 0x15)
        XCTAssertEqual(WorkoutSectionsRequest.commandId, 0x16)
        XCTAssertEqual(NotifyHeartRateRequest.commandId, 0x17)
    }

    // MARK: - WorkoutCount

    func testWorkoutCountRequestPayload() {
        let payload = WorkoutCountRequest.payload(start: 100, end: 200)
        XCTAssertEqual(payload, [
            0x81, 0x0C, 0x03, 0x04, 0x00, 0x00, 0x00, 0x64, 0x04, 0x04, 0x00, 0x00, 0x00, 0xC8,
        ])
    }

    func testWorkoutCountResponseError() throws {
        let tlv = try HuaweiTLV().parse([0x7F, 0x04, 0x00, 0x00, 0x00, 0x07])
        let response = try WorkoutCountResponse.parse(tlv)
        XCTAssertEqual(response.error, 7)
        XCTAssertEqual(response.count, 0)
        XCTAssertEqual(response.workoutNumbers, [])
    }

    func testWorkoutCountResponseZeroCountReturnsEmptyList() throws {
        let tlv = try HuaweiTLV().parse([0x81, 0x04, 0x02, 0x02, 0x00, 0x00])
        let response = try WorkoutCountResponse.parse(tlv)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.count, 0)
        XCTAssertEqual(response.workoutNumbers, [])
    }

    func testWorkoutCountResponseWithOneEntry() throws {
        let bytes: [UInt8] = [
            0x81, 0x24, 0x02, 0x02, 0x00, 0x01, 0x85, 0x1E, 0x06, 0x02, 0x00, 0x05, 0x07, 0x02,
            0x00, 0x78, 0x08, 0x02, 0x00, 0x1E, 0x09, 0x02, 0x00, 0x08, 0x0C, 0x02, 0x00, 0x03,
            0x0D, 0x02, 0x00, 0x02, 0x0E, 0x01, 0x01, 0x0F, 0x01, 0x00,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutCountResponse.parse(tlv)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.count, 1)
        XCTAssertEqual(response.workoutNumbers.count, 1)
        let entry = response.workoutNumbers[0]
        XCTAssertEqual(entry.workoutNumber, 5)
        XCTAssertEqual(entry.dataCount, 120)
        XCTAssertEqual(entry.paceCount, 30)
        XCTAssertEqual(entry.segmentsCount, 8)
        XCTAssertEqual(entry.spO2Count, 3)
        XCTAssertEqual(entry.sectionsCount, 2)
        XCTAssertEqual(entry.trajectoriesData, 1)
        XCTAssertEqual(entry.divingData, 0)
        XCTAssertEqual(entry.rawData, [
            0x06, 0x02, 0x00, 0x05, 0x07, 0x02, 0x00, 0x78, 0x08, 0x02, 0x00, 0x1E, 0x09, 0x02,
            0x00, 0x08, 0x0C, 0x02, 0x00, 0x03, 0x0D, 0x02, 0x00, 0x02, 0x0E, 0x01, 0x01, 0x0F,
            0x01, 0x00,
        ])
    }

    // MARK: - WorkoutTotals

    func testWorkoutTotalsRequestPayload() {
        XCTAssertEqual(
            WorkoutTotalsRequest.payload(number: 42),
            [0x81, 0x04, 0x02, 0x02, 0x00, 0x2A]
        )
    }

    func testWorkoutTotalsResponseError() throws {
        let tlv = try HuaweiTLV().parse([0x7F, 0x04, 0x00, 0x00, 0x00, 0x09])
        let response = try WorkoutTotalsResponse.parse(tlv)
        XCTAssertEqual(response.error, 9)
    }

    func testWorkoutTotalsResponseFieldsAndAdditionalValues() throws {
        let bytes: [UInt8] = [
            0x81, 0x2E, 0x02, 0x02, 0x00, 0x07, 0x03, 0x01, 0x01, 0x04, 0x04, 0x00, 0x00, 0x03,
            0xE8, 0x05, 0x04, 0x00, 0x00, 0x07, 0xD0, 0x06, 0x04, 0x00, 0x00, 0x01, 0x2C, 0x0C,
            0x02, 0x3C, 0xB4, 0x5B, 0x04, 0x00, 0x00, 0x00, 0x05, 0xE7, 0x09, 0x68, 0x04, 0x11,
            0xE1, 0xCA, 0x2B, 0x69, 0x01, 0x31,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutTotalsResponse.parse(tlv)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.number, 7)
        XCTAssertEqual(response.status, 1)
        XCTAssertEqual(response.startTime, 1000)
        XCTAssertEqual(response.endTime, 2000)
        XCTAssertEqual(response.calories, 300)
        XCTAssertEqual(response.minHeartRatePeak, 60)
        XCTAssertEqual(response.maxHeartRatePeak, 180)
        XCTAssertEqual(response.longestStreak, 5)
        // Fields never present in this vector keep their upstream
        // defaults (distance/-1, elevationGain/nil, etc.).
        XCTAssertEqual(response.distance, -1)
        XCTAssertNil(response.elevationGain)
        XCTAssertNil(response.maxAltitude)
        // 300010027 -> "waterType" (confirmed from Workout.huaweiIdToKey).
        XCTAssertEqual(response.additionalValues, ["waterType": "1"])
    }

    func testWorkoutTotalsResponseUnknownAdditionalIdIsDropped() throws {
        // Same shape as above but with an id the lookup table doesn't
        // recognize -- confirmed upstream behavior is to silently skip
        // it, not store it under some fallback key.
        let container = HuaweiTLV()
            .put(0x02, Int16(1))
            .put(0x04, Int32(0))
            .put(0x05, Int32(0))
            .put(0xE7, object: HuaweiTLV()
                .put(0x68, Int32(999_999_999))
                .put(0x69, "x")
            )
        let tlv = HuaweiTLV().put(0x81, object: container)
        let response = try WorkoutTotalsResponse.parse(tlv)
        XCTAssertEqual(response.additionalValues, [:])
    }

    // MARK: - WorkoutData

    func testWorkoutDataRequestPayloadWithNewSteps() {
        XCTAssertEqual(
            WorkoutDataRequest.payload(workoutNumber: 10, dataNumber: 2, newSteps: true),
            [0x81, 0x0D, 0x02, 0x02, 0x00, 0x0A, 0x03, 0x02, 0x00, 0x02, 0x06, 0x01, 0x01, 0x07, 0x00]
        )
    }

    func testWorkoutDataRequestPayloadWithoutNewSteps() {
        XCTAssertEqual(
            WorkoutDataRequest.payload(workoutNumber: 10, dataNumber: 2, newSteps: false),
            [0x81, 0x0A, 0x02, 0x02, 0x00, 0x0A, 0x03, 0x02, 0x00, 0x02, 0x07, 0x00]
        )
    }

    func testWorkoutDataResponseError() throws {
        let tlv = try HuaweiTLV().parse([0x7F, 0x04, 0x00, 0x00, 0x00, 0x03])
        let response = try WorkoutDataResponse.parse(tlv, isAWDevice: false)
        XCTAssertEqual(response.error, 3)
        XCTAssertNil(response.header)
        XCTAssertEqual(response.dataList, [])
    }

    func testWorkoutDataResponseSimpleHeartRateAndSpeed() throws {
        // bitmap 0x0003 = heartRate (bit 0, 1 byte) + speed (bit 1, 2
        // bytes); 2 samples of 3 bytes each.
        let bytes: [UInt8] = [
            0x81, 0x20, 0x02, 0x02, 0x00, 0x0A, 0x03, 0x02, 0x00, 0x02, 0x04, 0x0E, 0x00, 0x0A,
            0x00, 0x02, 0x00, 0x00, 0x03, 0xE8, 0x05, 0x00, 0x02, 0x03, 0x00, 0x03, 0x05, 0x06,
            0x46, 0x00, 0xFA, 0x48, 0x00, 0xFF,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutDataResponse.parse(tlv, isAWDevice: false)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.workoutNumber, 10)
        XCTAssertEqual(response.dataNumber, 2)
        let header = try XCTUnwrap(response.header)
        XCTAssertEqual(header.workoutNumber, 10)
        XCTAssertEqual(header.dataNumber, 2)
        XCTAssertEqual(header.timestamp, 1000)
        XCTAssertEqual(header.interval, 5)
        XCTAssertEqual(header.dataCount, 2)
        XCTAssertEqual(header.dataLength, 3)
        XCTAssertEqual(header.bitmap, 0x0003)

        XCTAssertEqual(response.dataList.count, 2)
        XCTAssertEqual(response.dataList[0].heartRate, 70)
        XCTAssertEqual(response.dataList[0].speed, 250)
        XCTAssertEqual(response.dataList[0].timestamp, 1000) // header.timestamp + interval*0
        XCTAssertEqual(response.dataList[1].heartRate, 72)
        XCTAssertEqual(response.dataList[1].speed, 255)
        XCTAssertEqual(response.dataList[1].timestamp, 1005) // + interval*1
        // Fields not covered by this bitmap keep their -1/nil defaults.
        XCTAssertEqual(response.dataList[0].cadence, -1)
        XCTAssertNil(response.dataList[0].altitude)
        XCTAssertNil(response.dataList[0].unknownData)
    }

    func testWorkoutDataResponseInnerDataBitSix() throws {
        // Outer bitmap 0x41 = heartRate (bit 0, 1 byte) + inner data
        // (bit 6, innerDataLength=3 bytes). Inner bitmap 0b1001 (bits 0
        // and 3) = cadence (2 bytes) + impact (1 byte).
        let bytes: [UInt8] = [
            0x81, 0x24, 0x02, 0x02, 0x00, 0x01, 0x03, 0x02, 0x00, 0x01, 0x04, 0x0E, 0x00, 0x01,
            0x00, 0x01, 0x00, 0x00, 0x13, 0x88, 0x01, 0x00, 0x01, 0x04, 0x00, 0x41, 0x05, 0x04,
            0x63, 0x05, 0xDC, 0x07, 0x08, 0x01, 0x03, 0x09, 0x01, 0x09,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutDataResponse.parse(tlv, isAWDevice: false)
        XCTAssertNil(response.error)
        XCTAssertEqual(response.innerDataLength, 3)
        XCTAssertEqual(response.innerBitmap, 9)
        XCTAssertEqual(response.dataList.count, 1)
        let sample = response.dataList[0]
        XCTAssertEqual(sample.heartRate, 99)
        XCTAssertEqual(sample.cadence, 1500)
        XCTAssertEqual(sample.impact, 7)
        // Not part of either bitmap in this vector.
        XCTAssertEqual(sample.stepLength, -1)
    }

    func testWorkoutDataResponseHeaderLengthMismatchThrows() throws {
        let bytes: [UInt8] = [
            0x81, 0x17, 0x02, 0x02, 0x00, 0x01, 0x03, 0x02, 0x00, 0x01, 0x04, 0x0A, 0x00, 0x0A,
            0x00, 0x02, 0x00, 0x00, 0x03, 0xE8, 0x05, 0x00, 0x05, 0x01, 0x00,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        XCTAssertThrowsError(try WorkoutDataResponse.parse(tlv, isAWDevice: false)) { error in
            XCTAssertEqual(
                error as? WorkoutLengthMismatchError,
                WorkoutLengthMismatchError("Workout data header length mismatch.")
            )
        }
    }

    func testWorkoutDataResponseHeaderVsRawDataMismatchThrows() throws {
        let bytes: [UInt8] = [
            0x81, 0x1E, 0x02, 0x02, 0x00, 0x0A, 0x03, 0x02, 0x00, 0x02, 0x04, 0x0E, 0x00, 0x0A,
            0x00, 0x02, 0x00, 0x00, 0x03, 0xE8, 0x05, 0x00, 0x02, 0x03, 0x00, 0x03, 0x05, 0x04,
            0x46, 0x00, 0xFA, 0x48,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        XCTAssertThrowsError(try WorkoutDataResponse.parse(tlv, isAWDevice: false)) { error in
            XCTAssertEqual(
                error as? WorkoutLengthMismatchError,
                WorkoutLengthMismatchError("Workout data length mismatch with header.")
            )
        }
    }

    func testWorkoutDataResponseBitmapLengthMismatchThrows() throws {
        // Header's own dataCount*dataLength check passes (2*5=10), but
        // the bitmap (heartRate+speed = 3 bytes/sample * 2 = 6) doesn't
        // match the declared dataLength of 5 -- upstream's third,
        // independent length check.
        let bytes: [UInt8] = [
            0x81, 0x24, 0x02, 0x02, 0x00, 0x0A, 0x03, 0x02, 0x00, 0x02, 0x04, 0x0E, 0x00, 0x0A,
            0x00, 0x02, 0x00, 0x00, 0x03, 0xE8, 0x05, 0x00, 0x02, 0x05, 0x00, 0x03, 0x05, 0x0A,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        XCTAssertThrowsError(try WorkoutDataResponse.parse(tlv, isAWDevice: false)) { error in
            XCTAssertEqual(
                error as? WorkoutLengthMismatchError,
                WorkoutLengthMismatchError("Workout data length mismatch with bitmap.")
            )
        }
    }

    func testWorkoutDataResponseIsAWDeviceDefaultingWhenTagsAbsent() throws {
        // bitmap 0x0001 = heartRate only (bit 6 not set, so the
        // defaulted innerBitmap/innerDataLength never affect parsing --
        // this isolates the defaulting logic itself).
        var headerBytes: [UInt8] = []
        headerBytes += [0x00, 0x01, 0x00, 0x01] // workoutNumber=1, dataNumber=1
        headerBytes += [0x00, 0x00, 0x00, 0x00] // timestamp=0
        headerBytes += [0x01] // interval=1
        headerBytes += [0x00, 0x01] // dataCount=1
        headerBytes += [0x01] // dataLength=1
        headerBytes += [0x00, 0x01] // bitmap=0x0001 (heartRate only)
        XCTAssertEqual(headerBytes.count, 14)

        let container = HuaweiTLV()
            .put(0x02, Int16(1))
            .put(0x03, Int16(1))
            .put(0x04, headerBytes)
            .put(0x05, [UInt8(0x55)])
        let tlv = HuaweiTLV().put(0x81, object: container)

        let withAW = try WorkoutDataResponse.parse(tlv, isAWDevice: true)
        XCTAssertEqual(withAW.innerBitmap, 0x01FF)
        XCTAssertEqual(withAW.innerDataLength, 13)

        let withoutAW = try WorkoutDataResponse.parse(tlv, isAWDevice: false)
        XCTAssertEqual(withoutAW.innerBitmap, 0)
        XCTAssertEqual(withoutAW.innerDataLength, 0)
    }

    // MARK: - WorkoutPace

    func testWorkoutPaceRequestPayload() {
        XCTAssertEqual(
            WorkoutPaceRequest.payload(workoutNumber: 11, paceNumber: 3),
            [0x81, 0x08, 0x02, 0x02, 0x00, 0x0B, 0x08, 0x02, 0x00, 0x03]
        )
    }

    func testWorkoutPaceResponseWithCorrection() throws {
        let bytes: [UInt8] = [
            0x81, 0x1F, 0x02, 0x02, 0x00, 0x0B, 0x08, 0x02, 0x00, 0x03, 0x83, 0x15, 0x04, 0x02,
            0x01, 0xF4, 0x05, 0x01, 0x02, 0x06, 0x04, 0x00, 0x00, 0x01, 0x68, 0x07, 0x02, 0x00,
            0x01, 0x09, 0x02, 0xFF, 0xFB,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutPaceResponse.parse(tlv)
        XCTAssertEqual(response.workoutNumber, 11)
        XCTAssertEqual(response.paceNumber, 3)
        XCTAssertEqual(response.blocks.count, 1)
        let block = response.blocks[0]
        XCTAssertEqual(block.distance, 500)
        XCTAssertEqual(block.type, 2)
        XCTAssertEqual(block.pace, 360)
        XCTAssertEqual(block.pointIndex, 1)
        XCTAssertTrue(block.hasCorrection)
        XCTAssertEqual(block.correction, -5)
    }

    func testWorkoutPaceResponseWithoutCorrectionKeepsDefaults() throws {
        let bytes: [UInt8] = [
            0x81, 0x17, 0x02, 0x02, 0x00, 0x0B, 0x08, 0x02, 0x00, 0x03, 0x83, 0x0D, 0x04, 0x02,
            0x01, 0xF4, 0x05, 0x01, 0x02, 0x06, 0x04, 0x00, 0x00, 0x01, 0x68,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutPaceResponse.parse(tlv)
        let block = try XCTUnwrap(response.blocks.first)
        XCTAssertFalse(block.hasCorrection)
        XCTAssertEqual(block.correction, 0)
        XCTAssertEqual(block.pointIndex, 0)
    }

    // MARK: - WorkoutSwimSegments

    func testWorkoutSwimSegmentsRequestPayload() {
        XCTAssertEqual(
            WorkoutSwimSegmentsRequest.payload(workoutNumber: 11, segmentNumber: 4),
            [0x81, 0x08, 0x02, 0x02, 0x00, 0x0B, 0x08, 0x02, 0x00, 0x04]
        )
    }

    func testWorkoutSwimSegmentsResponse() throws {
        let bytes: [UInt8] = [
            0x81, 0x2C, 0x02, 0x02, 0x00, 0x0B, 0x08, 0x02, 0x00, 0x04, 0x83, 0x22, 0x04, 0x02,
            0x00, 0x19, 0x05, 0x01, 0x01, 0x06, 0x04, 0x00, 0x00, 0x00, 0x5A, 0x09, 0x02, 0x00,
            0x02, 0x0A, 0x01, 0x00, 0x0B, 0x02, 0x00, 0x12, 0x0C, 0x02, 0x00, 0x28, 0x0D, 0x04,
            0x00, 0x00, 0x00, 0x2D,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutSwimSegmentsResponse.parse(tlv)
        XCTAssertEqual(response.workoutNumber, 11)
        XCTAssertEqual(response.segmentNumber, 4)
        let block = try XCTUnwrap(response.blocks.first)
        XCTAssertEqual(block.distance, 25)
        XCTAssertEqual(block.type, 1)
        XCTAssertEqual(block.pace, 90)
        XCTAssertEqual(block.segment, 2)
        XCTAssertEqual(block.swimType, 0)
        XCTAssertEqual(block.strokes, 18)
        XCTAssertEqual(block.avgSwolf, 40)
        XCTAssertEqual(block.time, 45)
    }

    // MARK: - WorkoutSpO2

    func testWorkoutSpO2RequestPayloadIsFlatNotNested() {
        // Confirmed from source: unlike WorkoutPace/WorkoutSwimSegments,
        // this request is NOT wrapped in a 0x81 container.
        XCTAssertEqual(
            WorkoutSpO2Request.payload(workoutNumber: 11, spO2Number: 2),
            [0x01, 0x02, 0x00, 0x0B, 0x02, 0x02, 0x00, 0x02, 0x03, 0x00]
        )
    }

    func testWorkoutSpO2Response() throws {
        let bytes: [UInt8] = [
            0x01, 0x02, 0x00, 0x64, 0x02, 0x02, 0x00, 0xC8, 0x83, 0x08, 0x84, 0x06, 0x05, 0x01,
            0x3C, 0x06, 0x01, 0x61,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutSpO2Response.parse(tlv)
        XCTAssertEqual(response.spO2Number1, 100)
        XCTAssertEqual(response.spO2Number2, 200)
        let block = try XCTUnwrap(response.blocks.first)
        XCTAssertEqual(block.interval, 60)
        XCTAssertEqual(block.value, 97)
    }

    // MARK: - WorkoutCapability

    func testWorkoutCapabilityRequestPayload() {
        XCTAssertEqual(WorkoutCapabilityRequest.payload(), [0x01, 0x00])
    }

    func testWorkoutCapabilityResponseSupportNewStepTrue() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0x03])
        let response = try WorkoutCapabilityResponse.parse(tlv)
        XCTAssertTrue(response.supportNewStep)
    }

    func testWorkoutCapabilityResponseSupportNewStepFalse() throws {
        let tlv = try HuaweiTLV().parse([0x01, 0x01, 0x01])
        let response = try WorkoutCapabilityResponse.parse(tlv)
        XCTAssertFalse(response.supportNewStep)
    }

    func testWorkoutCapabilityResponseIgnoresErrorTagEntirely() throws {
        // Confirmed from source: this is the one Response type in the
        // whole file with no 0x7F handling at all -- a tlv carrying
        // 0x7F but no 0x01 still parses to supportNewStep=false, not an
        // error, because parseTlv never looks at 0x7F here.
        let tlv = try HuaweiTLV().parse([0x7F, 0x01, 0x01])
        let response = try WorkoutCapabilityResponse.parse(tlv)
        XCTAssertFalse(response.supportNewStep)
    }

    // MARK: - WorkoutSections

    func testWorkoutSectionsRequestPayloadIsFlatNotNested() {
        XCTAssertEqual(
            WorkoutSectionsRequest.payload(workoutNumber: 11, additionalDataNumber: 2),
            [0x01, 0x02, 0x00, 0x0B, 0x02, 0x02, 0x00, 0x02, 0x03, 0x00]
        )
    }

    func testWorkoutSectionsResponse() throws {
        let bytes: [UInt8] = [
            0x01, 0x02, 0x00, 0x37, 0x02, 0x02, 0x00, 0x09, 0x83, 0x28, 0x84, 0x26, 0x05, 0x04,
            0x00, 0x00, 0x00, 0x01, 0x06, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x03, 0xE8,
            0x07, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01, 0xF4, 0x22, 0x04, 0x00, 0x00,
            0x00, 0xAA, 0x28, 0x04, 0x00, 0x00, 0x00, 0x0C,
        ]
        let tlv = try HuaweiTLV().parse(bytes)
        let response = try WorkoutSectionsResponse.parse(tlv)
        XCTAssertEqual(response.workoutId, 0x37)
        XCTAssertEqual(response.number, 9)
        let block = try XCTUnwrap(response.blocks.first)
        XCTAssertEqual(block.num, 1)
        XCTAssertEqual(block.time, 1000)
        XCTAssertEqual(block.distance, 500)
        XCTAssertEqual(block.avgCadence, 170)
        XCTAssertEqual(block.divingMaxDepth, 12)
        // Tags never present in this vector (e.g. pace, heartRate, the
        // 0x12-0x21 gap) keep the upstream -1 default.
        XCTAssertEqual(block.pace, -1)
        XCTAssertEqual(block.intervalTrainingType, -1)
    }

    // MARK: - NotifyHeartRate

    func testNotifyHeartRateRequestPayloadIsFourByteInt() {
        // Confirmed from HuaweiTLV.java's overload set: a bare,
        // uncast `0x03` literal resolves to put(int, int) -- a full
        // 4-byte big-endian value, not the 1-byte form an explicit
        // `(byte)` cast would produce elsewhere in this project.
        XCTAssertEqual(
            NotifyHeartRateRequest.payload(),
            [0x01, 0x04, 0x00, 0x00, 0x00, 0x03]
        )
    }
}
