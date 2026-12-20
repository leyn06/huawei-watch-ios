// Antipode — an independent iOS client for Huawei wearables
//
// `HuaweiWorkoutSyncManager.java`'s own step-order/decision logic on
// top of `WorkoutPackets.swift` (service `0x17`): a queue of time
// ranges to sync, each yielding a list of individual workouts, each
// workout walked through six nested data stages (totals -> data ->
// pace -> swim segments -> SpO2 -> sections) before moving to the
// next workout, with a uniform three-strikes retry budget around
// almost every stage and a recursive "try a smaller time window"
// fallback when the watch can't answer for the one requested.
//
// This is the largest and most state-heavy manager ported in this
// project so far (~670 of its 1098 lines are this pure decision logic;
// the remaining ~360 are a block of `addWorkout*DataToDb` database
// writers at the end of the file, left out of scope exactly the way
// every other port here leaves out database/file I/O). Two things
// genuinely new here, not seen in any prior port:
//
// - **A database write that has to happen *between* a response and the
//   next request, not just alongside one.** Every other port's host
//   I/O is a side effect the caller can perform without the pure layer
//   waiting on its result. Here, `addWorkoutTotalsDataToDb` is
//   different: its return value (a database record id, or `nil` on
//   failure) is itself a precondition for deciding what happens next
//   (`nil` means abort; non-nil feeds every later stage). So
//   `afterWorkoutTotals` is split into two functions instead of one --
//   `afterWorkoutTotals` hands back the response for the caller to
//   store, and `afterWorkoutTotalsStored` resumes once that's done --
//   the only two-phase response handler in this file, and in this
//   project so far.
// - **A completion callback that fires from a *second*, unrelated
//   async operation.** `finishSingleWorkoutSync` doesn't move on to
//   the next workout itself -- it kicks off a GPS-file download (its
//   own async, host-driven operation, modeled here as the
//   `.beginGpsFilesDownload` action) and only resumes, via
//   `afterGpsFilesDownloaded`, once *that* finishes. `finishSingleWorkoutSync`
//   also triggers `HuaweiWorkoutGbParser`'s own parse-samples-into-a-
//   summary pass on the stored database rows -- host-side activity
//   parsing, out of scope the same way every other database read/write
//   in this file is.
//
// Every one of the seven wire-sending steps below wraps its own
// `doPerform()` in a `try`/`catch (IOException e)` that does the exact
// same thing on failure regardless of which step it was -- confirmed
// by reading all seven call sites directly, not assumed from the
// first one -- so, unlike `MusicSyncSequence.swift`'s genuinely
// per-stage-different send-failure fallbacks, this file models that
// with two shared functions, `afterSendException`/`afterSendTimeout`,
// rather than seven identical per-stage wrappers.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiWorkoutSyncManager.java
//     Copyright (C) 2026 Martin.JM
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - Limits

/// Upstream's `MAX_RETRIES`: for every packet known to be able to
/// return a watch-side error, this many retries are attempted before
/// moving on to the next step regardless.
public let workoutSyncMaxRetries = 3

/// Upstream's `MAX_SMALLER_TIMESLOT_DEPTH`.
///
/// **A confirmed comment/constant mismatch, transcribed as both are**:
/// upstream's own field declaration comments this as "if you draw a
/// tree from the smaller times we try, this is the max depth" and sets
/// it to `5`, but `finishSingleWorkoutSync`'s own decrementing comment
/// says "we reduce this by one, as it kinda forms a tree, where we
/// want the max depth to be **3**" -- two different numbers for the
/// same depth, confirmed by reading both comments directly from
/// source. The constant actually enforced by `syncSmallerTimeslot`'s
/// own guard is `5`; the `3` only ever appears in a comment, never in
/// code.
public let workoutSyncMaxSmallerTimeslotDepth = 5

// MARK: - State

/// Upstream's private `WorkoutSyncRequest` record.
public struct WorkoutTimeRange: Equatable {
    public var start: Int32
    public var end: Int32

