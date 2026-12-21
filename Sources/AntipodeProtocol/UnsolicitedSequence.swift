// Antipode — an independent iOS client for Huawei wearables
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/AsynchronousResponse.java
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// What to do with a message the watch sends on its own. `kind` sorts a
// packet by service and command id; the functions below port the
// decisions that live in upstream's handler itself. Kinds without a
// function here are forwarded to another manager or need no decision.
// Upstream ignores every unsolicited message until the session key is
// set; that check stays with the caller.

public enum UnsolicitedKind: Equatable {
    case findPhone, musicStatus, musicControl, musicFileInfo, callAnswer
    case phoneInfo, menstrualModifyTime, weatherRequest, gpsStatus
    case fileUpload, watchfaceConfirm, cameraRemote, appStatus, p2p
    case ephemerisOperator, ephemerisUpload, batteryChanged
    case notificationReply, permissionCheck, dataSync, ota
    case incomingFileDownload
}

/// The user's find-phone preference.
public enum FindPhoneSetting: Equatable {
    case off
    case on
    case timed(seconds: Int)
}

public struct DoNotDisturbSettings: Equatable {
    public enum Mode: Equatable { case off, automatic, scheduled }
    public var mode: Mode
    /// Seconds since midnight.
    public var start: Int
    public var end: Int
    /// The preference for today's weekday (upstream default `true`).
    public var enabledToday: Bool

    public init(mode: Mode = .off, start: Int = 0, end: Int = 23 * 3600 + 59 * 60, enabledToday: Bool = true) {
        self.mode = mode
        self.start = start
        self.end = end
        self.enabledToday = enabledToday
    }

    /// As upstream, a window that crosses midnight is never active.
    public func isActive(now: Int) -> Bool {
        guard mode != .off else { return false }
        let from = mode == .automatic ? 0 : start
        let to = mode == .automatic ? 23 * 3600 + 59 * 60 : end
        if from > now || to < now { return false }
        return enabledToday
    }
}

public enum UnsolicitedAction: Equatable {
    case startRinging
    case stopRinging
    case stopRingingAfter(seconds: Int)
    case acknowledgeMusic(command: MusicControlCommand)
    case sendMusicInfo(afterMilliseconds: Int)
    case pressMusicButton(MusicControlButton)
    case setVolume(Int8)
    case answerCall
    case rejectCall
    case requestPhoneInfo
    case confirmWatchface(fileName: String)
    case activateWatchface(fileName: String)
    case requestAppList
}

public enum UnsolicitedSequence {
    public static func kind(serviceId: UInt8, commandId: UInt8) -> UnsolicitedKind? {
        switch (serviceId, commandId) {
        case (0x01, 0x10): return .phoneInfo
        case (0x01, 0x27): return .batteryChanged
        case (0x01, 0x29): return .cameraRemote
        case (0x01, 0x38): return .permissionCheck
        case (0x02, 0x10): return .notificationReply
        case (0x04, 0x01): return .callAnswer
        case (0x09, 0x03), (0x09, 0x05), (0x09, 0x06), (0x09, 0x07), (0x09, 0x0F): return .ota
        case (0x0B, 0x01): return .findPhone
        case (0x0F, 0x04): return .weatherRequest
        case (0x18, 0x02): return .gpsStatus
        case (0x1C, 0x01...0x06): return .ephemerisUpload
        case (0x1F, 0x01): return .ephemerisOperator
        case (0x25, 0x01): return .musicStatus
        case (0x25, 0x03): return .musicControl
        case (0x25, 0x09): return .musicFileInfo
        case (0x27, 0x05): return .watchfaceConfirm
        case (0x28, 0x02...0x05), (0x28, 0x07...0x08): return .fileUpload
        case (0x2A, 0x02): return .appStatus
        case (0x2C, 0x07): return .incomingFileDownload
        case (0x32, 0x02): return .menstrualModifyTime
        case (0x34, 0x01): return .p2p
        case (0x37, 0x01...0x04): return .dataSync
        default: return nil
        }
    }

    /// A timed setting schedules the automatic stop even when the
    /// message itself says stop, as upstream does.
    public static func findPhone(
        start: Bool, setting: FindPhoneSetting, silenceDuringDnd: Bool,
        dnd: DoNotDisturbSettings, now: Int
    ) -> [UnsolicitedAction] {
        if setting == .off || (silenceDuringDnd && dnd.isActive(now: now)) { return [] }
        var actions: [UnsolicitedAction] = []
        if case let .timed(seconds) = setting, seconds > 0 {
            actions.append(.stopRingingAfter(seconds: seconds))
        }
        actions.append(start ? .startRinging : .stopRinging)
        return actions
    }

    public static func musicStatus(_ status: Int32) -> [UnsolicitedAction] {
        guard status == -1 || status == 0x000186A0 else { return [] }
        return [.acknowledgeMusic(command: .musicStatusResponse), .sendMusicInfo(afterMilliseconds: 0)]
    }

    /// An out-of-range volume returns early: no acknowledgement, though
    /// a button in the same message has already been acted on.
    /// `minimumVolume` is `nil` where the platform can't report one.
    public static func musicControl(
        _ event: MusicControlButtonEvent, minimumVolume: Int?, maximumVolume: Int
    ) -> [UnsolicitedAction] {
        var actions: [UnsolicitedAction] = []
        if event.buttonPresent, let button = event.button, button != .unknown {
            actions.append(.pressMusicButton(button))
        }
        if event.volumePresent {
            let volume = Int8(bitPattern: event.volume)
            if Int(volume) > maximumVolume { return actions }
            if let minimumVolume, Int(volume) < minimumVolume { return actions }
            actions.append(.setVolume(volume))
        }
        if event.buttonPresent || event.volumePresent {
            actions.append(.acknowledgeMusic(command: .control))
            actions.append(.sendMusicInfo(afterMilliseconds: 100))
        }
        return actions
    }

    public static func callAnswer(
        _ answer: CallAnswerAction, acceptEnabled: Bool, rejectEnabled: Bool
    ) -> [UnsolicitedAction] {
        switch answer {
        case .callAccept: return acceptEnabled ? [.answerCall] : []
        case .callReject: return rejectEnabled ? [.rejectCall] : []
        case .unknown: return []
        }
    }

    public static func phoneInfo(isAck: Bool) -> [UnsolicitedAction] {
        isAck ? [] : [.requestPhoneInfo]
    }

    public static func watchfaceConfirm(_ result: WatchfaceConfirmResult) -> [UnsolicitedAction] {
        var actions: [UnsolicitedAction] = [.confirmWatchface(fileName: result.fileName)]
        if result.reportType == 0x02 {
            actions.append(.activateWatchface(fileName: result.fileName))
        }
        return actions
    }

    public static func appStatus(_ status: UInt8) -> [UnsolicitedAction] {
        status == 0x66 || status == 0x69 ? [.requestAppList] : []
    }

    /// Upstream answers every permission check with 0, whatever was
    /// asked, with a TODO of its own.
    public static let permissionReplyStatus: Int16 = 0
}
