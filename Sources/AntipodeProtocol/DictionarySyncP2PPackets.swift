// Antipode — an independent iOS client for Huawei wearables
//
// The 7th P2P sub-service (see P2PPackets.swift for the shared outer
// envelope this rides inside of): a generic "dictionary sync" channel
// that pages small time-series health records — skin temperature, HRV,
// emotion/stress, sleep apnea, and four more classes upstream has
// registered but never actually implemented — one "dictionary class"
// at a time, entirely over TLV (no JSON, no file-upload channel, unlike
// Calendar/Screenshot).
//
// Ported here, entirely from `HuaweiP2PDataDictionarySyncService.java`
// plus the four implemented `dictionarysync/` handlers:
// - The outgoing sync-request TLV (`DictionarySyncRequest`), including
//   its pagination-cursor adjustment and abort-on-negative-start-time
//   check.
// - The incoming response TLV parse (`parseDictionarySyncMessage`),
//   including the nested-container structure and the "operation != 1"
//   quirk upstream has never seen a real value for.
// - The four dictionary classes upstream actually decodes today —
//   `HuaweiDictionarySyncSkinTemperature`, `...HRV`, `...Emotion`,
//   `...SleepApnea` — each with every validation range, rounding
//   choice, and asymmetry transcribed exactly as written, not "fixed".
//
// Explicitly NOT ported (host/Android-specific, not wire protocol):
// - `HuaweiState.supportsXxx()` capability gating, which decides
//   whether a dictionary class is even requested. That's a
//   device-capability table Gadgetbridge builds from other parts of
//   the pairing handshake this project hasn't reached yet.
// - `GBDevice`/`Context`/`DBHandler`/`DaoSession` persistence and the
//   `getLastDataSyncTimestamp` database lookups each handler makes —
//   Gadgetbridge's own SQLite-backed sample storage.
// - The stateful `currentRequests` map / `classesToSync` queue /
//   `DictionarySyncCallback` dispatch in `HuaweiP2PDataDictionarySyncService`
//   itself. That's Gadgetbridge's own bookkeeping for walking multiple
//   dictionary classes one at a time, each one paged to exhaustion
//   before moving to the next. The *resulting protocol behaviour* is
//   documented on `DictionarySyncIncomingMessage.page` below (and in
//   RESEARCH.md) instead of reimplemented as mutable state: re-request
//   the same class starting from the response's own continuation
//   timestamp while results keep coming back non-empty, then move on.
// - The four unimplemented classes' own decoders — there are none
//   upstream to port. `UnimplementedDictionaryClass` records only the
//   confirmed class IDs, not invented decode logic.
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/p2p/HuaweiP2PDataDictionarySyncService.java
//                    service/devices/huawei/p2p/dictionarysync/HuaweiDictionarySync{SkinTemperature,HRV,Emotion,SleepApnea}.java
//                    service/devices/huawei/p2p/dictionarysync/HuaweiDictionarySync{Altitude,ArterialStiffness,BloodPressure,LakeLouiseAMS}.java
//                    devices/huawei/HuaweiDictTypes.java
//                    devices/huawei/HuaweiUtil.java (convBytes2Double)
//     Copyright (C) 2024 Me7c7
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.

import Foundation

// MARK: - Service identity

public enum DataDictionarySyncService {
    public static let module = "hw.unitedevice.datadictionarysync"
    public static let package = "hw.watch.health.filesync"
    public static let fingerprint = "SystemApp"

    /// `registered()` sends a ping and only flips the service to
    /// "available" when the ack's `code` is this exact byte. No other
    /// value is handled (the service simply never becomes available).
    public static let availableAckCode: UInt8 = 0xca

    /// `dictToBytes`: truncates a dictionary-class ID to its low 3
    /// bytes, big-endian. Every confirmed class ID (10002...700013)
    /// fits easily within 24 bits, so this never actually truncates
    /// anything in practice — but upstream never guards against a
    /// larger value, so a class ID at or above 2^24 would silently
    /// lose its top byte on the wire. Transcribed as-is.
    public static func dictClassBytes(_ value: Int) -> [UInt8] {
        [
            UInt8(truncatingIfNeeded: value >> 16),
            UInt8(truncatingIfNeeded: value >> 8),
            UInt8(truncatingIfNeeded: value),
        ]
    }
}

// MARK: - Outgoing: sync request

