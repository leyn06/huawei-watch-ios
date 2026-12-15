// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// No upstream JUnit test file exists for `DeviceConfig.SupportedCommands`.
// Test vectors below were computed independently with a Python TLV
// encoder that implements the real VarInt length scheme (see TLV.swift's
// `VarInt`) rather than assuming single-byte lengths.

import XCTest
@testable import AntipodeProtocol

final class SupportedCommandsPacketsTests: XCTestCase {

    func testCommandId() {
        XCTAssertEqual(SupportedCommandsResponse.commandId, 0x03)
    }

    func testTableHasFortyThreeKnownServices() {
        XCTAssertEqual(supportedCommandsPerService.count, 43)
    }

    func testTableOmitsServicesUpstreamSkipsOrComments() {
        // Explicitly-skipped (no `put(...)` line at all) and the one
        // upstream disabled via a commented-out `put(...)` line.
        for skipped: UInt8 in [0x0E, 0x1C, 0x1E, 0x1F, 0x21, 0x28, 0x29, 0x2C, 0x2F, 0x31] {
            XCTAssertNil(supportedCommandsPerService[skipped], "service 0x\(String(format: "%02X", skipped)) should be absent")
        }
    }

    func testTableDeviceConfigEntryMatchesUpstreamExactly() {
        XCTAssertEqual(
            supportedCommandsPerService[0x01],
            [0x04, 0x07, 0x08, 0x09, 0x0A, 0x0D, 0x0E, 0x10, 0x11, 0x12, 0x13, 0x14, 0x1B, 0x1A, 0x1D, 0x21, 0x22, 0x23, 0x24, 0x29, 0x2A, 0x2B, 0x32, 0x2E, 0x31, 0x30, 0x35, 0x36, 0x37, 0x2F]
        )
    }

    func testTableFitnessDataEntryKeepsUpstreamsOutOfOrderTrailingBytes() {
        // Upstream's own list ends `..., 0x29, 0x06, 0x1F` -- not sorted.
        // Kept exactly, not "fixed" into ascending order.
        XCTAssertEqual(
            supportedCommandsPerService[0x07],
            [0x01, 0x03, 0x05, 0x07, 0x08, 0x09, 0x0A, 0x0E, 0x10, 0x13, 0x16, 0x15, 0x17, 0x18, 0x1B, 0x1C, 0x1D, 0x1E, 0x21, 0x22, 0x23, 0x24, 0x25, 0x28, 0x29, 0x06, 0x1F]
        )
    }

    func testParseSingleEntry() throws {
        // service 0x02 (Notifications), known = [0x01,0x04,0x05,0x06,0x07,0x08],
        // bitmap = [0,1,0,1,1,0] -> selects 0x04, 0x06, 0x07.
        let tlv = try HuaweiTLV().parse([
            0x81, 0x0B, 0x02, 0x01, 0x02, 0x04, 0x06, 0x00, 0x01, 0x00, 0x01, 0x01, 0x00,
        ])
        let entries = try SupportedCommandsResponse.parse(tlv)
        XCTAssertEqual(entries, [SupportedCommandsEntry(service: 0x02, commands: [0x04, 0x06, 0x07])])
    }

    func testParseMultipleEntries() throws {
        // service 0x04 (Calls), known = [0x01], bitmap = [1] -> [0x01]
        // service 0x08 (Alarms), known = [0x01,0x02,0x03], bitmap = [0,0,1] -> [0x03]
        let tlv = try HuaweiTLV().parse([
            0x81, 0x0E,
            0x02, 0x01, 0x04,
            0x04, 0x01, 0x01,
            0x02, 0x01, 0x08,
            0x04, 0x03, 0x00, 0x00, 0x01,
        ])
        let entries = try SupportedCommandsResponse.parse(tlv)
        XCTAssertEqual(entries, [
            SupportedCommandsEntry(service: 0x04, commands: [0x01]),
            SupportedCommandsEntry(service: 0x08, commands: [0x03]),
        ])
    }

    func testParseThrowsBitmapBeforeService() throws {
        let tlv = try HuaweiTLV().parse([0x81, 0x03, 0x04, 0x01, 0x01])
        XCTAssertThrowsError(try SupportedCommandsResponse.parse(tlv)) { error in
            XCTAssertEqual(error as? SupportedCommandsListError, .bitmapBeforeService)
        }
    }

    func testParseThrowsUnknownTag() throws {
        let tlv = try HuaweiTLV().parse([0x81, 0x03, 0x05, 0x01, 0x00])
        XCTAssertThrowsError(try SupportedCommandsResponse.parse(tlv)) { error in
            XCTAssertEqual(error as? SupportedCommandsListError, .unknownTag(0x05))
        }
    }

    func testParseThrowsEmptyWhenContainerHasNoElements() throws {
        let tlv = try HuaweiTLV().parse([0x81, 0x00])
        XCTAssertThrowsError(try SupportedCommandsResponse.parse(tlv)) { error in
            XCTAssertEqual(error as? SupportedCommandsListError, .empty)
        }
    }

    func testParseThrowsUnknownServiceForServiceNotInTable() throws {
        let tlv = try HuaweiTLV().parse([0x81, 0x06, 0x02, 0x01, 0xFF, 0x04, 0x01, 0x01])
        XCTAssertThrowsError(try SupportedCommandsResponse.parse(tlv)) { error in
            XCTAssertEqual(error as? SupportedCommandsListError, .unknownService(0xFF))
        }
    }

    func testParseThrowsBitmapIndexOutOfRangeWhenBitmapLongerThanKnownList() throws {
        // service 0x05 has exactly one known command, but the bitmap here has two bytes.
        let tlv = try HuaweiTLV().parse([0x81, 0x07, 0x02, 0x01, 0x05, 0x04, 0x02, 0x00, 0x01])
        XCTAssertThrowsError(try SupportedCommandsResponse.parse(tlv)) { error in
            XCTAssertEqual(
                error as? SupportedCommandsListError,
                .bitmapIndexOutOfRange(service: 0x05, bitmapLength: 2, knownCommandCount: 1)
            )
        }
    }

    func testParseThrowsMissingTagWhenNo0x81Container() {
        XCTAssertThrowsError(try SupportedCommandsResponse.parse(HuaweiTLV()))
    }
}