    public init(start: Int32, end: Int32) {
        self.start = start
        self.end = end
    }
}

/// Upstream's own mutable instance fields for the whole sync dance.
///
/// Note on `resetState`: upstream's own `resetState()` clears
/// `syncRequests`/`workoutNumbersList`/`currentDatabaseId`/
/// `smallerTimeslotDepth`/`currentWorkoutMissingData` and nothing
/// else -- `currentRequest`/`currentWorkoutNumbers`/`currentNumber`/
/// `retryCounter` are deliberately left exactly as they were,
/// confirmed by reading `resetState` directly rather than assumed to
/// reset everything. This port's own `resetState` (private, below)
/// mirrors that exactly.
public struct WorkoutSyncState: Equatable {
    /// Upstream's `this.callback != null`, used both as the
    /// reentrancy guard in `performSync` and as "is a sync currently
    /// running at all" -- modeled as a plain flag here since the
    /// actual callback object is the caller's own, not state this
    /// port needs to carry.
    public var isSyncing: Bool = false
    /// Upstream's `syncRequests` queue.
    public var queuedRequests: [WorkoutTimeRange] = []
    /// Upstream's `currentSyncRequest`.
    public var currentRequest: WorkoutTimeRange?
    public var smallerTimeslotDepth: Int = 0
    /// Upstream's `workoutNumbersList`.
    public var workoutNumbersList: [WorkoutNumbersEntry] = []
    /// Upstream's `currentWorkoutNumbers`.
    public var currentWorkoutNumbers: WorkoutNumbersEntry?
    /// Upstream's `currentDatabaseId`: the host-assigned database
    /// record id for the workout currently being synced, supplied by
    /// the caller once it has performed the (out-of-scope) database
    /// write `afterWorkoutTotals` asks for.
    public var currentDatabaseId: Int64?
    /// Upstream's `currentNumber`: the shared paging cursor used
    /// across the data/pace/swim-segments/SpO2/sections stages.
    public var currentNumber: Int = 0
    public var retryCounter: Int = 0
    /// Upstream's `currentWorkoutMissingData`.
    public var currentWorkoutMissingData: Bool = false

    public init() {}
}

// MARK: - Actions

/// One outgoing wire message (or host-side async trigger) this manager
/// can decide on.
public enum WorkoutSyncAction: Equatable {
    case requestWorkoutCount(start: Int32, end: Int32)
    case requestWorkoutTotals(workoutNumber: Int16)
    /// `supportsNewSteps` stands in for `support.getDeviceState().
    /// isSupportsWorkoutNewSteps()`.
    case requestWorkoutData(workoutNumber: Int16, dataNumber: Int16, supportsNewSteps: Bool)
    case requestWorkoutPace(workoutNumber: Int16, paceNumber: Int16)
    case requestWorkoutSwimSegments(workoutNumber: Int16, segmentNumber: Int16)
    case requestWorkoutSpO2(workoutNumber: Int16, spO2Number: Int16)
    case requestWorkoutSections(workoutNumber: Int16, additionalDataNumber: Int16)
    /// Upstream's `supportProvider.downloadWorkoutGpsFiles(workoutNumber,
    /// databaseId, this::syncNextWorkout)` -- an async, host-driven
    /// operation (not a single wire message this project models) whose
    /// *completion* the caller reports back via
    /// `WorkoutSyncSequence.afterGpsFilesDownloaded`.
    case beginGpsFilesDownload(workoutNumber: Int16, databaseId: Int64)
}

/// Upstream's `WorkoutSyncCallback` interface. `dataWasSkipped` stands
/// in for upstream's own conditional `dataSkippedToast()` call
/// (`if (this.currentWorkoutMissingData) dataSkippedToast();`), which
/// both `handleException`/`handleTimeout` perform before actually
/// invoking the callback -- an Android `Toast`, out of scope the usual
/// way, but the *decision* of whether one is warranted is pure logic,
/// so it rides along as a plain flag instead of being silently
/// dropped.
public enum WorkoutSyncCallback: Equatable {
    case syncComplete
    case handleTimeout(dataWasSkipped: Bool)
    case handleException(dataWasSkipped: Bool)
}