public enum DictionarySyncRequestError: Error, Equatable {
    /// `sendSyncRequest` aborts (`callback.onComplete(false)`, nothing
    /// sent) when the resolved start time is negative. Upstream never
    /// explains how a negative timestamp would arise — this just
    /// guards against it.
    case negativeStartTime(Int64)
}

/// Phone -> watch: `sendSyncRequest`'s own TLV, built fresh for every
/// page of every dictionary class. `startTime` here is whatever the
/// host already resolved it to — `0` to mean "ask the watch for
/// everything" (upstream substitutes `0` with a database lookup of the
/// last synced timestamp before this point; that lookup is host
/// storage and isn't ported), or a specific cursor to continue a
/// multi-page sync from (see `DictionarySyncIncomingMessage.page`).
public struct DictionarySyncRequest: Equatable {
    public let dictClass: Int
    public let startTime: Int64
    /// `System.currentTimeMillis()` at send time — upstream's own tag
    /// `0x6`. Named for what it actually is on the wire: it isn't an
    /// end-of-range bound, just a request timestamp.
    public let requestedAtEpochMillis: Int64

    public init(dictClass: Int, startTime: Int64, requestedAtEpochMillis: Int64) {
        self.dictClass = dictClass
        self.startTime = startTime
        self.requestedAtEpochMillis = requestedAtEpochMillis
    }

    /// Mirrors `sendSyncRequest` exactly: aborts on a negative start
    /// time, then nudges a positive one forward by one second before
    /// building the TLV — upstream's way of not re-fetching the record
    /// it already has at exactly `startTime` on the next page.
    ///
    /// The outgoing framing is `[0x01 /* type: TLV */] + tlv.serialize()`,
    /// the same leading "message type" byte `handleData` checks for on
    /// the way back in. Upstream never writes any value for this byte
    /// other than `1`, and never explains what else it might be.
    ///
    /// Field `0x2` is deliberately truncated to 3 bytes by
    /// `dictClassBytes` — unlike the *incoming* response, which reads
    /// its own `dictClass` field as a full 4-byte int (see
    /// `parseDictionarySyncMessage`). The phone's outgoing encoding and
    /// the watch's own encoding of the same logical field are simply
    /// different widths; nothing here reconciles them; they don't need
    /// to be reconciled since each side only ever decodes its own
    /// format.
    public func serialize() throws -> [UInt8] {
        guard startTime >= 0 else {
            throw DictionarySyncRequestError.negativeStartTime(startTime)
        }
        let adjustedStartTime = startTime > 0 ? startTime + 1000 : startTime

        let tlv = HuaweiTLV()
            .put(0x1, UInt8(1))
            .put(0x2, DataDictionarySyncService.dictClassBytes(dictClass))
            .put(0x5, adjustedStartTime)
            .put(0x6, requestedAtEpochMillis)
            .put(0xd, UInt8(1))
        return [0x01] + tlv.serialize()
    }
}

// MARK: - Shared record shapes

/// Mirrors `HuaweiP2PDataDictionarySyncService.DictData.DictDataValue`.
/// `tag` is always `0xa` or `0xb` in practice (see
/// `parseDictionarySyncMessage`) — both are read the same way upstream,
/// distinguished only by which of the two was present.
public struct DictDataValue: Equatable {
    public let dataType: Int
    public let tag: UInt8
    public let value: [UInt8]

    public init(dataType: Int, tag: UInt8, value: [UInt8]) {
        self.dataType = dataType
        self.tag = tag
        self.value = value
    }
}

/// Mirrors `HuaweiP2PDataDictionarySyncService.DictData`: one record
/// within a sync response, spanning `[startTimestamp, endTimestamp]`
/// with its own `modifyTimestamp` and a list of typed values.
public struct DictData: Equatable {
    public let dictClass: Int
    public let startTimestamp: Int64
    public let endTimestamp: Int64
    public let modifyTimestamp: Int64
    public let data: [DictDataValue]

    public init(dictClass: Int, startTimestamp: Int64, endTimestamp: Int64, modifyTimestamp: Int64, data: [DictDataValue]) {
        self.dictClass = dictClass
        self.startTimestamp = startTimestamp
        self.endTimestamp = endTimestamp
        self.modifyTimestamp = modifyTimestamp
        self.data = data
    }
}

// MARK: - Incoming: sync response

