// Antipode — tests for `UnsolicitedSequence.swift`.
// Licensed under the GNU Affero General Public License v3.0 or later.

import XCTest
@testable import AntipodeProtocol

final class UnsolicitedSequenceTests: XCTestCase {

    func testKindSorting() {
        XCTAssertEqual(UnsolicitedSequence.kind(serviceId: 0x0B, commandId: 0x01), .findPhone)
        XCTAssertEqual(UnsolicitedSequence.kind(serviceId: 0x28, commandId: 0x08), .fileUpload)
        XCTAssertNil(UnsolicitedSequence.kind(serviceId: 0x28, commandId: 0x06))
        XCTAssertNil(UnsolicitedSequence.kind(serviceId: 0x7E, commandId: 0x01))
    }

    func testDoNotDisturbWindow() {
        let day = DoNotDisturbSettings(mode: .scheduled, start: 100, end: 200)
        XCTAssertTrue(day.isActive(now: 150))
        XCTAssertFalse(day.isActive(now: 201))
        let overnight = DoNotDisturbSettings(mode: .scheduled, start: 80_000, end: 20_000)
        XCTAssertFalse(overnight.isActive(now: 85_000))
        XCTAssertFalse(overnight.isActive(now: 10_000))
        XCTAssertFalse(DoNotDisturbSettings(mode: .automatic).isActive(now: 86_370))
    }

    func testFindPhone() {
        let dnd = DoNotDisturbSettings(mode: .automatic)
        XCTAssertEqual(UnsolicitedSequence.findPhone(
            start: true, setting: .off, silenceDuringDnd: false, dnd: dnd, now: 0), [])
        XCTAssertEqual(UnsolicitedSequence.findPhone(
            start: true, setting: .on, silenceDuringDnd: true, dnd: dnd, now: 0), [])
        XCTAssertEqual(UnsolicitedSequence.findPhone(
            start: false, setting: .timed(seconds: 30), silenceDuringDnd: false, dnd: dnd, now: 0),
            [.stopRingingAfter(seconds: 30), .stopRinging])
    }

    func testMusicStatus() {
        XCTAssertEqual(UnsolicitedSequence.musicStatus(1), [])
        XCTAssertEqual(UnsolicitedSequence.musicStatus(-1).count, 2)
    }

    func testMusicControlTooLoudSkipsAcknowledgement() {
        var event = MusicControlButtonEvent()
        event.buttonPresent = true
        event.button = .play
        event.volumePresent = true
        event.volume = 20
        XCTAssertEqual(
            UnsolicitedSequence.musicControl(event, minimumVolume: 0, maximumVolume: 15),
            [.pressMusicButton(.play)])
        XCTAssertEqual(
            UnsolicitedSequence.musicControl(event, minimumVolume: nil, maximumVolume: 25),
            [.pressMusicButton(.play), .setVolume(20), .acknowledgeMusic(command: .control),
             .sendMusicInfo(afterMilliseconds: 100)])
    }

    func testCallsAndSmallDecisions() {
        XCTAssertEqual(UnsolicitedSequence.callAnswer(.callAccept, acceptEnabled: false, rejectEnabled: true), [])
        XCTAssertEqual(UnsolicitedSequence.callAnswer(.callReject, acceptEnabled: false, rejectEnabled: true), [.rejectCall])
        XCTAssertEqual(UnsolicitedSequence.phoneInfo(isAck: true), [])
        XCTAssertEqual(UnsolicitedSequence.appStatus(0x69), [.requestAppList])
        XCTAssertEqual(UnsolicitedSequence.appStatus(0x01), [])
    }
}