/// What a successful data/pace/swim-segments/SpO2/sections response
/// asks the caller to persist -- upstream's own `addWorkout*DataToDb`
/// calls, each reduced to exactly the arguments it was given, with the
/// database write itself left to the caller the same way every other
/// database operation in this project is.
public enum WorkoutSyncStorageRequest: Equatable {
    case workoutData(databaseId: Int64, dataList: [WorkoutDataSample])
    case workoutPace(databaseId: Int64, blocks: [WorkoutPaceBlock], paceNumber: Int16)
    case workoutSwimSegments(databaseId: Int64, blocks: [WorkoutSwimSegmentsBlock], segmentNumber: Int16)
    case workoutSpO2(databaseId: Int64, blocks: [WorkoutSpO2Block], number: Int16)
    case workoutSections(databaseId: Int64, blocks: [WorkoutSectionsBlock], number: Int16)
}

/// What `performSync` decides.
public enum PerformSyncOutcome: Equatable {
    /// Upstream's reentrancy guard: a sync was already running, so the
    /// *new* request is dropped outright (never queued alongside the
    /// active one) and the caller should invoke its own
    /// `handleException()` for this attempt -- `state` is returned
    /// completely unchanged.
    case rejected
    case started(action: WorkoutSyncAction)
}

// MARK: - Step functions

public enum WorkoutSyncSequence {
    /// Upstream's private `resetState`. Deliberately leaves
    /// `currentRequest`/`currentWorkoutNumbers`/`currentNumber`/
    /// `retryCounter` untouched -- see `WorkoutSyncState`'s own doc
    /// comment above.
    private static func resetState(_ state: WorkoutSyncState) -> WorkoutSyncState {
        var state = state
        state.isSyncing = false
        state.queuedRequests = []
        state.workoutNumbersList = []
        state.currentDatabaseId = nil
        state.smallerTimeslotDepth = 0
        state.currentWorkoutMissingData = false
        return state
    }

    /// Upstream's `performSync`. `startTime` stands in for
    /// `getStartTimeFromDb()` (a database read of the last synced
    /// workout's end time, out of scope) and `nowEpochSeconds` for
    /// `System.currentTimeMillis() / 1000`.
    public static func performSync(
        _ state: WorkoutSyncState,
        startTime: Int32,
        nowEpochSeconds: Int32
    ) -> (state: WorkoutSyncState, outcome: PerformSyncOutcome) {
        guard !state.isSyncing else {
            return (state, .rejected)
        }
        var state = state
        state.isSyncing = true
        state.queuedRequests.append(WorkoutTimeRange(start: startTime, end: nowEpochSeconds))
        let (nextState, _, action) = syncNextFromQueue(state)
        guard let action else {
            // Unreachable: the queue was just appended to above, so
            // syncNextFromQueue can only take its "pop and request
            // count" branch here, never its "queue empty" one.
            return (nextState, .rejected)
        }
        return (nextState, .started(action: action))
    }

    /// Upstream's private `syncNextFromQueue`.
    public static func syncNextFromQueue(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?) {
        guard !state.queuedRequests.isEmpty else {
            return (resetState(state), .syncComplete, nil)
        }
        var state = state
        let request = state.queuedRequests.removeFirst()
        state.currentRequest = request
        return (state, nil, .requestWorkoutCount(start: request.start, end: request.end))
    }

    /// Upstream's private `handleWorkoutCount`.
    public static func afterWorkoutCount(
        _ state: WorkoutSyncState,
        response: WorkoutCountResponse
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?) {
        if response.error != nil {
            return syncSmallerTimeslot(state)
        }
        // Upstream also checks `packet.workoutNumbers == null` here --
        // structurally unreachable in this port, since
        // WorkoutCountResponse.workoutNumbers is always a (possibly
        // empty) array, never an optional.
        if response.count == 0 {
            return (resetState(state), .syncComplete, nil)
        }
        guard Int(response.count) == response.workoutNumbers.count else {
            return syncSmallerTimeslot(state)
        }
        var state = state
        // "Has to be sorted for the timestamp-based sync stat that we
        // use" -- upstream's own comment.
        state.workoutNumbersList = response.workoutNumbers.sorted { $0.workoutNumber < $1.workoutNumber }
        return syncNextWorkout(state)
    }

