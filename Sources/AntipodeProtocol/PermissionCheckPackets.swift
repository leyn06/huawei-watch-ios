// Antipode — an independent iOS client for Huawei wearables
//
// Ports `DeviceConfig` (service 0x01) command `0x38`, `PermissionCheck`:
// resolves this project's previously-uncatalogued "`01 38`" exchange
// (RESEARCH.md open question #1, first captured live 2026-12-02,
// sitting numerically right after the known `0x37` `ExpandCapability`
// and before `0x3D` `WearStatus`). Confirmed live again on 2026-12-04
// as two back-to-back encrypted `01`/`38` packets — consistent with
// this being exactly one request/response pair, matching the shape
// below.
//
// Unlike almost everything else this project has ported so far, this
// exchange is **watch-initiated**: upstream's own comment on
// `PermissionCheckRequest` says so explicitly ("NOTE: request from the
// watch"). The watch asks whether it currently holds a given
// permission; the phone answers with that same permission value plus a
// status.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/DeviceConfig.java
//                    (the PermissionCheck nested class, id 0x38)
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other
//     contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

/// Watch -> phone. Upstream's own field is a bare `short` with no enum
/// of known permission values — nothing in the Gadgetbridge source this
/// was ported from names what the numeric values mean, so this project
/// doesn't invent one either.
public struct PermissionCheckRequest: Equatable {
    /// `nil` when tag `0x01` is absent, matching
    /// `PermissionCheckRequest.permission`'s upstream default of `0`
    /// inside an `if (this.tlv.contains(0x01))` guard — kept `nil`
    /// here, rather than pre-defaulted to `0`, for the same reason
    /// `DeviceStatusResponse.status` is `nil` rather than `-1` (see
    /// PairingPackets.swift): so the caller's own default stays
    /// explicit at the call site rather than hidden in this type.
    public var permission: Int16?

    public init(tlv: HuaweiTLV) throws {
        permission = tlv.contains(0x01) ? try tlv.int16(0x01) : nil
    }
}

/// Phone -> watch.
public struct PermissionCheckResponse: Equatable {
    public var permission: Int16
    public var status: Int16

    public init(permission: Int16, status: Int16) {
        self.permission = permission
        self.status = status
    }

    public func serialize() -> HuaweiTLV {
        HuaweiTLV()
            .put(0x01, permission)
            .put(0x02, status)
    }
}
