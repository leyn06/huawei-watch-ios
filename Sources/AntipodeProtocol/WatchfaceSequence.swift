// Antipode — an independent iOS client for Huawei wearables
//
// Step logic ported from:
//
//     Gadgetbridge — service/devices/huawei/HuaweiWatchfaceManager.java
//     Copyright (C) 2024 Vitalii Tomin
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// Wire shapes live in `WatchfacePackets.swift`. Every upstream failure
// path here (send error or response-parse error) only logs and stops,
// with no retry or state reset, so none of them needs a function: the
// caller just doesn't call the next step. Out of scope: parsing the
// theme's XML description, and publishing to Gadgetbridge's app list.

import Foundation

/// `HuaweiWatchfaceManager.Resolution` upstream: theme version to
/// screen size, spelled "height*width" as upstream notes.
public enum WatchfaceResolution {
    static let screens: [String: String] = [
        "HWHD01": "390*390", "HWHD02": "454*454", "HWHD03": "240*120",
        "HWHD04": "160*80", "HWHD05": "460*188", "HWHD06": "456*280",
        "HWHD07": "368*194", "HWHD08": "320*320", "HWHD09": "466*466",
        "HWHD10": "360*320", "HWHD11": "480*336", "HWHD12": "240*240",
        "HWHD13": "480*408", "HWHD14": "482*286",
        "HNHD01": "466*466", "HNHD02": "368*194", "HNHD03": "450*390",
        "HNHD04": "454*454", "QXHD01": "402*256", "QXHD02": "502*410",
    ]

    public static func isValid(themeVersion: String, screenResolution: String) -> Bool {
        screens[themeVersion] == screenResolution
    }

    public static func screen(themeVersion: String) -> String {
        screens[themeVersion] ?? "0x0"
    }
}

/// The file-name/UUID helpers.
public enum WatchfaceIdentifier {
    /// Pads with `F` to 32 characters (spaces inside the id become `F`
    /// too, as upstream's blanket replace does) and reads the first 32
    /// as a UUID. `nil` where upstream's `UUID.fromString` would throw.
    public static func uuid(fromId id: String) -> UUID? {
        var padded = id
        while padded.utf16.count < 32 { padded += " " }
        let c = Array(padded.replacingOccurrences(of: " ", with: "F"))
        guard c.count >= 32 else { return nil }
        let groups = [c[0..<8], c[8..<12], c[12..<16], c[16..<20], c[20..<32]]
        return UUID(uuidString: groups.map { String($0) }.joined(separator: "-"))
    }

    /// Lossy, as upstream: *every* `f` is removed, not only padding.
    /// Lowercased because Java's `UUID.toString` is lowercase.
    public static func id(from uuid: UUID) -> String {
        uuid.uuidString.lowercased()
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: "f", with: "")
    }

    /// `getRandomName` upstream; the random number (0..<1e9) is the
    /// caller's.
    public static func randomName(value: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(0, 9 - digits.count)) + digits + "_1.0.0"
    }
}

/// One row of the published watchface list.
public struct WatchfaceListEntry: Equatable {
    public let uuid: UUID
    /// `nil` when the names response didn't include this file.
    public let name: String?
}

public struct WatchfaceState: Equatable {
    public var installed: [InstalledWatchfaceInfo] = []
    public var names: [String: String] = [:]
    public init() {}
}

public enum WatchfaceAction: Equatable {
    case requestList
    case requestNames([InstalledWatchfaceInfo])
    case publish([WatchfaceListEntry])
    case sendOperation(fileName: String, operation: WatchfaceOperationCode)
}

public enum WatchfaceSequence {
    public static func afterList(
        _ state: WatchfaceState, installed: [InstalledWatchfaceInfo]
    ) -> (state: WatchfaceState, action: WatchfaceAction) {
        var state = state
        state.installed = installed
        return (state, .requestNames(installed))
    }

    /// `action` is `nil` if any file name can't form a UUID: upstream's
    /// exception would abort the whole list, not skip that entry.
    public static func afterNames(
        _ state: WatchfaceState, names: [String: String]
    ) -> (state: WatchfaceState, action: WatchfaceAction?) {
        var state = state
        state.names = names
        var entries: [WatchfaceListEntry] = []
        for info in state.installed {
            guard let uuid = WatchfaceIdentifier.uuid(fromId: info.fileName) else {
                return (state, nil)
            }
            entries.append(WatchfaceListEntry(uuid: uuid, name: names[info.fileName]))
        }
        return (state, .publish(entries))
    }

    /// Activate or delete. An unknown watchface gets an empty version,
    /// giving `"name_"`, which `WatchfaceOperationRequest.payload`
    /// rejects (upstream crashes there).
    public static func operation(
        _ state: WatchfaceState, uuid: UUID, code: WatchfaceOperationCode
    ) -> WatchfaceAction {
        let name = WatchfaceIdentifier.id(from: uuid)
        let version = state.installed.first { $0.fileName == name }?.version ?? ""
        return .sendOperation(fileName: "\(name)_\(version)", operation: code)
    }

    /// Both operations refresh the list once the watch answers.
    public static func afterOperation() -> WatchfaceAction { .requestList }
}