    /// Upstream's private `syncSmallerTimeslot`.
    public static func syncSmallerTimeslot(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?) {
        guard state.smallerTimeslotDepth < workoutSyncMaxSmallerTimeslotDepth else {
            // Upstream calls `handleException(null)` (which itself
            // calls `resetState()`) and then calls `resetState()` a
            // *second* time immediately after, confirmed directly
            // from source -- a harmless redundancy (resetState is
            // idempotent), not reproduced as a literal double reset
            // here since doing so would have no observable effect in
            // a pure function.
            return (resetState(state), .handleException(dataWasSkipped: state.currentWorkoutMissingData), nil)
        }
        guard let request = state.currentRequest else {
            // Structurally unreachable: this is only ever reached
            // after syncNextFromQueue has set currentRequest.
            return (state, nil, nil)
        }
        var state = state
        state.smallerTimeslotDepth += 1
        let half = request.start + (request.end - request.start) / 2
        state.queuedRequests.append(WorkoutTimeRange(start: request.start, end: half))
        state.queuedRequests.append(WorkoutTimeRange(start: half + 1, end: request.end))
        return syncNextFromQueue(state)
    }

    /// Upstream's private `syncNextWorkout`.
    public static func syncNextWorkout(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?) {
        guard !state.workoutNumbersList.isEmpty else {
            return syncNextFromQueue(state)
        }
        var state = state
        let workoutNumbers = state.workoutNumbersList.removeFirst()
        state.currentWorkoutNumbers = workoutNumbers
        state.retryCounter = 0
        state.currentWorkoutMissingData = false
        return (state, nil, syncWorkoutTotals(state))
    }

    /// Upstream's private `syncWorkoutTotals`.
    public static func syncWorkoutTotals(_ state: WorkoutSyncState) -> WorkoutSyncAction? {
        guard let workoutNumbers = state.currentWorkoutNumbers else {
            return nil // structurally unreachable
        }
        return .requestWorkoutTotals(workoutNumber: workoutNumbers.workoutNumber)
    }

    /// Upstream's private `handleWorkoutTotals`, up to (but not
    /// including) its own `addWorkoutTotalsDataToDb` call -- see
    /// `afterWorkoutTotalsStored` below for the rest. `pendingStorage`
    /// is non-nil exactly on the success path, carrying the response
    /// the caller must now store; `event`/`action` are nil whenever
    /// `pendingStorage` isn't, and vice versa.
    public static func afterWorkoutTotals(
        _ state: WorkoutSyncState,
        response: WorkoutTotalsResponse
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?, pendingStorage: WorkoutTotalsResponse?) {
        if response.error != nil {
            var state = state
            if state.retryCounter >= workoutSyncMaxRetries {
                state.retryCounter = 0
                let (nextState, event, action) = syncNextWorkout(state)
                return (nextState, event, action, nil)
            }
            state.retryCounter += 1
            return (state, nil, syncWorkoutTotals(state), nil)
        }
        var state = state
        state.retryCounter = 0

        // Upstream's own asymmetry, confirmed from source: unlike the
        // data/pace/swim-segments identity mismatches further down
        // (which retry a bounded number of times, then give up and
        // move on), a workout-number mismatch here goes straight to a
        // full `handleException` with no retry at all.
        guard response.number == state.currentWorkoutNumbers?.workoutNumber else {
            return (resetState(state), .handleException(dataWasSkipped: state.currentWorkoutMissingData), nil, nil)
        }

        return (state, nil, nil, response)
    }

