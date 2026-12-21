// Antipode — tests for `SyncStateSequence.swift`.
// Licensed under the GNU Affero General Public License v3.0 or later.

import XCTest
@testable import AntipodeProtocol

final class SyncStateSequenceTests: XCTestCase {

    func testQueueIgnoresDuplicates() {
        var state = HuaweiSyncState()
        state.enqueue(.activity)
        state.enqueue(.workouts)
        state.enqueue(.activity)
        XCTAssertEqual(state.queue, [.activity, .workouts])
    }

    func testStartRefusedWhileAnythingRuns() {
        var state = HuaweiSyncState()
        _ = state.setP2pSync(true)
        XCTAssertFalse(state.startActivitySync())
        XCTAssertFalse(state.startWorkoutSync())
    }

    func testActivityStopIgnoresEcg() {
        var state = HuaweiSyncState()
        state.enqueue(.activity)
        XCTAssertTrue(state.startActivitySync())
        _ = state.setEcgSync(true)
        XCTAssertTrue(state.stopActivitySync())
        XCTAssertTrue(state.queue.isEmpty)
        XCTAssertEqual(state.updateState(), SyncStateEffects(clearBusy: false, signalFinished: false))
    }

    func testEcgStopIgnoresStress() {
        var state = HuaweiSyncState()
        state.enqueue(.activity)
        _ = state.setStressSync(true)
        _ = state.setEcgSync(true)
        XCTAssertTrue(state.setEcgSync(false))
    }

    func testWorkoutWaitsForEveryGpsDownload() {
        var state = HuaweiSyncState()
        state.enqueue(.workouts)
        XCTAssertTrue(state.startWorkoutSync())
        state.startGpsDownload()
        state.startGpsDownload()
        XCTAssertFalse(state.stopWorkoutSync())
        XCTAssertFalse(state.stopGpsDownload())
        XCTAssertTrue(state.stopGpsDownload())
        XCTAssertEqual(state.updateState(needSync: false), SyncStateEffects(clearBusy: true, signalFinished: false))
    }
}
