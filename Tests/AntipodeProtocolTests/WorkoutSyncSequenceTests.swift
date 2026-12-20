import XCTest
@testable import AntipodeProtocol

final class WorkoutSyncSequenceTests: XCTestCase {
    // MARK: - Fixtures

    private func makeWorkoutNumbers(_ n: Int16, dataCount: Int16 = 0, paceCount: Int16 = 0, segmentsCount: Int16 = 0, spO2Count: Int16 = 0, sectionsCount: Int16 = 0) -> WorkoutNumbersEntry {
        WorkoutNumbersEntry(
            rawData: [],
            workoutNumber: n,
            dataCount: dataCount,
            paceCount: paceCount,
            segmentsCount: segmentsCount,
            spO2Count: spO2Count,
            sectionsCount: sectionsCount,
            trajectoriesData: 0,
            divingData: 0
        )
    }

    // MARK: - performSync

    func testPerformSyncStartsWhenNotAlreadySyncing() {
        let state = WorkoutSyncState()
        let (next, outcome) = WorkoutSyncSequence.performSync(state, startTime: 100, nowEpochSeconds: 200)
        XCTAssertTrue(next.isSyncing)
        XCTAssertEqual(outcome, .started(action: .requestWorkoutCount(start: 100, end: 200)))
    }

    func testPerformSyncRejectsWhenAlreadySyncing() {
        var state = WorkoutSyncState()
        state.isSyncing = true
        let (next, outcome) = WorkoutSyncSequence.performSync(state, startTime: 100, nowEpochSeconds: 200)
        XCTAssertEqual(outcome, .rejected)
        XCTAssertEqual(next, state)
    }

    // MARK: - syncNextFromQueue

    func testSyncNextFromQueuePopsAndRequestsCount() {
        var state = WorkoutSyncState()
        state.queuedRequests = [WorkoutTimeRange(start: 1, end: 2), WorkoutTimeRange(start: 3, end: 4)]
        let (next, event, action) = WorkoutSyncSequence.syncNextFromQueue(state)
        XCTAssertNil(event)
        XCTAssertEqual(action, .requestWorkoutCount(start: 1, end: 2))
        XCTAssertEqual(next.currentRequest, WorkoutTimeRange(start: 1, end: 2))
        XCTAssertEqual(next.queuedRequests, [WorkoutTimeRange(start: 3, end: 4)])
    }

    func testSyncNextFromQueueCompletesSyncWhenEmpty() {
        var state = WorkoutSyncState()
        state.isSyncing = true
        state.smallerTimeslotDepth = 2
        state.currentWorkoutMissingData = true
        let (next, event, action) = WorkoutSyncSequence.syncNextFromQueue(state)
        XCTAssertEqual(event, .syncComplete)
        XCTAssertNil(action)
        XCTAssertFalse(next.isSyncing)
        XCTAssertEqual(next.smallerTimeslotDepth, 0)
        XCTAssertFalse(next.currentWorkoutMissingData)
        // currentRequest/currentWorkoutNumbers/currentNumber/retryCounter
        // are deliberately left untouched by resetState -- confirmed
        // from source.
        XCTAssertEqual(next.currentRequest, state.currentRequest)
    }

    // MARK: - afterWorkoutCount

    func testAfterWorkoutCountTriesSmallerTimeslotOnError() {
        var state = WorkoutSyncState()
        state.currentRequest = WorkoutTimeRange(start: 0, end: 100)
        let response = WorkoutCountResponse(error: 1, count: 0, workoutNumbers: [])
        let (next, event, action) = WorkoutSyncSequence.afterWorkoutCount(state, response: response)
        XCTAssertNil(event)
        XCTAssertEqual(action, .requestWorkoutCount(start: 0, end: 50))
        XCTAssertEqual(next.smallerTimeslotDepth, 1)
    }