    /// Upstream's own `addWorkoutTotalsDataToDb(packet)` call and its
    /// following `null` check, split out of `afterWorkoutTotals` above
    /// because the actual database write is host I/O this project
    /// takes no part in -- the caller performs it (using the
    /// `WorkoutTotalsResponse` `afterWorkoutTotals` handed back as
    /// `pendingStorage`) and reports the resulting record id here. The
    /// only two-phase response handler in this file.
    /// Note on the return shape: unlike every step before this one,
    /// none of the functions from here through `finishSingleWorkoutSync`
    /// ever produce a `WorkoutSyncCallback` event (`syncComplete`/
    /// `handleTimeout`/`handleException`) -- the sync is still running,
    /// just moving to the next data stage or the next workout. What
    /// they *can* produce, only once, right at the bottom of this
    /// chain, is `finishSingleWorkoutSync`'s own `dataWasSkipped` flag
    /// (upstream's conditional `dataSkippedToast()`), which has nowhere
    /// else to surface except by riding back up through every
    /// intermediate call -- a workout with (for instance) zero pace
    /// samples and zero everything-after-that can reach
    /// `finishSingleWorkoutSync` in a single tail-call chain from any
    /// of the stages below. So `event: WorkoutSyncCallback?` is dropped
    /// from this group's return type in favor of `dataWasSkipped: Bool`,
    /// which defaults to `false` and only ever becomes meaningful at
    /// that one bottom call.
    public static func afterWorkoutTotalsStored(
        _ state: WorkoutSyncState,
        databaseId: Int64?,
        supportsNewSteps: Bool
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let databaseId else {
            return (resetState(state), .handleException(dataWasSkipped: state.currentWorkoutMissingData), nil, false)
        }
        var state = state
        state.currentDatabaseId = databaseId
        state.currentNumber = 0
        let (nextState, action, dataWasSkipped) = syncData(state, supportsNewSteps: supportsNewSteps)
        return (nextState, nil, action, dataWasSkipped)
    }

    /// Upstream's private `syncData`.
    public static func syncData(
        _ state: WorkoutSyncState,
        supportsNewSteps: Bool
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers else {
            return (state, nil, false) // structurally unreachable
        }
        guard state.currentNumber < Int(workoutNumbers.dataCount) else {
            var state = state
            state.currentNumber = 0
            return syncPace(state)
        }
        let action = WorkoutSyncAction.requestWorkoutData(
            workoutNumber: workoutNumbers.workoutNumber,
            dataNumber: Int16(truncatingIfNeeded: state.currentNumber),
            supportsNewSteps: supportsNewSteps
        )
        return (state, action, false)
    }

    /// Upstream's private `handleData`.
    public static func afterWorkoutData(
        _ state: WorkoutSyncState,
        response: WorkoutDataResponse,
        supportsNewSteps: Bool
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, storageRequest: WorkoutSyncStorageRequest?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers, let databaseId = state.currentDatabaseId else {
            return (state, nil, nil, false) // structurally unreachable
        }
        let hasError = response.error != nil
            || response.workoutNumber != workoutNumbers.workoutNumber
            || Int(response.dataNumber) != state.currentNumber
        if hasError {
            var state = state
            if state.retryCounter >= workoutSyncMaxRetries {
                state.currentWorkoutMissingData = true
                state.currentNumber += 1
                state.retryCounter = 0
            } else {
                state.retryCounter += 1
            }
            let (nextState, action, dataWasSkipped) = syncData(state, supportsNewSteps: supportsNewSteps)
            return (nextState, action, nil, dataWasSkipped)
        }
        var state = state
        state.retryCounter = 0
        let storageRequest = WorkoutSyncStorageRequest.workoutData(databaseId: databaseId, dataList: response.dataList)
        state.currentNumber += 1
        let (nextState, action, dataWasSkipped) = syncData(state, supportsNewSteps: supportsNewSteps)
        return (nextState, action, storageRequest, dataWasSkipped)
    }

