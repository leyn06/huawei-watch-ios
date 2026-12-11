// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/DataSync.java, and the
//     small data-holder classes in
//     service/devices/huawei/datasync/HuaweiDataSyncCommon.java that
//     DataSync.java's four Request/Response pairs build and parse.
//     Copyright (C) 2025 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// DataSync is a generic app-to-app data channel between the phone and
// a watch-side app or service, addressed by source/destination package
// name rather than this project's usual fixed command shapes -- every
// request/response pair here carries `srcPackage`/`dstPackage` plus a
// payload whose actual meaning depends on those apps, not on this
// service. Two of the four commands (`DataCommand`, `DictDataCommand`)
// are, as shipped upstream, placeholders: upstream's own `// TODO:
// discover other data` / `// TODO: discover and decode other data`
// comments on both mean their requests only ever carry the two package
// names and their responses never read anything beyond a return code --
// transcribed exactly as that, not filled in with a guess.

import Foundation

/// `DataSync.id` upstream.
public enum DataSyncService {
    public static let id: UInt8 = 0x37
}

/// `HuaweiDataSyncCommon.REPLY_OK` upstream: `100000`, i.e.
/// `0x000186A0` -- confirmed the same numeric value as
/// `HuaweiResultCode.success`'s `ResultCode.swift` already documents,
/// though it's upstream's own separate constant in a different file,
/// not literally the same declaration.
public enum DataSyncReplyCode {
    public static let ok: Int32 = 100_000
}

/// `DataSync.getError(HuaweiTLV)` upstream: every Response below calls
/// this first. Guarded, unlike most of this project's generic-result-
/// code reads elsewhere (compare `RunPaceConfigResponse`/
/// `FileStatusResponse`, both unguarded and throwing on a missing
/// `0x7F`) -- here, a *missing* tag `0x7F` means "no error", not "throw".
func dataSyncError(_ tlv: HuaweiTLV) throws -> Int32 {
    tlv.contains(0x7F) ? try tlv.int32(0x7F) : DataSyncReplyCode.ok
}

// MARK: - ConfigCommand (command 0x01)

/// `HuaweiDataSyncCommon.ConfigData` upstream. Field types kept as
/// upstream declares them (`int`/`byte`/`byte[]?`/`long`), all
/// defaulting to `-1` (or `nil` for `configData`) to mean "not set" --
/// matching upstream's own sentinel convention, not a Swift-native
/// `Optional<Int>` for the numeric fields, since this project's own
/// request-builder code below has to check for that exact sentinel to
/// decide whether to write each tag at all, mirroring upstream's own
/// `if (dt.configId != -1)` checks.
public struct DataSyncConfigEntry: Equatable {
    public var configId: Int32
    public var configAction: Int8
    public var configData: [UInt8]?
    /// Upstream's own comment on this field, transcribed verbatim:
    /// `//??` -- upstream itself isn't sure what this is either.
    public var configUnknown: Int64

    public init(
        configId: Int32 = -1,
        configAction: Int8 = -1,
        configData: [UInt8]? = nil,
        configUnknown: Int64 = -1
    ) {
        self.configId = configId
        self.configAction = configAction
        self.configData = configData
        self.configUnknown = configUnknown
    }
}

/// `DataSync.ConfigCommand.Request` upstream.
public enum ConfigCommandRequest {
    public static let commandId: UInt8 = DataSyncCommand.configCommand.rawValue

    /// Upstream's own comment, transcribed: `// TODO: potentially can
    /// be not 83 tlv.` -- the `0x83` wrapper is only ever written when
    /// `configDataList` is non-empty; an empty list omits it entirely
    /// rather than writing an empty container.
    public static func payload(
        srcPackage: String,
        dstPackage: String,
        configDataList: [DataSyncConfigEntry]
    ) -> [UInt8] {
        let tlv = HuaweiTLV().put(0x01, srcPackage).put(0x02, dstPackage)
        if !configDataList.isEmpty {
            let tlvList = HuaweiTLV()
            for entry in configDataList {
                let item = HuaweiTLV()
                if entry.configId != -1 {
                    item.put(0x05, entry.configId)
                }
                if entry.configAction != -1 {
                    item.put(0x06, UInt8(bitPattern: entry.configAction))
                }
                if let data = entry.configData {
                    item.put(0x07, data)
                }
                if entry.configUnknown != -1 {
                    item.put(0x08, entry.configUnknown)
                }
                tlvList.put(0x84, object: item)
            }
            tlv.put(0x83, object: tlvList)
        }
        return tlv.serialize()
    }
}

public struct ConfigCommandResult: Equatable {
    public var srcPackage: String
    public var dstPackage: String
    public var code: Int32
    public var configDataList: [DataSyncConfigEntry]
}

/// `DataSync.ConfigCommand.Response` upstream.
public enum ConfigCommandResponse {
    /// `srcPackage`/`dstPackage` are read unguarded upstream (no
    /// `contains()`), so either throws if missing -- same silent-throw
    /// convention as elsewhere in this project. When the error code
    /// isn't `REPLY_OK`, upstream returns immediately without even
    /// looking at tag `0x83` -- mirrored here by skipping straight to
    /// an empty `configDataList`, not by attempting the parse anyway.
    public static func parse(_ tlv: HuaweiTLV) throws -> ConfigCommandResult {
        let srcPackage = try tlv.string(0x01)
        let dstPackage = try tlv.string(0x02)
        let code = try dataSyncError(tlv)
        guard code == DataSyncReplyCode.ok else {
            return ConfigCommandResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code, configDataList: [])
        }
        guard tlv.contains(0x83) else {
            return ConfigCommandResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code, configDataList: [])
        }
        let container = try tlv.object(0x83)
        var entries: [DataSyncConfigEntry] = []
        for subTlv in container.objects(0x84) {
            var entry = DataSyncConfigEntry()
            if subTlv.contains(0x05) {
                entry.configId = try subTlv.int32(0x05)
            }
            if subTlv.contains(0x06) {
                entry.configAction = Int8(bitPattern: try subTlv.byte(0x06))
            }
            if subTlv.contains(0x07) {
                entry.configData = try subTlv.bytes(0x07)
            }
            if subTlv.contains(0x08) {
                entry.configUnknown = try subTlv.int64(0x08)
            }
            entries.append(entry)
        }
        return ConfigCommandResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code, configDataList: entries)
    }
}

