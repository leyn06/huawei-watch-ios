// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

/// Encodes a `Double` as the 8-byte big-endian IEEE-754 representation
/// `dictionaryDouble(fromBytes:)` expects — the same
/// `withUnsafeBytes(of:)` idiom `HuaweiTLV.put(_:_: Int64)` already
/// uses elsewhere in this codebase, just for a `Double`'s bit pattern.
private func bigEndianDoubleBytes(_ value: Double) -> [UInt8] {
    var be = value.bitPattern.bigEndian
    return withUnsafeBytes(of: &be) { Array($0) }
}

final class DictionarySyncP2PPacketsTests: XCTestCase {

    // MARK: - Service identity

    func testServiceIdentityConstants() {
        XCTAssertEqual(DataDictionarySyncService.module, "hw.unitedevice.datadictionarysync")
        XCTAssertEqual(DataDictionarySyncService.package, "hw.watch.health.filesync")
        XCTAssertEqual(DataDictionarySyncService.fingerprint, "SystemApp")
        XCTAssertEqual(DataDictionarySyncService.availableAckCode, 0xca)
    }

    func testDictClassBytesTruncatesToLowThreeBytes() {
        // 0x01020304 -> top byte (0x01) silently dropped.
        XCTAssertEqual(DataDictionarySyncService.dictClassBytes(0x01020304), [0x02, 0x03, 0x04])
        XCTAssertEqual(DataDictionarySyncService.dictClassBytes(SkinTemperatureDataType.dictClass), [0x06, 0x1a, 0x8c])
    }

    // MARK: - Outgoing: DictionarySyncRequest

    func testSerializeWithZeroStartTimeLeavesItUnadjusted() throws {
        let request = DictionarySyncRequest(dictClass: HRVDataType.dictClass, startTime: 0, requestedAtEpochMillis: 42)
        let bytes = try request.serialize()

        XCTAssertEqual(bytes[0], 0x01, "leading message-type byte")
        let tlv = try HuaweiTLV().parse(Array(bytes.dropFirst()))

        XCTAssertEqual(try tlv.byte(0x1), 1)
        XCTAssertEqual(try tlv.bytes(0x2), DataDictionarySyncService.dictClassBytes(HRVDataType.dictClass))
        XCTAssertEqual(try tlv.int64(0x5), 0)
        XCTAssertEqual(try tlv.int64(0x6), 42)
        XCTAssertEqual(try tlv.byte(0xd), 1)
    }

    func testSerializeWithPositiveStartTimeAddsOneSecond() throws {
        let request = DictionarySyncRequest(dictClass: HRVDataType.dictClass, startTime: 5000, requestedAtEpochMillis: 9999)
        let bytes = try request.serialize()
        let tlv = try HuaweiTLV().parse(Array(bytes.dropFirst()))

        XCTAssertEqual(try tlv.int64(0x5), 6000, "upstream nudges a positive cursor forward by 1000ms")
    }

    func testSerializeWithNegativeStartTimeThrows() {
        let request = DictionarySyncRequest(dictClass: HRVDataType.dictClass, startTime: -1, requestedAtEpochMillis: 0)
        XCTAssertThrowsError(try request.serialize()) { error in
            XCTAssertEqual(error as? DictionarySyncRequestError, .negativeStartTime(-1))
        }
    }

    // MARK: - Incoming: parseDictionarySyncMessage

    func testParseReturnsNilForWrongLeadingByte() throws {
        XCTAssertNil(try parseDictionarySyncMessage([0x02, 0x00]))
        XCTAssertNil(try parseDictionarySyncMessage([]))
    }

    func testParseReturnsUnrecognizedOperationWhenOperationIsNotOne() throws {
        let tlv = HuaweiTLV()
            .put(0x1, Int32(2))
            .put(0x2, Int32(SkinTemperatureDataType.dictClass))
        let message = [UInt8(0x01)] + tlv.serialize()

        let result = try parseDictionarySyncMessage(message)
        guard case .unrecognizedOperation = result else {
            return XCTFail("expected .unrecognizedOperation")
        }
    }