public enum DictionarySyncIncomingMessage: Equatable {
    /// `operation != 1`. Upstream's own comment: "I never see value
    /// differ from 1. So I don't know how to interpret others. Just
    /// ignore for now" — it doesn't even surface which `dictClass` or
    /// operation value this was, just discards the message. Mirrored
    /// here as a case carrying nothing, for the same reason.
    case unrecognizedOperation

    /// One page of records for `dictClass`. `entries` is empty exactly
    /// when the watch has nothing left to send for this class.
    ///
    /// Upstream's own continuation rule (not reimplemented as state
    /// here, since it lives in the excluded callback/queue machinery):
    /// while `entries` is non-empty, send another `DictionarySyncRequest`
    /// for the same `dictClass` with `startTime` set to
    /// `continuationStartTime`; once a page comes back empty, move on
    /// to the next queued dictionary class (or finish, if none remain).
    case page(dictClass: Int, entries: [DictData], continuationStartTime: Int64)
}

/// Mirrors `handleData`. Returns `nil` for any message whose leading
/// byte isn't `1` (the "type: TLV" marker) — upstream's `handleData`
/// silently does nothing in that case, via a bare `if (data[0] == 1)`
/// with no `else`.
///
/// Field widths `0x01`/`0x02`/`0x9` below are read with the *strict*
/// 4-byte `getInteger` (`ByteBuffer.getInt()`), not the variable-width
/// `getAsInteger` other sub-services sometimes use elsewhere in this
/// project. That's a direct reading of upstream's own method choice,
/// not a guess: a value shorter than 4 bytes would throw an uncaught
/// `BufferUnderflowException` in Java (NOT a `MissingTagException`, so
/// `handleData`'s own catch block would not catch it) — the Swift
/// equivalent here is `int32(tag)` trapping the same way on a
/// too-short buffer. Transcribed faithfully rather than hardened,
/// matching how fragile upstream's own parsing already is here.
///
/// Note on container tags: `0x83`, `0x84`, `0x87`, `0x88` all have the
/// high bit set — upstream's own comment ("all tags with high bit set
/// should be parsed as container") is the TLV scheme's general rule
/// for distinguishing nested containers from scalar values, confirmed
/// concretely by this parse.
public func parseDictionarySyncMessage(_ data: [UInt8]) throws -> DictionarySyncIncomingMessage? {
    guard !data.isEmpty, data[0] == 1 else {
        return nil
    }

    let tlv = try HuaweiTLV().parse(data, offset: 1, length: data.count - 1)

    let operation = Int(try tlv.int32(0x01))
    let dictClass = Int(try tlv.int32(0x02))

    guard operation == 1 else {
        return .unrecognizedOperation
    }

    var entries: [DictData] = []
    var lastTimestamp: Int64 = 0

    for blockTLV in tlv.objects(0x83) {
        for l in blockTLV.objects(0x84) {
            // 0x5 - start time, 0x6 - end time, 0xc - modify time.
            // Upstream reads 0x5 unconditionally (no `contains` guard),
            // so a record missing it throws/aborts the whole parse,
            // same as here.
            let startTimestamp = try l.int64(0x5)
            let endTimestamp = l.contains(0x6) ? try l.int64(0x6) : 0
            let modifyTimestamp = l.contains(0xc) ? try l.int64(0xc) : 0

            var values: [DictDataValue] = []
            for l1 in l.objects(0x87) {
                for ll in l1.objects(0x88) {
                    let type = Int(try ll.int32(0x9))
                    if ll.contains(0xa) {
                        values.append(DictDataValue(dataType: type, tag: 0xa, value: try ll.bytes(0xa)))
                    }
                    if ll.contains(0xb) {
                        values.append(DictDataValue(dataType: type, tag: 0xb, value: try ll.bytes(0xb)))
                    }
                }
            }

            entries.append(DictData(
                dictClass: dictClass,
                startTimestamp: startTimestamp,
                endTimestamp: endTimestamp,
                modifyTimestamp: modifyTimestamp,
                data: values
            ))
            lastTimestamp = max(lastTimestamp, max(endTimestamp, modifyTimestamp))
        }
    }

    return .page(dictClass: dictClass, entries: entries, continuationStartTime: lastTimestamp)
}

// MARK: - Shared value decoding

public enum DictionaryDoubleDecodeError: Error, Equatable {
    case tooShort(Int)
}