    /// Upstream's private `syncPace`.
    public static func syncPace(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers else {
            return (state, nil, false) // structurally unreachable
        }
        guard state.currentNumber < Int(workoutNumbers.paceCount) else {
            var state = state
            state.currentNumber = 0
            return syncSwimSegments(state)
        }
        let action = WorkoutSyncAction.requestWorkoutPace(
            workoutNumber: workoutNumbers.workoutNumber,
            paceNumber: Int16(truncatingIfNeeded: state.currentNumber)
        )
        return (state, action, false)
    }

    /// Upstream's private `handlePace`.
    public static func afterWorkoutPace(
        _ state: WorkoutSyncState,
        response: WorkoutPaceResponse
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, storageRequest: WorkoutSyncStorageRequest?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers, let databaseId = state.currentDatabaseId else {
            return (state, nil, nil, false) // structurally unreachable
        }
        let hasError = response.error != nil
            || response.workoutNumber != workoutNumbers.workoutNumber
            || Int(response.paceNumber) != state.currentNumber
        if hasError {
            var state = state
            if state.retryCounter >= workoutSyncMaxRetries {
                state.currentWorkoutMissingData = true
                state.currentNumber += 1
                state.retryCounter = 0
            } else {
                state.retryCounter += 1
            }
            let (nextState, action, dataWasSkipped) = syncPace(state)
            return (nextState, action, nil, dataWasSkipped)
        }
        var state = state
        state.retryCounter = 0
        let storageRequest = WorkoutSyncStorageRequest.workoutPace(
            databaseId: databaseId, blocks: response.blocks, paceNumber: response.paceNumber
        )
        state.currentNumber += 1
        let (nextState, action, dataWasSkipped) = syncPace(state)
        return (nextState, action, storageRequest, dataWasSkipped)
    }

    /// Upstream's private `syncSwimSegments`.
    public static func syncSwimSegments(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers else {
            return (state, nil, false) // structurally unreachable
        }
        guard state.currentNumber < Int(workoutNumbers.segmentsCount) else {
            var state = state
            state.currentNumber = 0
            return syncSpO2(state)
        }
        let action = WorkoutSyncAction.requestWorkoutSwimSegments(
            workoutNumber: workoutNumbers.workoutNumber,
            segmentNumber: Int16(truncatingIfNeeded: state.currentNumber)
        )
        return (state, action, false)
    }

    /// Upstream's private `handleSwimSegment`.
    public static func afterWorkoutSwimSegments(
        _ state: WorkoutSyncState,
        response: WorkoutSwimSegmentsResponse
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, storageRequest: WorkoutSyncStorageRequest?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers, let databaseId = state.currentDatabaseId else {
            return (state, nil, nil, false) // structurally unreachable
        }
        let hasError = response.error != nil
            || response.workoutNumber != workoutNumbers.workoutNumber
            || Int(response.segmentNumber) != state.currentNumber
        if hasError {
            var state = state
            if state.retryCounter >= workoutSyncMaxRetries {
                state.currentWorkoutMissingData = true
                state.currentNumber += 1
                state.retryCounter = 0
            } else {
                state.retryCounter += 1
            }
            let (nextState, action, dataWasSkipped) = syncSwimSegments(state)
            return (nextState, action, nil, dataWasSkipped)
        }
        var state = state
        state.retryCounter = 0
        let storageRequest = WorkoutSyncStorageRequest.workoutSwimSegments(
            databaseId: databaseId, blocks: response.blocks, segmentNumber: response.segmentNumber
        )
        state.currentNumber += 1
        let (nextState, action, dataWasSkipped) = syncSwimSegments(state)
        return (nextState, action, storageRequest, dataWasSkipped)
    }

    /// Upstream's private `syncSpO2`.
    public static func syncSpO2(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers else {
            return (state, nil, false) // structurally unreachable
        }
        guard state.currentNumber < Int(workoutNumbers.spO2Count) else {
            var state = state
            state.currentNumber = 0
            return syncSections(state)
        }
        let action = WorkoutSyncAction.requestWorkoutSpO2(
            workoutNumber: workoutNumbers.workoutNumber,
            spO2Number: Int16(truncatingIfNeeded: state.currentNumber)
        )
        return (state, action, false)
    }