    func testAfterWorkoutCountCompletesWhenCountIsZero() {
        let state = WorkoutSyncState()
        let response = WorkoutCountResponse(error: nil, count: 0, workoutNumbers: [])
        let (next, event, action) = WorkoutSyncSequence.afterWorkoutCount(state, response: response)
        XCTAssertEqual(event, .syncComplete)
        XCTAssertNil(action)
        XCTAssertFalse(next.isSyncing)
    }

    func testAfterWorkoutCountTriesSmallerTimeslotWhenCountMismatchesListSize() {
        var state = WorkoutSyncState()
        state.currentRequest = WorkoutTimeRange(start: 0, end: 100)
        let response = WorkoutCountResponse(error: nil, count: 3, workoutNumbers: [makeWorkoutNumbers(1)])
        let (_, event, action) = WorkoutSyncSequence.afterWorkoutCount(state, response: response)
        XCTAssertNil(event)
        XCTAssertEqual(action, .requestWorkoutCount(start: 0, end: 50))
    }

    func testAfterWorkoutCountSortsByWorkoutNumberAndStartsFirstWorkout() {
        let state = WorkoutSyncState()
        let response = WorkoutCountResponse(
            error: nil,
            count: 2,
            workoutNumbers: [makeWorkoutNumbers(9), makeWorkoutNumbers(3)]
        )
        let (next, event, action) = WorkoutSyncSequence.afterWorkoutCount(state, response: response)
        XCTAssertNil(event)
        XCTAssertEqual(action, .requestWorkoutTotals(workoutNumber: 3))
        XCTAssertEqual(next.workoutNumbersList.map(\.workoutNumber), [9])
        XCTAssertEqual(next.currentWorkoutNumbers?.workoutNumber, 3)
    }

    // MARK: - syncSmallerTimeslot

    func testSyncSmallerTimeslotSplitsRangeInHalfAndRequeues() {
        var state = WorkoutSyncState()
        state.currentRequest = WorkoutTimeRange(start: 0, end: 101)
        let (next, event, action) = WorkoutSyncSequence.syncSmallerTimeslot(state)
        XCTAssertNil(event)
        XCTAssertEqual(next.smallerTimeslotDepth, 1)
        // Both halves are queued, but syncNextFromQueue immediately pops
        // the first one to become the new currentRequest/action, so only
        // the second half is left waiting in the queue.
        XCTAssertEqual(next.queuedRequests, [WorkoutTimeRange(start: 51, end: 101)])
        XCTAssertEqual(action, .requestWorkoutCount(start: 0, end: 50))
    }

    func testSyncSmallerTimeslotGivesUpAtMaxDepth() {
        var state = WorkoutSyncState()
        state.currentRequest = WorkoutTimeRange(start: 0, end: 100)
        state.smallerTimeslotDepth = workoutSyncMaxSmallerTimeslotDepth
        state.currentWorkoutMissingData = true
        let (next, event, action) = WorkoutSyncSequence.syncSmallerTimeslot(state)
        XCTAssertEqual(event, .handleException(dataWasSkipped: true))
        XCTAssertNil(action)
        XCTAssertFalse(next.isSyncing)
        XCTAssertEqual(next.smallerTimeslotDepth, 0)
    }

    // MARK: - syncNextWorkout

    func testSyncNextWorkoutAdvancesToNextFromListAndResetsPerWorkoutState() {
        var state = WorkoutSyncState()
        state.workoutNumbersList = [makeWorkoutNumbers(5), makeWorkoutNumbers(6)]
        state.retryCounter = 2
        state.currentWorkoutMissingData = true
        let (next, event, action) = WorkoutSyncSequence.syncNextWorkout(state)
        XCTAssertNil(event)
        XCTAssertEqual(action, .requestWorkoutTotals(workoutNumber: 5))
        XCTAssertEqual(next.currentWorkoutNumbers?.workoutNumber, 5)
        XCTAssertEqual(next.workoutNumbersList.map(\.workoutNumber), [6])
        XCTAssertEqual(next.retryCounter, 0)
        XCTAssertFalse(next.currentWorkoutMissingData)
    }