    func testParseDecodesNestedRecordsAndComputesContinuationTimestamp() throws {
        let valueGroup = HuaweiTLV()
            .put(0x88, object: HuaweiTLV()
                .put(0x9, Int32(SkinTemperatureDataType.valueType))
                .put(0xa, bigEndianDoubleBytes(36.5)))

        let firstRecord = HuaweiTLV()
            .put(0x5, Int64(1_000))
            .put(0x6, Int64(2_000))
            .put(0x87, object: valueGroup)

        let secondRecord = HuaweiTLV()
            .put(0x5, Int64(3_000))
            .put(0xc, Int64(5_000))
            .put(0x87, object: valueGroup)

        let block = HuaweiTLV()
            .put(0x84, object: firstRecord)
            .put(0x84, object: secondRecord)

        let responseTLV = HuaweiTLV()
            .put(0x1, Int32(1))
            .put(0x2, Int32(SkinTemperatureDataType.dictClass))
            .put(0x83, object: block)
        let message = [UInt8(0x01)] + responseTLV.serialize()

        let result = try parseDictionarySyncMessage(message)
        guard case let .page(dictClass, entries, continuationStartTime) = result else {
            XCTFail("expected .page")
            return
        }

        XCTAssertEqual(dictClass, SkinTemperatureDataType.dictClass)
        XCTAssertEqual(entries.count, 2)

        XCTAssertEqual(entries[0].startTimestamp, 1_000)
        XCTAssertEqual(entries[0].endTimestamp, 2_000)
        XCTAssertEqual(entries[0].modifyTimestamp, 0, "0xc absent -> defaults to 0")

        XCTAssertEqual(entries[1].startTimestamp, 3_000)
        XCTAssertEqual(entries[1].endTimestamp, 0, "0x6 absent -> defaults to 0")
        XCTAssertEqual(entries[1].modifyTimestamp, 5_000)

        // max(end, modify) across both records: max(2000, 5000) = 5000.
        XCTAssertEqual(continuationStartTime, 5_000)

        XCTAssertEqual(entries[0].data.count, 1)
        XCTAssertEqual(entries[0].data[0].tag, 0xa)
        XCTAssertEqual(entries[0].data[0].dataType, SkinTemperatureDataType.valueType)
    }

    func testParseThrowsWhenStartTimestampMissing() throws {
        // Upstream reads 0x5 with no `contains` guard first, so a
        // record missing it aborts the whole parse.
        let record = HuaweiTLV().put(0x6, Int64(100))
        let block = HuaweiTLV().put(0x84, object: record)
        let responseTLV = HuaweiTLV()
            .put(0x1, Int32(1))
            .put(0x2, Int32(1))
            .put(0x83, object: block)
        let message = [UInt8(0x01)] + responseTLV.serialize()

        XCTAssertThrowsError(try parseDictionarySyncMessage(message))
    }

    // MARK: - dictionaryDouble

    func testDictionaryDoubleRoundTrips() throws {
        XCTAssertEqual(try dictionaryDouble(fromBytes: bigEndianDoubleBytes(36.5)), 36.5)
        XCTAssertEqual(try dictionaryDouble(fromBytes: bigEndianDoubleBytes(-12.25)), -12.25)
    }

    func testDictionaryDoubleIgnoresExtraTrailingBytes() throws {
        let bytes = bigEndianDoubleBytes(1.5) + [0xFF, 0xFF]
        XCTAssertEqual(try dictionaryDouble(fromBytes: bytes), 1.5)
    }

    func testDictionaryDoubleThrowsWhenTooShort() {
        XCTAssertThrowsError(try dictionaryDouble(fromBytes: [0x01, 0x02, 0x03])) { error in
            XCTAssertEqual(error as? DictionaryDoubleDecodeError, .tooShort(3))
        }
    }

    // MARK: - Skin temperature

    private func dictDataValue(dataType: Int, tag: UInt8 = 0xa, double value: Double) -> DictDataValue {
        DictDataValue(dataType: dataType, tag: tag, value: bigEndianDoubleBytes(value))
    }

    func testSkinTemperatureAcceptsValueInRange() throws {
        let entry = DictData(
            dictClass: SkinTemperatureDataType.dictClass,
            startTimestamp: 100,
            endTimestamp: 200,
            modifyTimestamp: 150,
            data: [dictDataValue(dataType: SkinTemperatureDataType.valueType, double: 36.5)]
        )
        let sample = try decodeSkinTemperatureSample(from: entry)
        XCTAssertEqual(sample?.temperatureCelsius, 36.5)
        XCTAssertEqual(sample?.timestamp, 100)
        XCTAssertEqual(sample?.lastTimestamp, 200, "max(end, modify)")
    }

    func testSkinTemperatureDiscardsOutOfRangeValue() throws {
        let entry = DictData(
            dictClass: SkinTemperatureDataType.dictClass,
            startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
            data: [dictDataValue(dataType: SkinTemperatureDataType.valueType, double: 50.0)]
        )
        XCTAssertNil(try decodeSkinTemperatureSample(from: entry))
    }

    func testSkinTemperatureIgnoresWrongTagAndUnknownDataType() throws {
        let entry = DictData(
            dictClass: SkinTemperatureDataType.dictClass,
            startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
            data: [
                dictDataValue(dataType: SkinTemperatureDataType.valueType, tag: 0xb, double: 36.5),
                dictDataValue(dataType: 999, double: 30.0),
            ]
        )
        XCTAssertNil(try decodeSkinTemperatureSample(from: entry), "neither value has tag 10 with the known data type")
    }

    func testSkinTemperatureLastValidValueWins() throws {
        let entry = DictData(
            dictClass: SkinTemperatureDataType.dictClass,
            startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
            data: [
                dictDataValue(dataType: SkinTemperatureDataType.valueType, double: 30.0),
                dictDataValue(dataType: SkinTemperatureDataType.valueType, double: 35.0),
            ]
        )
        XCTAssertEqual(try decodeSkinTemperatureSample(from: entry)?.temperatureCelsius, 35.0)
    }

    // MARK: - HRV