/// `HuaweiUtil.convBytes2Double`: `ByteBuffer.wrap(b).getDouble()`,
/// which reads the first 8 bytes as a big-endian IEEE-754 double.
/// `ByteBuffer`'s default byte order is big-endian, and `getDouble()`
/// silently ignores anything past the first 8 bytes but throws an
/// uncaught `BufferUnderflowException` — not a `MissingTagException` —
/// for fewer than 8. None of the four `handleData` callers that use
/// this guard the byte count first, so a malformed (<8-byte) value
/// here is an unhandled-crash path upstream, not a validated one.
/// Transcribed as a thrown error rather than smoothed into a safe
/// default or a nil return.
public func dictionaryDouble(fromBytes bytes: [UInt8]) throws -> Double {
    guard bytes.count >= 8 else {
        throw DictionaryDoubleDecodeError.tooShort(bytes.count)
    }
    let bits = Array(bytes.prefix(8)).withUnsafeBytes { $0.load(as: UInt64.self) }.bigEndian
    return Double(bitPattern: bits)
}

// MARK: - Skin temperature (dictionary class 400012)

public enum SkinTemperatureDataType {
    public static let dictClass = 400012
    public static let valueType = 400012430
}

public struct SkinTemperatureSample: Equatable {
    public let timestamp: Int64
    public let lastTimestamp: Int64
    public let temperatureCelsius: Float
}

/// Mirrors `HuaweiDictionarySyncSkinTemperature.handleData`. Scans
/// every value tagged `10` in `entry.data`; the last one with a
/// recognized data type *and* a value inside `20...42` wins (an
/// out-of-range reading is silently discarded, not clamped — if every
/// value is out of range, `nil` is returned rather than a sample with
/// no temperature).
public func decodeSkinTemperatureSample(from entry: DictData) throws -> SkinTemperatureSample? {
    var temperature: Float?
    for value in entry.data {
        guard value.tag == 10 else { continue }
        guard value.dataType == SkinTemperatureDataType.valueType else { continue }
        let raw = try dictionaryDouble(fromBytes: value.value)
        if raw >= 20 && raw <= 42 {
            temperature = Float(raw)
        }
    }
    guard let temperature else { return nil }
    return SkinTemperatureSample(
        timestamp: entry.startTimestamp,
        lastTimestamp: max(entry.endTimestamp, entry.modifyTimestamp),
        temperatureCelsius: temperature
    )
}

// MARK: - HRV (dictionary class 500044)

public enum HRVDataType {
    public static let dictClass = 500044
    public static let rmssdValueType = 500044831
}

public struct HRVSample: Equatable {
    public let timestamp: Int64
    public let lastTimestamp: Int64
    public let rmssd: Int
}

/// Mirrors `HuaweiDictionarySyncHRV.handleData`. Same tag-10 scan as
/// skin temperature; the valid range is `0...200`, and the double is
/// *truncated* toward zero (`(int) value`), not rounded — a `99.9`
/// reading becomes `99`, not `100`.
public func decodeHRVSample(from entry: DictData) throws -> HRVSample? {
    var rmssd: Int?
    for value in entry.data {
        guard value.tag == 10 else { continue }
        guard value.dataType == HRVDataType.rmssdValueType else { continue }
        let raw = try dictionaryDouble(fromBytes: value.value)
        if raw >= 0 && raw <= 200 {
            rmssd = Int(raw)
        }
    }
    guard let rmssd else { return nil }
    return HRVSample(
        timestamp: entry.startTimestamp,
        lastTimestamp: max(entry.endTimestamp, entry.modifyTimestamp),
        rmssd: rmssd
    )
}

// MARK: - Emotion (dictionary class 500031)

public enum EmotionDataType {
    public static let dictClass = 500031
    public static let statusValueType = 500031195
    public static let valenceCharacterValueType = 500031347
    public static let originStatusValueType = 500031160
    public static let arousalCharacterValueType = 500031842
}

public struct EmotionSample: Equatable {
    public let timestamp: Int64
    public let lastTimestamp: Int64
    /// Upstream's own asymmetry, transcribed rather than "fixed": when
    /// no status value was decoded, the persisted sample still gets
    /// `status = 0` (`status == null ? 0 : status` in `handleData`), so
    /// a genuine reading of `0` and "no status data at all" are
    /// indistinguishable downstream. The other three fields stay true
    /// optionals instead.
    public let status: Int
    public let valenceCharacter: Double?
    public let originStatus: Int?
    public let arousalCharacter: Double?
}

