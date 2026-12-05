// Antipode — an independent iOS client for Huawei wearables
//
// Ports `DeviceConfig` (service 0x01) command `0x31`, `SettingRelated`:
// a capability query the phone sends once, and a bitmap response the
// watch sends back, that decides which of two parallel "new sync"
// variants (tru-sleep, RRI, GPS) a given device supports. This is the
// resolution of a loose thread surfaced while porting `FileDownload2C`
// (service `0x2C`, see Commands.swift/FileDownload2CPackets* and
// RESEARCH.md's "two long-standing mysteries resolved" section):
// `FileDownloadService0A.java`'s and `FileDownloadService2C.java`'s
// doc comments are identical, and both point here —
//
//     File downloading for "older" devices/implementations
//     Newer ones might be using service id 0x2c
//     Which one is used is reported by the band in 0x01 0x31
//
// — i.e. `0x2C` (the "newer" service) and `0x0A` (the "older" one,
// see `FileDownload0APackets.swift`) are two implementations of the
// same feature, and a real client has to ask the watch which one it
// speaks before downloading sleep/RRI/GPS files, rather than just
// always using `0x2C`. This file only ports the capability query that
// decides between them; the two file-download services themselves are
// ported separately.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/DeviceConfig.java
//                    (the SettingRelated nested class, id 0x31)
//                    service/devices/huawei/requests/GetSettingRelatedRequest.java
//                    (confirms this is sent once and cached on
//                    HuaweiState, not re-queried per download)
//                    service/devices/huawei/requests/GetFileDownloadInitRequest.java
//                    (confirms this bitmap is what actually decides
//                    FileDownloadService0A vs. FileDownloadService2C,
//                    via HuaweiFileDownloadManager.FileRequest.isNewSync())
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other
//     contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Phone -> watch. Upstream's own request body is six bare tags with no
/// values (`DeviceConfig.SettingRelated.Request` calls `.put(0x01)`
/// through `.put(0x06)` and nothing else) — not a typo in this port;
/// tags `0x01`/`0x03`..`0x06` are simply never read by the response
/// parser either (see `SettingRelatedResponse`'s doc comment on tag
/// `0x02`), so this looks like a single combined capability-query
/// request whose other five tags cover capabilities Gadgetbridge itself
/// doesn't currently act on.
public struct SettingRelatedRequest: Equatable {
    public init() {}

    public func serialize() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01)
            .put(0x02)
            .put(0x03)
            .put(0x04)
            .put(0x05)
            .put(0x06)
    }
}

/// Watch -> phone. Only tag `0x02` is parsed — a single-byte bitmap
/// upstream calls "File support". Tags `0x01` ("LegalStuff"), `0x03`
/// ("SmartWatchVersion"), and `0x04`..`0x06` ("HMS related") are named
/// in upstream's own comments but never read into any field, matching
/// this project's "only port what's actually used" convention
/// elsewhere (e.g. `P2PResponse`'s unused envelope fields).
public struct SettingRelatedResponse: Equatable {
    /// Bit `0x02` of tag `0x02`. When true, sleep-state/sleep-data
    /// files are downloaded via `FileDownload2CCommand` (service
    /// `0x2C`) rather than the older `0x0A` service
    /// (`FileDownload0APackets.swift`).
    public var truSleepNewSync: Bool
    /// Bit `0x04` of tag `0x02`. Same choice, for RRI files.
    public var rriNewSync: Bool
    /// Bit `0x08` of tag `0x02`. Same choice, for GPS files.
    public var gpsNewSync: Bool

    /// All three default to `false` (the "older service" side) when
    /// tag `0x02` is absent entirely, matching
    /// `DeviceConfig.SettingRelated.Response`'s field initializers
    /// upstream, which only get overwritten inside an `if
    /// this.tlv.contains(0x02)` guard.
    public init(tlv: HuaweiTLV) throws {
        if tlv.contains(0x02) {
            let value = try tlv.byte(0x02)
            truSleepNewSync = (value & 0x02) != 0
            rriNewSync = (value & 0x04) != 0
            gpsNewSync = (value & 0x08) != 0
        } else {
            truSleepNewSync = false
            rriNewSync = false
            gpsNewSync = false
        }
    }

    public init(truSleepNewSync: Bool, rriNewSync: Bool, gpsNewSync: Bool) {
        self.truSleepNewSync = truSleepNewSync
        self.rriNewSync = rriNewSync
        self.gpsNewSync = gpsNewSync
    }
}