    func testHRVTruncatesTowardZeroRatherThanRounding() throws {
        let entry = DictData(
            dictClass: HRVDataType.dictClass,
            startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
            data: [dictDataValue(dataType: HRVDataType.rmssdValueType, double: 99.9)]
        )
        XCTAssertEqual(try decodeHRVSample(from: entry)?.rmssd, 99, "truncated, not rounded to 100")
    }

    func testHRVBoundaryValuesAreInclusive() throws {
        let lower = DictData(dictClass: HRVDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                              data: [dictDataValue(dataType: HRVDataType.rmssdValueType, double: 0)])
        let upper = DictData(dictClass: HRVDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                              data: [dictDataValue(dataType: HRVDataType.rmssdValueType, double: 200)])
        XCTAssertEqual(try decodeHRVSample(from: lower)?.rmssd, 0)
        XCTAssertEqual(try decodeHRVSample(from: upper)?.rmssd, 200)
    }

    // MARK: - Emotion

    func testEmotionDecodesAllFourFieldsIndependently() throws {
        let entry = DictData(
            dictClass: EmotionDataType.dictClass,
            startTimestamp: 10, endTimestamp: 20, modifyTimestamp: 0,
            data: [
                dictDataValue(dataType: EmotionDataType.statusValueType, double: 5),
                dictDataValue(dataType: EmotionDataType.valenceCharacterValueType, double: 60),
                dictDataValue(dataType: EmotionDataType.originStatusValueType, double: 7),
                dictDataValue(dataType: EmotionDataType.arousalCharacterValueType, double: 80),
            ]
        )
        let sample = try decodeEmotionSample(from: entry)
        XCTAssertEqual(sample?.status, 5)
        XCTAssertEqual(sample?.valenceCharacter, 60)
        XCTAssertEqual(sample?.originStatus, 7)
        XCTAssertEqual(sample?.arousalCharacter, 80)
    }

    func testEmotionStatusDefaultsToZeroWhenAbsentButOtherFieldsPresent() throws {
        let entry = DictData(
            dictClass: EmotionDataType.dictClass,
            startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
            data: [dictDataValue(dataType: EmotionDataType.valenceCharacterValueType, double: 42)]
        )
        let sample = try decodeEmotionSample(from: entry)
        XCTAssertEqual(sample?.status, 0, "defaults to 0, indistinguishable from a genuine zero reading")
        XCTAssertEqual(sample?.valenceCharacter, 42)
        XCTAssertNil(sample?.originStatus)
        XCTAssertNil(sample?.arousalCharacter)
    }

    func testEmotionUpperBoundAsymmetryBetweenFields() throws {
        // status/originStatus: upper bound exclusive (100 rejected).
        let statusAt100 = DictData(dictClass: EmotionDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                                    data: [dictDataValue(dataType: EmotionDataType.statusValueType, double: 100)])
        XCTAssertNil(try decodeEmotionSample(from: statusAt100), "status requires value < 100")

        // valenceCharacter: upper bound inclusive (100 accepted).
        let valenceAt100 = DictData(dictClass: EmotionDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                                     data: [dictDataValue(dataType: EmotionDataType.valenceCharacterValueType, double: 100)])
        XCTAssertEqual(try decodeEmotionSample(from: valenceAt100)?.valenceCharacter, 100)
    }

    func testEmotionReturnsNilWhenNoFieldDecoded() throws {
        let entry = DictData(dictClass: EmotionDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0, data: [])
        XCTAssertNil(try decodeEmotionSample(from: entry))
    }

    // MARK: - Sleep apnea

    func testSleepApneaAcceptsEachValidLevel() throws {
        for level in 1...4 {
            let entry = DictData(dictClass: SleepApneaDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                                  data: [dictDataValue(dataType: SleepApneaDataType.levelValueType, double: Double(level))])
            XCTAssertEqual(try decodeSleepApneaSample(from: entry)?.level, level)
        }
    }

    func testSleepApneaDiscardsValueOutsideClosedSet() throws {
        let entry = DictData(dictClass: SleepApneaDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                              data: [dictDataValue(dataType: SleepApneaDataType.levelValueType, double: 5)])
        XCTAssertNil(try decodeSleepApneaSample(from: entry))
    }

    func testSleepApneaIgnoresNonTenTag() throws {
        let entry = DictData(dictClass: SleepApneaDataType.dictClass, startTimestamp: 0, endTimestamp: 0, modifyTimestamp: 0,
                              data: [dictDataValue(dataType: SleepApneaDataType.levelValueType, tag: 0xb, double: 2)])
        XCTAssertNil(try decodeSleepApneaSample(from: entry))
    }

    // MARK: - Unimplemented classes

    func testUnimplementedDictionaryClassConstants() {
        XCTAssertEqual(UnimplementedDictionaryClass.altitude, 200003)
        XCTAssertEqual(UnimplementedDictionaryClass.arterialStiffness, 400017)
        XCTAssertEqual(UnimplementedDictionaryClass.bloodPressure, 10002)
        XCTAssertEqual(UnimplementedDictionaryClass.lakeLouiseAMS, 500006)
    }
}