    func testSyncNextWorkoutFallsThroughToQueueWhenListExhausted() {
        var state = WorkoutSyncState()
        state.isSyncing = true
        let (next, event, action) = WorkoutSyncSequence.syncNextWorkout(state)
        XCTAssertEqual(event, .syncComplete)
        XCTAssertNil(action)
        XCTAssertFalse(next.isSyncing)
    }

    // MARK: - afterWorkoutTotals / afterWorkoutTotalsStored

    func testAfterWorkoutTotalsRetriesOnErrorBelowMaxRetries() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(7)
        state.retryCounter = 1
        let response = WorkoutTotalsResponse.stub(error: 1, number: 7)
        let (next, event, action, pending) = WorkoutSyncSequence.afterWorkoutTotals(state, response: response)
        XCTAssertNil(event)
        XCTAssertNil(pending)
        XCTAssertEqual(action, .requestWorkoutTotals(workoutNumber: 7))
        XCTAssertEqual(next.retryCounter, 2)
    }

    func testAfterWorkoutTotalsMovesOnAfterMaxRetries() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(7)
        state.workoutNumbersList = [makeWorkoutNumbers(8)]
        state.retryCounter = workoutSyncMaxRetries
        let response = WorkoutTotalsResponse.stub(error: 1, number: 7)
        let (next, event, action, pending) = WorkoutSyncSequence.afterWorkoutTotals(state, response: response)
        XCTAssertNil(event)
        XCTAssertNil(pending)
        XCTAssertEqual(action, .requestWorkoutTotals(workoutNumber: 8))
        XCTAssertEqual(next.currentWorkoutNumbers?.workoutNumber, 8)
        XCTAssertEqual(next.retryCounter, 0)
    }

    func testAfterWorkoutTotalsAbortsImmediatelyOnWorkoutNumberMismatchNoRetry() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(7)
        state.retryCounter = 0
        let response = WorkoutTotalsResponse.stub(error: nil, number: 999)
        let (next, event, action, pending) = WorkoutSyncSequence.afterWorkoutTotals(state, response: response)
        // Unlike the data/pace/swim-segments identity mismatches,
        // this is a straight-to-exception abort with no retry budget
        // consulted at all.
        XCTAssertEqual(event, .handleException(dataWasSkipped: false))
        XCTAssertNil(action)
        XCTAssertNil(pending)
        XCTAssertFalse(next.isSyncing)
    }

    func testAfterWorkoutTotalsHandsBackResponseForStorageOnSuccess() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(7)
        let response = WorkoutTotalsResponse.stub(error: nil, number: 7)
        let (_, event, action, pending) = WorkoutSyncSequence.afterWorkoutTotals(state, response: response)
        XCTAssertNil(event)
        XCTAssertNil(action)
        XCTAssertEqual(pending, response)
    }

    func testAfterWorkoutTotalsStoredAbortsWhenDatabaseWriteFails() {
        let state = WorkoutSyncState()
        let (next, event, action, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutTotalsStored(state, databaseId: nil, supportsNewSteps: false)
        XCTAssertEqual(event, .handleException(dataWasSkipped: false))
        XCTAssertNil(action)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertFalse(next.isSyncing)
    }

    func testAfterWorkoutTotalsStoredBeginsDataSyncOnSuccess() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(7, dataCount: 2)
        state.currentNumber = 5 // stale cursor from a previous workout
        let (next, event, action, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutTotalsStored(state, databaseId: 42, supportsNewSteps: true)
        XCTAssertNil(event)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(next.currentDatabaseId, 42)
        XCTAssertEqual(next.currentNumber, 0)
        XCTAssertEqual(action, .requestWorkoutData(workoutNumber: 7, dataNumber: 0, supportsNewSteps: true))
    }

    func testAfterWorkoutTotalsStoredSurfacesDataWasSkippedWhenEveryStageIsImmediatelyExhausted() {
        // A workout with zero samples in every stage cascades, in one
        // call, straight from syncData through to
        // finishSingleWorkoutSync -- the one place that produces a
        // real dataWasSkipped value, here threaded all the way back
        // out through afterWorkoutTotalsStored itself.
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(7, dataCount: 0, paceCount: 0, segmentsCount: 0, spO2Count: 0, sectionsCount: 0)
        state.currentWorkoutMissingData = true
        let (_, event, action, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutTotalsStored(state, databaseId: 42, supportsNewSteps: false)
        XCTAssertNil(event)
        XCTAssertTrue(dataWasSkipped)
        XCTAssertEqual(action, .beginGpsFilesDownload(workoutNumber: 7, databaseId: 42))
    }

    // MARK: - syncData / afterWorkoutData

    func testSyncDataRequestsNextFrame() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, dataCount: 10)
        state.currentNumber = 3
        let (_, action, dataWasSkipped) = WorkoutSyncSequence.syncData(state, supportsNewSteps: true)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(action, .requestWorkoutData(workoutNumber: 1, dataNumber: 3, supportsNewSteps: true))
    }

    func testSyncDataAdvancesToPaceWhenDataCountExhausted() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, dataCount: 3, paceCount: 5)
        state.currentNumber = 3
        let (next, action, dataWasSkipped) = WorkoutSyncSequence.syncData(state, supportsNewSteps: false)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(next.currentNumber, 0)
        XCTAssertEqual(action, .requestWorkoutPace(workoutNumber: 1, paceNumber: 0))
    }

    func testAfterWorkoutDataRetriesOnIdentityMismatch() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, dataCount: 10)
        state.currentDatabaseId = 5
        state.currentNumber = 2
        state.retryCounter = 0
        let response = WorkoutDataResponse.stub(error: nil, workoutNumber: 1, dataNumber: 999, dataList: [])
        let (next, action, storage, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutData(state, response: response, supportsNewSteps: false)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertNil(storage)
        XCTAssertEqual(next.retryCounter, 1)
        XCTAssertEqual(action, .requestWorkoutData(workoutNumber: 1, dataNumber: 2, supportsNewSteps: false))
    }

    func testAfterWorkoutDataMarksMissingAndAdvancesAfterMaxRetries() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, dataCount: 10)
        state.currentDatabaseId = 5
        state.currentNumber = 2
        state.retryCounter = workoutSyncMaxRetries
        let response = WorkoutDataResponse.stub(error: 1, workoutNumber: 1, dataNumber: 2, dataList: [])
        let (next, action, storage, _) = WorkoutSyncSequence.afterWorkoutData(state, response: response, supportsNewSteps: false)
        XCTAssertNil(storage)
        XCTAssertTrue(next.currentWorkoutMissingData)
        XCTAssertEqual(next.currentNumber, 3)
        XCTAssertEqual(next.retryCounter, 0)
        XCTAssertEqual(action, .requestWorkoutData(workoutNumber: 1, dataNumber: 3, supportsNewSteps: false))
    }

    func testAfterWorkoutDataStoresAndAdvancesOnSuccess() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, dataCount: 10)
        state.currentDatabaseId = 5
        state.currentNumber = 2
        state.retryCounter = 2
        let sample = WorkoutDataSample()
        let response = WorkoutDataResponse.stub(error: nil, workoutNumber: 1, dataNumber: 2, dataList: [sample])
        let (next, action, storage, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutData(state, response: response, supportsNewSteps: true)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(storage, .workoutData(databaseId: 5, dataList: [sample]))
        XCTAssertEqual(next.currentNumber, 3)
        XCTAssertEqual(next.retryCounter, 0)
        XCTAssertEqual(action, .requestWorkoutData(workoutNumber: 1, dataNumber: 3, supportsNewSteps: true))
    }

    // MARK: - syncPace / afterWorkoutPace

    func testSyncPaceAdvancesToSwimSegmentsWhenExhausted() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, paceCount: 0, segmentsCount: 4)
        let (next, action, _) = WorkoutSyncSequence.syncPace(state)
        XCTAssertEqual(next.currentNumber, 0)
        XCTAssertEqual(action, .requestWorkoutSwimSegments(workoutNumber: 1, segmentNumber: 0))
    }

    func testAfterWorkoutPaceStoresAndAdvancesOnSuccess() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, paceCount: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 1
        let response = WorkoutPaceResponse(error: nil, workoutNumber: 1, paceNumber: 1, blocks: [])
        let (next, action, storage, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutPace(state, response: response)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(storage, .workoutPace(databaseId: 9, blocks: [], paceNumber: 1))
        XCTAssertEqual(next.currentNumber, 2)
        XCTAssertEqual(action, .requestWorkoutPace(workoutNumber: 1, paceNumber: 2))
    }

    // MARK: - syncSwimSegments / afterWorkoutSwimSegments

    func testSyncSwimSegmentsAdvancesToSpO2WhenExhausted() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, segmentsCount: 0, spO2Count: 2)
        let (next, action, _) = WorkoutSyncSequence.syncSwimSegments(state)
        XCTAssertEqual(next.currentNumber, 0)
        XCTAssertEqual(action, .requestWorkoutSpO2(workoutNumber: 1, spO2Number: 0))
    }

    func testAfterWorkoutSwimSegmentsStoresAndAdvancesOnSuccess() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, segmentsCount: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 0
        let response = WorkoutSwimSegmentsResponse(error: nil, workoutNumber: 1, segmentNumber: 0, blocks: [])
        let (next, action, storage, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutSwimSegments(state, response: response)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(storage, .workoutSwimSegments(databaseId: 9, blocks: [], segmentNumber: 0))
        XCTAssertEqual(next.currentNumber, 1)
        XCTAssertEqual(action, .requestWorkoutSwimSegments(workoutNumber: 1, segmentNumber: 1))
    }

    // MARK: - syncSpO2 / afterWorkoutSpO2 (no identity validation, by design)

    func testSyncSpO2AdvancesToSectionsWhenExhausted() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, spO2Count: 0, sectionsCount: 2)
        let (next, action, _) = WorkoutSyncSequence.syncSpO2(state)
        XCTAssertEqual(next.currentNumber, 0)
        XCTAssertEqual(action, .requestWorkoutSections(workoutNumber: 1, additionalDataNumber: 0))
    }

    func testAfterWorkoutSpO2NeverValidatesIdentityOnlyError() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, spO2Count: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 2
        // WorkoutSpO2Response carries no workoutNumber at all, and its
        // own spO2Number1/spO2Number2 pair is never compared against
        // currentNumber upstream -- a response that would fail the
        // identity checks every sibling stage performs still succeeds
        // here, by design.
        let response = WorkoutSpO2Response(error: nil, spO2Number1: 999, spO2Number2: 999, blocks: [])
        let (next, action, storage, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutSpO2(state, response: response)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(storage, .workoutSpO2(databaseId: 9, blocks: [], number: 2))
        XCTAssertEqual(next.currentNumber, 3)
        XCTAssertEqual(action, .requestWorkoutSpO2(workoutNumber: 1, spO2Number: 3))
    }

    func testAfterWorkoutSpO2RetriesOnError() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, spO2Count: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 2
        state.retryCounter = 0
        let response = WorkoutSpO2Response(error: 1, spO2Number1: 0, spO2Number2: 0, blocks: [])
        let (next, action, storage, _) = WorkoutSyncSequence.afterWorkoutSpO2(state, response: response)
        XCTAssertNil(storage)
        XCTAssertEqual(next.retryCounter, 1)
        XCTAssertEqual(action, .requestWorkoutSpO2(workoutNumber: 1, spO2Number: 2))
    }

    // MARK: - syncSections / afterWorkoutSections

    func testSyncSectionsFinishesWorkoutWhenExhausted() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, sectionsCount: 0)
        state.currentDatabaseId = 77
        let (next, action, dataWasSkipped) = WorkoutSyncSequence.syncSections(state)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(next.currentNumber, 0)
        XCTAssertEqual(action, .beginGpsFilesDownload(workoutNumber: 1, databaseId: 77))
    }

    func testSyncSectionsSurfacesDataWasSkippedFromFinishSingleWorkoutSync() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, sectionsCount: 0)
        state.currentDatabaseId = 77
        state.currentWorkoutMissingData = true
        let (_, _, dataWasSkipped) = WorkoutSyncSequence.syncSections(state)
        XCTAssertTrue(dataWasSkipped)
    }

    func testAfterWorkoutSectionsSpecialCasedErrorSkipsMissingDataFlag() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, sectionsCount: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 1
        state.retryCounter = 0 // below max -- but 0x0001E079 still short-circuits
        let response = WorkoutSectionsResponse(error: 0x0001_E079, workoutId: 1, number: 1, blocks: [])
        let (next, action, storage, _) = WorkoutSyncSequence.afterWorkoutSections(state, response: response)
        XCTAssertNil(storage)
        XCTAssertFalse(next.currentWorkoutMissingData)
        XCTAssertEqual(next.currentNumber, 2)
        XCTAssertEqual(next.retryCounter, 0)
        XCTAssertEqual(action, .requestWorkoutSections(workoutNumber: 1, additionalDataNumber: 2))
    }

    func testAfterWorkoutSectionsOrdinaryErrorSetsMissingDataOnlyAfterMaxRetries() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, sectionsCount: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 1
        state.retryCounter = workoutSyncMaxRetries
        let response = WorkoutSectionsResponse(error: 1, workoutId: 1, number: 1, blocks: [])
        let (next, action, storage, _) = WorkoutSyncSequence.afterWorkoutSections(state, response: response)
        XCTAssertNil(storage)
        XCTAssertTrue(next.currentWorkoutMissingData)
        XCTAssertEqual(next.currentNumber, 2)
        XCTAssertEqual(action, .requestWorkoutSections(workoutNumber: 1, additionalDataNumber: 2))
    }

    func testAfterWorkoutSectionsOrdinaryErrorJustRetriesBelowMaxRetries() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, sectionsCount: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 1
        state.retryCounter = 0
        let response = WorkoutSectionsResponse(error: 1, workoutId: 1, number: 1, blocks: [])
        let (next, action, storage, _) = WorkoutSyncSequence.afterWorkoutSections(state, response: response)
        XCTAssertNil(storage)
        XCTAssertFalse(next.currentWorkoutMissingData)
        XCTAssertEqual(next.currentNumber, 1)
        XCTAssertEqual(next.retryCounter, 1)
        XCTAssertEqual(action, .requestWorkoutSections(workoutNumber: 1, additionalDataNumber: 1))
    }

    func testAfterWorkoutSectionsStoresAndAdvancesOnSuccess() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(1, sectionsCount: 5)
        state.currentDatabaseId = 9
        state.currentNumber = 1
        let response = WorkoutSectionsResponse(error: nil, workoutId: 1, number: 1, blocks: [])
        let (next, action, storage, dataWasSkipped) = WorkoutSyncSequence.afterWorkoutSections(state, response: response)
        XCTAssertFalse(dataWasSkipped)
        XCTAssertEqual(storage, .workoutSections(databaseId: 9, blocks: [], number: 1))
        XCTAssertEqual(next.currentNumber, 2)
        XCTAssertEqual(action, .requestWorkoutSections(workoutNumber: 1, additionalDataNumber: 2))
    }

    // MARK: - finishSingleWorkoutSync / afterGpsFilesDownloaded

    func testFinishSingleWorkoutSyncBeginsGpsDownloadAndDecrementsDepth() {
        var state = WorkoutSyncState()
        state.currentWorkoutNumbers = makeWorkoutNumbers(4)
        state.currentDatabaseId = 55
        state.smallerTimeslotDepth = 2
        state.currentWorkoutMissingData = true
        let (next, action, dataWasSkipped) = WorkoutSyncSequence.finishSingleWorkoutSync(state)
        XCTAssertTrue(dataWasSkipped)
        XCTAssertEqual(next.smallerTimeslotDepth, 1)
        XCTAssertEqual(action, .beginGpsFilesDownload(workoutNumber: 4, databaseId: 55))
    }

    func testAfterGpsFilesDownloadedMovesToNextWorkout() {
        var state = WorkoutSyncState()
        state.workoutNumbersList = [makeWorkoutNumbers(2)]
        let (next, event, action) = WorkoutSyncSequence.afterGpsFilesDownloaded(state)
        XCTAssertNil(event)
        XCTAssertEqual(action, .requestWorkoutTotals(workoutNumber: 2))
        XCTAssertEqual(next.currentWorkoutNumbers?.workoutNumber, 2)
    }

    // MARK: - afterSendException / afterSendTimeout (shared across all 7 requests)

    func testAfterSendExceptionResetsAndSignalsDataSkippedWhenApplicable() {
        var state = WorkoutSyncState()
        state.isSyncing = true
        state.currentWorkoutMissingData = true
        let (next, event, action) = WorkoutSyncSequence.afterSendException(state)
        XCTAssertEqual(event, .handleException(dataWasSkipped: true))
        XCTAssertNil(action)
        XCTAssertFalse(next.isSyncing)
    }

    func testAfterSendTimeoutResetsAndSignalsNoDataSkippedWhenNotApplicable() {
        var state = WorkoutSyncState()
        state.isSyncing = true
        state.currentWorkoutMissingData = false
        let (next, event, action) = WorkoutSyncSequence.afterSendTimeout(state)
        XCTAssertEqual(event, .handleTimeout(dataWasSkipped: false))
        XCTAssertNil(action)
        XCTAssertFalse(next.isSyncing)
    }
}

