// Antipode — an independent iOS client for Huawei wearables
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiSyncState.java
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// Which syncs are running and what is still queued. Upstream calls
// `fetchRecodedDataFromQueue()` and then `updateState()` inside each
// stop method; because the fetch can start a new sync synchronously,
// the order matters. So every stop method returns whether to fetch the
// next queued type, and the caller does that *before* `updateState`.

public enum QueuedSync: Equatable {
    case activity, workouts
}

public struct SyncStateEffects: Equatable {
    /// Clear the device's busy indicator.
    public var clearBusy: Bool
    /// Tell the app that activity data has finished arriving.
    public var signalFinished: Bool
}

public struct HuaweiSyncState: Equatable {
    public private(set) var queue: [QueuedSync] = []
    public private(set) var activity = false
    public private(set) var p2p = false
    public private(set) var stress = false
    public private(set) var ecg = false
    public private(set) var workout = false
    public private(set) var gpsDownloads = 0

    public init() {}

    public var isActive: Bool {
        activity || p2p || stress || ecg || workout || gpsDownloads != 0
    }

    public var currentQueued: QueuedSync? { queue.first }

    public mutating func enqueue(_ sync: QueuedSync) {
        if !queue.contains(sync) { queue.append(sync) }
    }

    /// `false` if any sync at all is already running.
    public mutating func startActivitySync() -> Bool {
        if isActive { return false }
        activity = true
        return true
    }

    /// Like `startActivitySync`; on `true` the caller also shows the
    /// busy indicator, as upstream does only for workouts here.
    public mutating func startWorkoutSync() -> Bool {
        if isActive { return false }
        workout = true
        return true
    }

    // The four "activity" flags each wait on a different set of the
    // others before dequeuing. Kept exactly as upstream has them.

    /// Ignores `ecg`.
    public mutating func stopActivitySync() -> Bool {
        activity = false
        return dequeue(.activity, when: !p2p && !stress)
    }

    public mutating func setP2pSync(_ running: Bool) -> Bool {
        p2p = running
        return dequeue(.activity, when: !running && !activity && !stress && !ecg)
    }

    public mutating func setStressSync(_ running: Bool) -> Bool {
        stress = running
        return dequeue(.activity, when: !running && !activity && !p2p && !ecg)
    }

    /// Ignores `stress`.
    public mutating func setEcgSync(_ running: Bool) -> Bool {
        ecg = running
        return dequeue(.activity, when: !running && !activity && !p2p)
    }

    public mutating func stopWorkoutSync() -> Bool {
        workout = false
        return dequeue(.workouts, when: gpsDownloads == 0)
    }

    public mutating func startGpsDownload() {
        gpsDownloads += 1
    }

    public mutating func stopGpsDownload() -> Bool {
        gpsDownloads -= 1
        return dequeue(.workouts, when: gpsDownloads == 0 && !workout)
    }

    public func updateState(needSync: Bool = true) -> SyncStateEffects {
        SyncStateEffects(clearBusy: !isActive, signalFinished: !isActive && needSync)
    }

    private mutating func dequeue(_ sync: QueuedSync, when condition: Bool) -> Bool {
        guard condition else { return false }
        queue.removeAll { $0 == sync }
        return true
    }
}