// MARK: - EventCommand (command 0x02)

public struct DataSyncEventData: Equatable {
    public var eventId: Int
    public var eventLevel: Int
    public var data: [UInt8]?

    public init(eventId: Int = 0, eventLevel: Int = 0, data: [UInt8]? = nil) {
        self.eventId = eventId
        self.eventLevel = eventLevel
        self.data = data
    }
}

/// `DataSync.EventCommand.Request` upstream.
public enum EventCommandRequest {
    public static let commandId: UInt8 = DataSyncCommand.eventCommand.rawValue

    public static func payload(srcPackage: String, dstPackage: String, event: DataSyncEventData) -> [UInt8] {
        let tlv = HuaweiTLV()
            .put(0x01, srcPackage)
            .put(0x02, dstPackage)
            .put(0x03, Int32(event.eventId))
            .put(0x04, Int32(event.eventLevel))
        if let data = event.data {
            tlv.put(0x05, data)
        }
        return tlv.serialize()
    }
}

public struct EventCommandResult: Equatable {
    public var srcPackage: String
    public var dstPackage: String
    public var code: Int32
    public var event: DataSyncEventData
}

/// `DataSync.EventCommand.Response` upstream. `eventId`/`eventLevel`
/// are read via the variable-width `getAsInteger` upstream (unlike
/// `ConfigCommand`'s `configId`, which uses the plain 4-byte
/// `getInteger`) -- mirrored here with `asInteger(_:)`, not `int32(_:)`,
/// to match that distinction exactly rather than treating both as
/// interchangeable just because they're both "an integer field".
public enum EventCommandResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> EventCommandResult {
        let srcPackage = try tlv.string(0x01)
        let dstPackage = try tlv.string(0x02)
        let code = try dataSyncError(tlv)
        guard code == DataSyncReplyCode.ok else {
            return EventCommandResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code, event: DataSyncEventData())
        }
        // Upstream reads `getBytes(0x05)` unguarded here -- throws if
        // missing, unlike ConfigCommandRequest's own optional write of
        // that same shape of field.
        let event = DataSyncEventData(
            eventId: try tlv.asInteger(0x03),
            eventLevel: try tlv.asInteger(0x04),
            data: try tlv.bytes(0x05)
        )
        return EventCommandResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code, event: event)
    }
}

// MARK: - DataCommand (command 0x03)

public struct SimpleDataSyncResult: Equatable {
    public var srcPackage: String
    public var dstPackage: String
    public var code: Int32
}

/// `DataSync.DataCommand.Request` upstream. Upstream's own comment,
/// transcribed: `// TODO: discover other data` -- as shipped, this
/// request carries only the two package names, nothing else.
public enum DataCommandRequest {
    public static let commandId: UInt8 = DataSyncCommand.dataCommand.rawValue

    public static func payload(srcPackage: String, dstPackage: String) -> [UInt8] {
        HuaweiTLV().put(0x01, srcPackage).put(0x02, dstPackage).serialize()
    }
}

/// `DataSync.DataCommand.Response` upstream. Upstream's own comment,
/// transcribed: `// TODO: discover and decode other data` -- as
/// shipped, nothing beyond the package names and error code is ever
/// read here, success or not.
public enum DataCommandResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> SimpleDataSyncResult {
        let srcPackage = try tlv.string(0x01)
        let dstPackage = try tlv.string(0x02)
        let code = try dataSyncError(tlv)
        return SimpleDataSyncResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code)
    }
}

// MARK: - DictDataCommand (command 0x04)

/// `DataSync.DictDataCommand.Request` upstream. Structurally identical
/// to `DataCommandRequest` above -- upstream keeps these as two
/// separate classes rather than one shared implementation, so this
/// port does too, consistent with this project's general practice of
/// mirroring upstream's own structure rather than collapsing
/// duplicates it didn't collapse itself (compare `HighHeartRateAlert`/
/// `LowHeartRateAlert` in `FitnessDataExtrasPackets.swift`).
public enum DictDataCommandRequest {
    public static let commandId: UInt8 = DataSyncCommand.dictDataCommand.rawValue

    public static func payload(srcPackage: String, dstPackage: String) -> [UInt8] {
        HuaweiTLV().put(0x01, srcPackage).put(0x02, dstPackage).serialize()
    }
}

/// `DataSync.DictDataCommand.Response` upstream. Same shape as
/// `DataCommandResponse` above, for the same reason.
public enum DictDataCommandResponse {
    public static func parse(_ tlv: HuaweiTLV) throws -> SimpleDataSyncResult {
        let srcPackage = try tlv.string(0x01)
        let dstPackage = try tlv.string(0x02)
        let code = try dataSyncError(tlv)
        return SimpleDataSyncResult(srcPackage: srcPackage, dstPackage: dstPackage, code: code)
    }
}