    /// Upstream's private `handleSpO2`.
    ///
    /// **A real asymmetry, confirmed from source, not an omission
    /// here**: unlike `handleData`/`handlePace`/`handleSwimSegment`
    /// above, this handler never checks the response's own identity
    /// against `currentWorkoutNumbers`/`currentNumber` at all -- only
    /// `packet.error` gates the retry path. `WorkoutSpO2Response`
    /// doesn't even carry a `workoutNumber` field upstream to check
    /// against (only the still-unexplained `spO2Number1`/
    /// `spO2Number2` pair, themselves never compared to `currentNumber`
    /// either) -- so there is no missing check being added back here,
    /// only upstream's own choice not to validate this response the
    /// way it validates the three before it.
    public static func afterWorkoutSpO2(
        _ state: WorkoutSyncState,
        response: WorkoutSpO2Response
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, storageRequest: WorkoutSyncStorageRequest?, dataWasSkipped: Bool) {
        guard let databaseId = state.currentDatabaseId else {
            return (state, nil, nil, false) // structurally unreachable
        }
        if response.error != nil {
            var state = state
            if state.retryCounter >= workoutSyncMaxRetries {
                state.currentWorkoutMissingData = true
                state.currentNumber += 1
                state.retryCounter = 0
            } else {
                state.retryCounter += 1
            }
            let (nextState, action, dataWasSkipped) = syncSpO2(state)
            return (nextState, action, nil, dataWasSkipped)
        }
        var state = state
        state.retryCounter = 0
        let storageRequest = WorkoutSyncStorageRequest.workoutSpO2(
            databaseId: databaseId,
            blocks: response.blocks,
            number: Int16(truncatingIfNeeded: state.currentNumber)
        )
        state.currentNumber += 1
        let (nextState, action, dataWasSkipped) = syncSpO2(state)
        return (nextState, action, storageRequest, dataWasSkipped)
    }

    /// Upstream's private `syncSections`.
    public static func syncSections(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers else {
            return (state, nil, false) // structurally unreachable
        }
        guard state.currentNumber < Int(workoutNumbers.sectionsCount) else {
            var state = state
            state.currentNumber = 0
            return finishSingleWorkoutSync(state)
        }
        let action = WorkoutSyncAction.requestWorkoutSections(
            workoutNumber: workoutNumbers.workoutNumber,
            additionalDataNumber: Int16(truncatingIfNeeded: state.currentNumber)
        )
        return (state, action, false)
    }

    /// Upstream's private `handleSections`. Like `handleSpO2` above,
    /// never checks response identity (`WorkoutSectionsResponse`'s
    /// `workoutId`/`number` fields are read but never compared against
    /// `currentWorkoutNumbers`/`currentNumber`) -- confirmed from
    /// source, not an omission here.
    ///
    /// **A genuinely special-cased error code, confirmed from
    /// source**: `0x0001E079` short-circuits straight past the retry
    /// budget (`|| packet.error == 0x0001E079`, evaluated regardless of
    /// `retryCounter`) and is logged as "this seems to be normal"
    /// rather than as a failure -- and, unlike the ordinary
    /// retries-exceeded path, does *not* set `currentWorkoutMissingData`,
    /// since upstream doesn't consider this section genuinely missing
    /// when this specific code comes back.
    public static func afterWorkoutSections(
        _ state: WorkoutSyncState,
        response: WorkoutSectionsResponse
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, storageRequest: WorkoutSyncStorageRequest?, dataWasSkipped: Bool) {
        guard let databaseId = state.currentDatabaseId else {
            return (state, nil, nil, false) // structurally unreachable
        }
        if let error = response.error {
            var state = state
            if state.retryCounter >= workoutSyncMaxRetries || error == 0x0001_E079 {
                if error != 0x0001_E079 {
                    state.currentWorkoutMissingData = true
                }
                state.currentNumber += 1
                state.retryCounter = 0
            } else {
                state.retryCounter += 1
            }
            let (nextState, action, dataWasSkipped) = syncSections(state)
            return (nextState, action, nil, dataWasSkipped)
        }
        var state = state
        state.retryCounter = 0
        let storageRequest = WorkoutSyncStorageRequest.workoutSections(
            databaseId: databaseId,
            blocks: response.blocks,
            number: Int16(truncatingIfNeeded: state.currentNumber)
        )
        state.currentNumber += 1
        let (nextState, action, dataWasSkipped) = syncSections(state)
        return (nextState, action, storageRequest, dataWasSkipped)
    }

