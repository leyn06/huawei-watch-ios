// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

import XCTest
@testable import AntipodeProtocol

final class DeviceCapabilityPacketsTests: XCTestCase {
    func testSettingRelatedRequestIsSixBareTags() throws {
        let tlv = SettingRelatedRequest().serialize()

        for tag: UInt8 in [0x01, 0x02, 0x03, 0x04, 0x05, 0x06] {
            XCTAssertTrue(tlv.contains(tag))
            XCTAssertEqual(try tlv.bytes(tag), [])
        }
    }

    func testSettingRelatedResponseParsesEachBitIndependently() throws {
        // Bit 0x02 only.
        var tlv = HuaweiTLV().put(0x02, UInt8(0x02))
        var response = try SettingRelatedResponse(tlv: tlv)
        XCTAssertTrue(response.truSleepNewSync)
        XCTAssertFalse(response.rriNewSync)
        XCTAssertFalse(response.gpsNewSync)

        // Bit 0x04 only.
        tlv = HuaweiTLV().put(0x02, UInt8(0x04))
        response = try SettingRelatedResponse(tlv: tlv)
        XCTAssertFalse(response.truSleepNewSync)
        XCTAssertTrue(response.rriNewSync)
        XCTAssertFalse(response.gpsNewSync)

        // Bit 0x08 only.
        tlv = HuaweiTLV().put(0x02, UInt8(0x08))
        response = try SettingRelatedResponse(tlv: tlv)
        XCTAssertFalse(response.truSleepNewSync)
        XCTAssertFalse(response.rriNewSync)
        XCTAssertTrue(response.gpsNewSync)
    }

    func testSettingRelatedResponseAllThreeBitsTogether() throws {
        let tlv = HuaweiTLV().put(0x02, UInt8(0x02 | 0x04 | 0x08))
        let response = try SettingRelatedResponse(tlv: tlv)
        XCTAssertTrue(response.truSleepNewSync)
        XCTAssertTrue(response.rriNewSync)
        XCTAssertTrue(response.gpsNewSync)
    }

    func testSettingRelatedResponseIgnoresUnrelatedBitsInTheSameByte() throws {
        // Bit 0x01 ("LegalStuff" per upstream's comment, on a different
        // tag conceptually but easy to confuse with 0x02's bit 0x01 --
        // make sure an unrelated low bit doesn't leak into any flag.
        let tlv = HuaweiTLV().put(0x02, UInt8(0x01))
        let response = try SettingRelatedResponse(tlv: tlv)
        XCTAssertFalse(response.truSleepNewSync)
        XCTAssertFalse(response.rriNewSync)
        XCTAssertFalse(response.gpsNewSync)
    }

    func testSettingRelatedResponseDefaultsToFalseWhenTagMissing() throws {
        // Matches DeviceConfig.SettingRelated.Response's own field
        // initializers upstream, which only get overwritten inside an
        // `if this.tlv.contains(0x02)` guard.
        let tlv = HuaweiTLV().put(0x01)
        let response = try SettingRelatedResponse(tlv: tlv)
        XCTAssertFalse(response.truSleepNewSync)
        XCTAssertFalse(response.rriNewSync)
        XCTAssertFalse(response.gpsNewSync)
    }

    func testSettingRelatedResponseMemberwiseInit() {
        let response = SettingRelatedResponse(truSleepNewSync: true, rriNewSync: false, gpsNewSync: true)
        XCTAssertTrue(response.truSleepNewSync)
        XCTAssertFalse(response.rriNewSync)
        XCTAssertTrue(response.gpsNewSync)
    }
}