// MARK: - Test-only stubs for response types whose full initializers
// carry many fields not relevant to this file's decision logic. Field
// order and defaults mirror WorkoutPackets.swift's own `0x7F`
// error-branch literal construction exactly, with `error`/the
// identity field overridden per test.

private extension WorkoutTotalsResponse {
    static func stub(error: Int32?, number: Int16) -> WorkoutTotalsResponse {
        WorkoutTotalsResponse(
            error: error.map(Int.init), rawData: [], number: number, status: -1,
            startTime: 0, endTime: 0, calories: -1, distance: -1, stepCount: -1,
            totalTime: -1, elevationGain: nil, minHeartRatePeak: 0, maxHeartRatePeak: 0,
            workoutLoad: 0, workoutAerobicEffect: 0, maxMET: 0, recoveryTime: 0,
            duration: -1, type: -1, swimType: -1, strokes: -1, avgStrokeRate: -1,
            poolLength: -1, laps: -1, avgSwolf: -1, elevationLoss: nil, maxAltitude: nil,
            minAltitude: nil, workoutAnaerobicEffect: -1, hrZoneType: -1,
            runPaceZone1Min: -1, runPaceZone2Min: -1, runPaceZone3Min: -1,
            runPaceZone4Min: -1, runPaceZone5Min: -1, runPaceZone5Max: -1,
            runPaceZone1Time: -1, runPaceZone2Time: -1, runPaceZone3Time: -1,
            runPaceZone4Time: -1, runPaceZone5Time: -1, longestStreak: -1, tripped: -1,
            algType: 0, trainingPoints: -1, recoveryHeartRates: nil, additionalValues: [:]
        )
    }
}

private extension WorkoutDataResponse {
    static func stub(error: Int32?, workoutNumber: Int16, dataNumber: Int16, dataList: [WorkoutDataSample]) -> WorkoutDataResponse {
        WorkoutDataResponse(
            error: error.map(Int.init),
            workoutNumber: workoutNumber,
            dataNumber: dataNumber,
            rawHeader: [],
            rawData: [],
            innerBitmap: 0,
            innerDataLength: 0,
            header: nil,
            dataList: dataList
        )
    }
}
