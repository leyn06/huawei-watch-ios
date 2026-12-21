// Antipode — tests for `WatchfaceSequence.swift`.
// Licensed under the GNU Affero General Public License v3.0 or later.

import XCTest
@testable import AntipodeProtocol

final class WatchfaceSequenceTests: XCTestCase {

    private let info = InstalledWatchfaceInfo(fileName: "123456789", version: "1.0.0", type: 1)

    func testResolution() {
        XCTAssertTrue(WatchfaceResolution.isValid(themeVersion: "HWHD09", screenResolution: "466*466"))
        XCTAssertFalse(WatchfaceResolution.isValid(themeVersion: "HWHD09", screenResolution: "454*454"))
        XCTAssertFalse(WatchfaceResolution.isValid(themeVersion: "none", screenResolution: "0x0"))
        XCTAssertEqual(WatchfaceResolution.screen(themeVersion: "none"), "0x0")
    }

    func testUUIDRoundTrip() throws {
        let uuid = try XCTUnwrap(WatchfaceIdentifier.uuid(fromId: "123456789"))
        XCTAssertEqual(uuid.uuidString, "12345678-9FFF-FFFF-FFFF-FFFFFFFFFFFF")
        XCTAssertEqual(WatchfaceIdentifier.id(from: uuid), "123456789")
    }

    func testUUIDRejectsNonHex() {
        XCTAssertNil(WatchfaceIdentifier.uuid(fromId: "not-hex"))
    }

    func testIdDropsGenuineFDigits() throws {
        let uuid = try XCTUnwrap(WatchfaceIdentifier.uuid(fromId: "1f2"))
        XCTAssertEqual(WatchfaceIdentifier.id(from: uuid), "12")
    }

    func testRandomName() {
        XCTAssertEqual(WatchfaceIdentifier.randomName(value: 42), "000000042_1.0.0")
    }

    func testListThenNamesPublishes() throws {
        let (state, action) = WatchfaceSequence.afterList(WatchfaceState(), installed: [info])
        XCTAssertEqual(action, .requestNames([info]))
        let (_, publish) = WatchfaceSequence.afterNames(state, names: [:])
        let uuid = try XCTUnwrap(WatchfaceIdentifier.uuid(fromId: "123456789"))
        XCTAssertEqual(publish, .publish([WatchfaceListEntry(uuid: uuid, name: nil)]))
    }

    func testOneBadFileNameAbortsWholeList() {
        let bad = InstalledWatchfaceInfo(fileName: "zz", version: "1", type: 0)
        let (state, _) = WatchfaceSequence.afterList(WatchfaceState(), installed: [info, bad])
        XCTAssertNil(WatchfaceSequence.afterNames(state, names: [:]).action)
    }

    func testOperationUsesInstalledVersion() throws {
        var state = WatchfaceState()
        state.installed = [info]
        let uuid = try XCTUnwrap(WatchfaceIdentifier.uuid(fromId: "123456789"))
        XCTAssertEqual(
            WatchfaceSequence.operation(state, uuid: uuid, code: .delete),
            .sendOperation(fileName: "123456789_1.0.0", operation: .delete))
        XCTAssertEqual(WatchfaceSequence.afterOperation(), .requestList)
    }

    func testUnknownWatchfaceProducesRejectedFileName() throws {
        let uuid = try XCTUnwrap(WatchfaceIdentifier.uuid(fromId: "123"))
        XCTAssertEqual(
            WatchfaceSequence.operation(WatchfaceState(), uuid: uuid, code: .active),
            .sendOperation(fileName: "123_", operation: .active))
        XCTAssertThrowsError(try WatchfaceOperationRequest.payload(fileName: "123_", operation: .active))
    }
}
