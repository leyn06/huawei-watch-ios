// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class TrackP2PPacketsTests: XCTestCase {
    private let zones = HeartRateZoneThresholds(zone1: 1, zone2: 2, zone3: 3, zone4: 4, zone5: 5)
    private let warning = HeartRateZoneWarningConfig(enabled: true, hrLimit: 90, huaweiCalculationMethod: 2)

    // MARK: - Upright MHR: duplicate hrThreshold tag

    func testUprightMhrWritesHrThresholdTwice() throws {
        let config = HeartRateZoneConfigInput(
            uprightMhr: UprightMhrZoneConfig(zones: zones, hrThreshold: 170, warning: warning),
            uprightHrrResting: 60
        )
        let tlv = config.serialize()

        XCTAssertEqual(try tlv.byte(0x02), 1)
        XCTAssertEqual(try tlv.byte(0x03), 2)
        XCTAssertEqual(try tlv.byte(0x04), 3)
        XCTAssertEqual(try tlv.byte(0x05), 4)
        XCTAssertEqual(try tlv.byte(0x06), 5)
        XCTAssertEqual(try tlv.byte(0x07), 170)
        XCTAssertTrue(try tlv.bool(0x08))
        XCTAssertEqual(try tlv.byte(0x09), 90)
        XCTAssertEqual(try tlv.byte(0x0A), 2)
        // The duplicate: same value as tag 0x07.
        XCTAssertEqual(try tlv.byte(0x0B), 170)
    }

    func testUprightMhrOmittedWhenNil() {
        let tlv = HeartRateZoneConfigInput(uprightMhr: nil, uprightHrrResting: 60).serialize()
        for tag: UInt8 in [0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B] {
            XCTAssertFalse(tlv.contains(tag), "tag 0x\(String(tag, radix: 16)) should be absent")
        }
    }

    // MARK: - Upright HRR: resting is unconditional, zones are not

    func testUprightHrrRestingIsAlwaysSentEvenWithoutZones() throws {
        let tlv = HeartRateZoneConfigInput(uprightHrrResting: 55, uprightHrrZones: nil).serialize()
        XCTAssertEqual(try tlv.byte(0x0C), 55)
        for tag: UInt8 in [0x0D, 0x0E, 0x0F, 0x10, 0x11] {
            XCTAssertFalse(tlv.contains(tag))
        }
    }

    func testUprightHrrZonesSentWhenPresent() throws {
        let tlv = HeartRateZoneConfigInput(uprightHrrResting: 55, uprightHrrZones: zones).serialize()
        XCTAssertEqual(try tlv.byte(0x0C), 55)
        XCTAssertEqual(try tlv.byte(0x0D), 1)
        XCTAssertEqual(try tlv.byte(0x0E), 2)
        XCTAssertEqual(try tlv.byte(0x0F), 3)
        XCTAssertEqual(try tlv.byte(0x10), 4)
        XCTAssertEqual(try tlv.byte(0x11), 5)
    }

    // MARK: - Upright LTHR: reversed zone order

    func testUprightLthrWritesZonesInReverseOrder() throws {
        let tlv = HeartRateZoneConfigInput(
            uprightHrrResting: 0,
            uprightLthr: HeartRateZoneLthrConfig(hrThreshold: 180, zones: zones)
        ).serialize()

        XCTAssertEqual(try tlv.byte(0x3F), 180)
        XCTAssertEqual(try tlv.byte(0x40), 5) // zone5 first
        XCTAssertEqual(try tlv.byte(0x41), 4)
        XCTAssertEqual(try tlv.byte(0x42), 3)
        XCTAssertEqual(try tlv.byte(0x43), 2)
        XCTAssertEqual(try tlv.byte(0x44), 1) // zone1 last
    }

    func testUprightLthrOmittedWhenNil() {
        let tlv = HeartRateZoneConfigInput(uprightHrrResting: 0, uprightLthr: nil).serialize()
        for tag: UInt8 in [0x3F, 0x40, 0x41, 0x42, 0x43, 0x44] {
            XCTAssertFalse(tlv.contains(tag))
        }
    }

    // MARK: - Sitting/Swimming/Other: shared shape, forward zone order, single hrThreshold

    func testSittingMhrTagOrderDiffersFromUpright() throws {
        let tlv = HeartRateZoneConfigInput(
            uprightHrrResting: 0,
            sittingMhr: PostureMhrZoneConfig(warning: warning, zones: zones, hrThreshold: 150)
        ).serialize()

        XCTAssertTrue(try tlv.bool(0x12))
        XCTAssertEqual(try tlv.byte(0x13), 2)
        XCTAssertEqual(try tlv.byte(0x14), 90)
        XCTAssertEqual(try tlv.byte(0x15), 1) // zone1 first, unlike Upright's LTHR
        XCTAssertEqual(try tlv.byte(0x16), 2)
        XCTAssertEqual(try tlv.byte(0x17), 3)
        XCTAssertEqual(try tlv.byte(0x18), 4)
        XCTAssertEqual(try tlv.byte(0x19), 5)
        XCTAssertEqual(try tlv.byte(0x1A), 150)
        // No duplicate hrThreshold tag for Sitting, unlike Upright's MHR.
    }

    func testSittingHrrBundlesRestingAndZonesTogether() throws {
        let present = HeartRateZoneConfigInput(
            uprightHrrResting: 0,
            sittingHrr: PostureHrrZoneConfig(hrResting: 58, zones: zones)
        ).serialize()
        XCTAssertEqual(try present.byte(0x1B), 58)
        XCTAssertEqual(try present.byte(0x1C), 1)
        XCTAssertEqual(try present.byte(0x20), 5)

        let absent = HeartRateZoneConfigInput(uprightHrrResting: 0, sittingHrr: nil).serialize()
        for tag: UInt8 in [0x1B, 0x1C, 0x1D, 0x1E, 0x1F, 0x20] {
            XCTAssertFalse(absent.contains(tag))
        }
    }

    func testSwimmingAndOtherUseTheirOwnTagRanges() throws {
        let tlv = HeartRateZoneConfigInput(
            uprightHrrResting: 0,
            swimmingMhr: PostureMhrZoneConfig(warning: warning, zones: zones, hrThreshold: 140),
            swimmingHrr: PostureHrrZoneConfig(hrResting: 57, zones: zones),
            otherMhr: PostureMhrZoneConfig(warning: warning, zones: zones, hrThreshold: 130),
            otherHrr: PostureHrrZoneConfig(hrResting: 56, zones: zones)
        ).serialize()

        XCTAssertEqual(try tlv.byte(0x29), 140) // swimming hrThreshold
        XCTAssertEqual(try tlv.byte(0x2A), 57)  // swimming hrResting
        XCTAssertEqual(try tlv.byte(0x38), 130) // other hrThreshold
        XCTAssertEqual(try tlv.byte(0x39), 56)  // other hrResting
    }

    // MARK: - Sequence

    func testSequenceWrapsAtTenThousand() {
        var sequence = TrackServiceSequence()
        XCTAssertEqual(sequence.next(), 1)
        for _ in 2...9999 {
            _ = sequence.next()
        }
        XCTAssertEqual(sequence.counter, 9999)
        XCTAssertEqual(sequence.next(), 0)
        XCTAssertEqual(sequence.next(), 1)
    }

    // MARK: - Header framing

    func testHeaderIsThirtySixBytesWithZeroPadding() {
        let header = TrackServiceHeader(payloadLength: 10, messageId: 7)
        let bytes = header.serialize()
        XCTAssertEqual(bytes.count, 36)
        // Bytes 20..<36 are zero padding (nothing writes past the fifth Int32).
        XCTAssertEqual(Array(bytes[20...]), Array(repeating: UInt8(0), count: 16))
    }

    func testHeaderFieldsAreLittleEndian() {
        let header = TrackServiceHeader(payloadLength: 10, messageId: 7)
        let bytes = header.serialize()

        // sessionId = 2
        XCTAssertEqual(Array(bytes[0..<4]), [2, 0, 0, 0])
        // version = 1
        XCTAssertEqual(Array(bytes[4..<8]), [1, 0, 0, 0])
        // totalLength = 36 + 10 = 46
        XCTAssertEqual(Array(bytes[8..<12]), [46, 0, 0, 0])
        // unknown = 0
        XCTAssertEqual(Array(bytes[12..<16]), [0, 0, 0, 0])
        // messageId = 7
        XCTAssertEqual(Array(bytes[16..<20]), [7, 0, 0, 0])
    }

    func testFullPacketIsHeaderFollowedByTlvPayload() {
        let config = HeartRateZoneConfigInput(uprightHrrResting: 42)
        let packet = trackServiceHeartZoneConfigPacket(config: config, messageId: 3)

        let payload = config.serialize().serialize()
        XCTAssertEqual(packet.count, 36 + payload.count)
        XCTAssertEqual(Array(packet[36...]), payload)
        // totalLength field reflects header + payload.
        let totalLength = UInt32(packet[8]) | (UInt32(packet[9]) << 8) | (UInt32(packet[10]) << 16) | (UInt32(packet[11]) << 24)
        XCTAssertEqual(Int(totalLength), packet.count)
    }
}