/// Mirrors `HuaweiDictionarySyncEmotion.handleData`. Four independent
/// data types share one tag-10 scan; a sample is only produced if at
/// least one of the four decoded. Upstream's own range checks are
/// inconsistent between fields and transcribed exactly as written:
/// `status`/`originStatus` require `0 <= value < 100` (upper bound
/// *exclusive*), while `valenceCharacter`/`arousalCharacter` require
/// `0 <= value <= 100` (upper bound *inclusive*) — a value of exactly
/// `100` is accepted for the latter two and silently discarded for the
/// former two.
public func decodeEmotionSample(from entry: DictData) throws -> EmotionSample? {
    var status: Int?
    var valenceCharacter: Double?
    var originStatus: Int?
    var arousalCharacter: Double?

    for value in entry.data {
        guard value.tag == 10 else { continue }
        switch value.dataType {
        case EmotionDataType.statusValueType:
            let raw = try dictionaryDouble(fromBytes: value.value)
            if raw >= 0 && raw < 100 { status = Int(raw) }
        case EmotionDataType.valenceCharacterValueType:
            let raw = try dictionaryDouble(fromBytes: value.value)
            if raw >= 0 && raw <= 100 { valenceCharacter = raw }
        case EmotionDataType.originStatusValueType:
            let raw = try dictionaryDouble(fromBytes: value.value)
            if raw >= 0 && raw < 100 { originStatus = Int(raw) }
        case EmotionDataType.arousalCharacterValueType:
            let raw = try dictionaryDouble(fromBytes: value.value)
            if raw >= 0 && raw <= 100 { arousalCharacter = raw }
        default:
            continue
        }
    }

    guard status != nil || valenceCharacter != nil || originStatus != nil || arousalCharacter != nil else {
        return nil
    }

    return EmotionSample(
        timestamp: entry.startTimestamp,
        lastTimestamp: max(entry.endTimestamp, entry.modifyTimestamp),
        status: status ?? 0,
        valenceCharacter: valenceCharacter,
        originStatus: originStatus,
        arousalCharacter: arousalCharacter
    )
}

// MARK: - Sleep apnea (dictionary class 500002)

public enum SleepApneaDataType {
    public static let dictClass = 500002
    public static let levelValueType = 500002847
}

public struct SleepApneaSample: Equatable {
    public let timestamp: Int64
    public let lastTimestamp: Int64
    /// Always one of `1, 2, 3, 4` — upstream's own closed set, never
    /// named further (no enum, no comment on what each level means).
    public let level: Int
}

/// Mirrors `HuaweiDictionarySyncSleepApnea.handleData`. Unlike the
/// other three, the tag check here isn't a silent `continue` — a tag
/// other than `10` is logged as "unsupported" (still just discarded,
/// same effect). The valid set is exactly `{1, 2, 3, 4}`; anything
/// else is discarded.
public func decodeSleepApneaSample(from entry: DictData) throws -> SleepApneaSample? {
    var level: Int?
    for value in entry.data {
        guard value.tag == 10 else { continue }
        guard value.dataType == SleepApneaDataType.levelValueType else { continue }
        let raw = Int(try dictionaryDouble(fromBytes: value.value))
        if (1...4).contains(raw) {
            level = raw
        }
    }
    guard let level else { return nil }
    return SleepApneaSample(
        timestamp: entry.startTimestamp,
        lastTimestamp: max(entry.endTimestamp, entry.modifyTimestamp),
        level: level
    )
}

// MARK: - Registered but unimplemented dictionary classes

/// Four more dictionary classes `HuaweiP2PDataDictionarySyncService.
/// getSyncHandlers()` registers — so these class IDs are confirmed
/// real, upstream-assigned constants — but never actually decodes:
/// each one's `supports(state)` is hardcoded `return false` (with the
/// real capability check commented out, e.g. `// state.supportsAltitude()`),
/// and `handleData` is an empty body. Every one of upstream's own four
/// files carries the same `// TODO: not fully discovered.` comment.
///
/// No decoder exists upstream for any of these, so none is guessed
/// here — only the confirmed class IDs are recorded.
public enum UnimplementedDictionaryClass {
    public static let altitude = 200003
    public static let arterialStiffness = 400017
    public static let bloodPressure = 10002
    public static let lakeLouiseAMS = 500006
}