    /// Upstream's private `finishSingleWorkoutSync`, minus its own
    /// `HuaweiWorkoutGbParser(...).parseWorkout(currentDatabaseId)`
    /// call -- host-side parsing of the just-stored raw samples into
    /// an activity summary, out of scope the same way every other
    /// database read/write in this file is; the caller is expected to
    /// run that itself once this step's `.beginGpsFilesDownload`
    /// action is issued, since upstream performs it synchronously
    /// right alongside kicking off the GPS download.
    ///
    /// See `workoutSyncMaxSmallerTimeslotDepth`'s own doc comment for
    /// the confirmed comment/constant mismatch on the decrement below.
    public static func finishSingleWorkoutSync(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, action: WorkoutSyncAction?, dataWasSkipped: Bool) {
        guard let workoutNumbers = state.currentWorkoutNumbers, let databaseId = state.currentDatabaseId else {
            return (state, nil, false) // structurally unreachable
        }
        var state = state
        let dataWasSkipped = state.currentWorkoutMissingData
        state.smallerTimeslotDepth -= 1
        let action = WorkoutSyncAction.beginGpsFilesDownload(workoutNumber: workoutNumbers.workoutNumber, databaseId: databaseId)
        return (state, action, dataWasSkipped)
    }

    /// Upstream's own `this::syncNextWorkout` method reference, passed
    /// as `downloadWorkoutGpsFiles`'s completion callback: the GPS-file
    /// download (and whatever upload/merge work it does on the host
    /// side; out of scope here) finishes asynchronously, and only
    /// *then* does the sync actually move on to the next workout --
    /// `finishSingleWorkoutSync`'s own `.beginGpsFilesDownload` action
    /// is not itself "the next step"; this function is.
    public static func afterGpsFilesDownloaded(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback?, action: WorkoutSyncAction?) {
        syncNextWorkout(state)
    }

    /// Upstream attaches a separate `.onException` lambda to each of
    /// the seven request builders (`getWorkoutCountRequest`,
    /// `getWorkoutTotalsRequest`, `getWorkoutDataRequest`,
    /// `getWorkoutPaceRequest`, `getWorkoutSwimSegmentsRequest`,
    /// `getWorkoutSpO2Request`, `getWorkoutSectionsRequest`), but every
    /// one of them logs a slightly different message and then calls
    /// this exact same shared `handleException(e)` -- confirmed by
    /// reading all seven call sites directly, not assumed from the
    /// first one. Consolidated into one function here rather than
    /// seven identical wrappers; applies equally whether the
    /// exception came from a genuinely synchronous send failure or
    /// from `performSync`'s own very first `requestWorkoutCount`.
    public static func afterSendException(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback, action: WorkoutSyncAction?) {
        (resetState(state), .handleException(dataWasSkipped: state.currentWorkoutMissingData), nil)
    }

    /// Same consolidation as `afterSendException` above, for the seven
    /// `.onTimeout` lambdas.
    public static func afterSendTimeout(
        _ state: WorkoutSyncState
    ) -> (state: WorkoutSyncState, event: WorkoutSyncCallback, action: WorkoutSyncAction?) {
        (resetState(state), .handleTimeout(dataWasSkipped: state.currentWorkoutMissingData), nil)
    }
}
