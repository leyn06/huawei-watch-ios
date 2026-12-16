// Antipode — an independent iOS client for Huawei wearables
//
// `DeviceConfig.HiChain`'s TLV/JSON shapes (service 0x01 / command
// 0x28): a 4-step mutual-authentication exchange that can run as two
// back-to-back cycles — `.auth` (operationCode 0x01, PIN-gated, only on
// a genuinely first-ever pairing) and `.bind` (operationCode 0x02,
// keyed off whichever secret key the `.auth` cycle just established, or
// the one from the original pairing on a reconnect). See
// `HuaweiHiChainOperation` in PairingSequence.swift, which already names
// these two cycles; this file supplies the wire format each step of
// either cycle actually sends and receives.
//
// This file is wire-format shapes only. The HMAC-SHA256 / HKDF-SHA256 /
// AES-GCM-with-AAD computations that produce the byte values these
// shapes carry (`selfToken`, `sessionKey`, `encData`, ...) are ported
// separately in HiChainSequence.swift; the primitives themselves are in
// Crypto.swift.
//
// Ported from:
//
//     Gadgetbridge — devices/huawei/packets/DeviceConfig.java
//                    (the `HiChain` nested class: `Request`/`Response`)
//                    service/devices/huawei/requests/GetHiChainRequest.java
//                    (for the `messageId` quirk documented below, and to
//                    confirm which JSON fields are actually read back)
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// NOT PORTED: `DeviceConfig.HiChain.OutgoingRequest` — the watch-
// initiated direction (`complete = false`, parse-only, a different
// field set per step than `Response` below). Nothing in
// `GetHiChainRequest.java`, the only place that drives a HiChain
// exchange upstream, ever constructs or listens for one: the phone is
// always the initiator in every pairing flow this project's own
// `PairingSequence.swift` models. Porting it would be speculative work
// with no confirmed caller, not a gap — revisit only if a feature
// actually needs the watch to open a HiChain exchange.

import Foundation

// MARK: - Operation code

extension HuaweiHiChainOperation {
    /// The wire value of `operationCode`: `0x01` for `.auth` (upstream's
    /// "firstConnection"), `0x02` for `.bind`.
    public var hiChainOperationCode: UInt8 {
        switch self {
        case .auth: return 0x01
        case .bind: return 0x02
        }
    }
}

// MARK: - Shared request context

/// The fields every one of the 4 steps shares for the lifetime of one
/// `.auth` or `.bind` cycle. Upstream holds these as `GetHiChainRequest`
/// instance fields (`requestId`, `authIdSelf`, `req.groupId`), reused
/// across all 4 `HiChain.Request` constructions of that cycle; this
/// project has no live-session object to hold them in instead, so a
/// caller driving a real exchange passes the same context into each
/// step's request struct explicitly.
public struct HiChainContext: Equatable {
    public var operation: HuaweiHiChainOperation
    /// Upstream: `System.currentTimeMillis()`, captured once per cycle
    /// and reused for all 4 steps. Any caller-chosen value works
    /// equally well here — this project doesn't need wall-clock
    /// uniqueness, just a value the watch sees as stable across the
    /// cycle's 4 (or fewer) round trips.
    public var requestId: Int64
    /// Upstream: `supportProvider.getAndroidId()` — this project has no
    /// equivalent concept yet; the caller supplies whatever identifier
    /// it uses in its place.
    public var selfAuthId: [UInt8]
    /// Upstream: `HuaweiConstants.GROUP_ID`, only sent when
    /// `operation == .auth` (see `hiChainValueObject` below).
    public var groupId: String

    public init(operation: HuaweiHiChainOperation, requestId: Int64, selfAuthId: [UInt8], groupId: String) {
        self.operation = operation
        self.requestId = requestId
        self.selfAuthId = selfAuthId
        self.groupId = groupId
    }
}

// MARK: - messageId (upstream quirk, transcribed exactly)

/// Upstream's `GetHiChainRequest.createRequest()` snapshots
/// `int messageId = step;` once, at the very top of the method, before
/// the single place that mutates `step` within that same call: the
/// `else { step += 0x01; }` branch taken when `operationCode == 0x02`
/// (`.bind`) and `step == 3` — `.bind` never sends step 3 as a real
/// request, so the code falls straight through to building step 4's
/// packet in the same `createRequest()` invocation. Because that
/// increment lands on `step`, not on the already-captured `messageId`,
/// `.bind`'s own step-4 request ends up carrying `messageId == 3`, not
/// 4 like every other step/operation combination gets.
/// `HiChain.Request.createJson` then ORs `0x10` into whatever
/// `messageId` it was given whenever `operationCode == 0x02`. Both
/// quirks are reproduced exactly here, not "fixed", since this is what
/// the watch actually receives on the wire:
///
///   step  .auth message   .bind message
///    1        1               0x11 (17)
///    2        2               0x12 (18)
///    3        3               — (never sent)
///    4        4               0x13 (19, not 0x14/20)
func hiChainMessageId(step: Int, operation: HuaweiHiChainOperation) -> Int {
    let raw = (step == 4 && operation == .bind) ? 3 : step
    return operation == .bind ? (raw | 0x10) : raw
}

// MARK: - Shared JSON scaffolding

/// Upstream's `HiChain.Request.createJson`: the outer `value` object
/// every step's TLV tag `0x01` carries. `payload` is each step's own
/// `jsonPayload` contribution (built by the per-step request structs
/// below), nested under `"payload"` here and given a `"version"` field
/// upstream adds to every step identically.
private func hiChainValueObject(context: HiChainContext, step: Int, payload: [String: Any]) -> [String: Any] {
    var payload = payload
    payload["version"] = ["minVersion": "1.0.0", "currentVersion": "2.0.16"]
    var value: [String: Any] = [
        "authForm": 0,
        "payload": payload,
        "groupAndModuleVersion": "2.0.1",
        "message": hiChainMessageId(step: step, operation: context.operation),
    ]
    // Upstream: `if (operationCode == 0x01) { ... }` — only the .auth
    // cycle's requests carry these group-bootstrapping fields.
    if context.operation == .auth {
        let selfAuthIdString = String(decoding: context.selfAuthId, as: UTF8.self)
        value["requestId"] = String(context.requestId)
        value["groupId"] = context.groupId
        value["groupName"] = "health_group_name"
        value["groupOp"] = 2
        value["groupType"] = 256
        value["peerDeviceId"] = selfAuthIdString
        value["connDeviceId"] = selfAuthIdString
        value["appId"] = "com.huawei.health"
        value["ownerName"] = ""
    }
    return value
}

/// Upstream's shared `HiChain.Request` TLV tail: tag `0x01` = JSON
/// string of `value`, tag `0x02` = the operation code byte, tag `0x03`
/// = the request id as an 8-byte big-endian field
/// (`ByteBuffer.allocate(8).putLong(requestId)`, matched exactly by
/// `HuaweiTLV.put(_:Int64)`).
private func hiChainRequestTLV(context: HiChainContext, value: [String: Any]) throws -> HuaweiTLV {
    let data = try JSONSerialization.data(withJSONObject: value)
    guard let json = String(data: data, encoding: .utf8) else {
        throw TLVParseError("HiChain request: JSON payload was not valid UTF-8")
    }
    return HuaweiTLV()
        .put(0x01, json)
        .put(0x02, context.operation.hiChainOperationCode)
        .put(0x03, context.requestId)
}

// MARK: - Step 1

/// Upstream's `HiChain.Request.StepOne`. The `.bind`-only extra fields
/// (`pkgName`/`serviceType`/`keyLength` in the payload, `isDeviceLevel`
/// in the outer value) are upstream's own asymmetry between the two
/// cycles, reproduced as-is.
public struct HiChainStepOneRequest: Equatable {
    public var context: HiChainContext
    /// Upstream: `randSelf`, 16 random bytes generated fresh for this
    /// cycle. Sent as JSON field `isoSalt` despite the name — it's this
    /// side's own nonce, not a key-derivation salt.
    public var randSelf: [UInt8]
    /// Upstream: `seed`, 32 random bytes generated fresh for this
    /// cycle — the PSK derivation's HMAC message (see
    /// `hiChainDerivePSK` in HiChainSequence.swift).
    public var seed: [UInt8]

    public init(context: HiChainContext, randSelf: [UInt8], seed: [UInt8]) {
        self.context = context
        self.randSelf = randSelf
        self.seed = seed
    }

    public func buildRequestTLV() throws -> HuaweiTLV {
        var payload: [String: Any] = [
            "isoSalt": HuaweiCrypto.hexdump(randSelf),
            "peerAuthId": HuaweiCrypto.hexdump(context.selfAuthId),
            "operationCode": Int(context.operation.hiChainOperationCode),
            "seed": HuaweiCrypto.hexdump(seed),
            "peerUserType": 0,
        ]
        var value: [String: Any]
        if context.operation == .bind {
            payload["pkgName"] = "com.huawei.devicegroupmanage"
            payload["serviceType"] = context.groupId
            payload["keyLength"] = 0x20
            value = hiChainValueObject(context: context, step: 1, payload: payload)
            value["isDeviceLevel"] = false
        } else {
            value = hiChainValueObject(context: context, step: 1, payload: payload)
        }
        return try hiChainRequestTLV(context: context, value: value)
    }
}

// MARK: - Step 2

/// Upstream's `HiChain.Request.StepTwo`.
public struct HiChainStepTwoRequest: Equatable {
    public var context: HiChainContext
    /// Upstream: `selfToken = HMAC-SHA256(key: psk, message: randSelf‖
    /// randPeer‖authIdPeer‖authIdSelf)` — see `hiChainStepOneSelfToken`
    /// in HiChainSequence.swift.
    public var selfToken: [UInt8]

    public init(context: HiChainContext, selfToken: [UInt8]) {
        self.context = context
        self.selfToken = selfToken
    }

    public func buildRequestTLV() throws -> HuaweiTLV {
        let payload: [String: Any] = [
            "peerAuthId": HuaweiCrypto.hexdump(context.selfAuthId),
            "token": HuaweiCrypto.hexdump(selfToken),
        ]
        var value = hiChainValueObject(context: context, step: 2, payload: payload)
        if context.operation == .bind {
            value["isDeviceLevel"] = false
        }
        return try hiChainRequestTLV(context: context, value: value)
    }
}

// MARK: - Step 3

/// Upstream's `HiChain.Request.StepThree`. Upstream only ever
/// *constructs* this for `operation == .auth` — `.bind` skips step 3's
/// wire message entirely (see `hiChainMessageId` above) — but nothing
/// stops a caller from building one for `.bind` too; whether to enforce
/// that is left to whatever drives a live exchange, matching this
/// project's existing convention of leaving response/state checks to
/// the caller (see `AuthResponse` in PairingPackets.swift).
public struct HiChainStepThreeRequest: Equatable {
    public var context: HiChainContext
    /// Upstream: a fresh random 12-byte nonce, used as the AES-GCM IV.
    public var nonce: [UInt8]
    /// Upstream: `encData = AES-256-GCM-encrypt(challenge, key:
    /// sessionKey, iv: nonce, aad: "hichain_iso_exchange")` — see
    /// `hiChainStepThreeEncryptChallenge` in HiChainSequence.swift.
    public var encData: [UInt8]

    public init(context: HiChainContext, nonce: [UInt8], encData: [UInt8]) {
        self.context = context
        self.nonce = nonce
        self.encData = encData
    }

    public func buildRequestTLV() throws -> HuaweiTLV {
        let payload: [String: Any] = [
            "nonce": HuaweiCrypto.hexdump(nonce),
            "encData": HuaweiCrypto.hexdump(encData),
        ]
        let value = hiChainValueObject(context: context, step: 3, payload: payload)
        return try hiChainRequestTLV(context: context, value: value)
    }
}

// MARK: - Step 4

/// Upstream's `HiChain.Request.StepFour`, sent by both cycles.
public struct HiChainStepFourRequest: Equatable {
    public var context: HiChainContext
    /// Upstream: a fresh random 12-byte nonce, used as the AES-GCM IV.
    public var nonce: [UInt8]
    /// Upstream: `encResult = AES-256-GCM-encrypt([0,0,0,0], key:
    /// sessionKey, iv: nonce, aad: "hichain_iso_result")` — see
    /// `hiChainStepFourEncryptResult` in HiChainSequence.swift.
    public var encResult: [UInt8]

    public init(context: HiChainContext, nonce: [UInt8], encResult: [UInt8]) {
        self.context = context
        self.nonce = nonce
        self.encResult = encResult
    }

    public func buildRequestTLV() throws -> HuaweiTLV {
        let payload: [String: Any] = [
            "nonce": HuaweiCrypto.hexdump(nonce),
            "encResult": HuaweiCrypto.hexdump(encResult),
            "operationCode": Int(context.operation.hiChainOperationCode),
        ]
        let value = hiChainValueObject(context: context, step: 4, payload: payload)
        return try hiChainRequestTLV(context: context, value: value)
    }
}

// MARK: - Response

/// Errors `HiChainResponse.init(tlv:)` and the step-data parsers below
/// can throw.
public enum HiChainResponseError: Error, Equatable {
    /// A hex-encoded field (`isoSalt`, `peerAuthId`, `token`, `nonce`,
    /// `encAuthToken`, `returnCodeMac`) isn't well-formed hex. Upstream's
    /// own decoder, `GB.hexStringToByteArray`, has no real handling for
    /// this either: an odd-length string overruns its loop and throws
    /// `StringIndexOutOfBoundsException` in Java, and a non-hex-digit
    /// character makes `Character.digit` return `-1`, silently folded
    /// into a wrong byte via bit-shifts. Both become this one typed,
    /// catchable error here — a HiChain response malformed enough to
    /// hit either case is not safe to decode into a silently-wrong key
    /// or token.
    case invalidHexField(String)
    /// Tag `0x01`'s JSON string wasn't an object, or had no `"payload"`
    /// object, or a step's expected fields inside `payload` were
    /// missing or the wrong type.
    case malformedPayload
    /// `type == 0` but `payload` has none of `isoSalt`/`returnCodeMac`/
    /// `encAuthToken`. Upstream's own `if/else if` ladder has no `else`
    /// here — it just leaves `step` and every `stepNData` field unset,
    /// which `GetHiChainRequest.processResponse` would then read as
    /// `step == 0` and silently fall through its own `if/else if`
    /// ladder doing nothing. Modeled here as a thrown error instead,
    /// since a response this project can't dispatch isn't safe to treat
    /// as "nothing happened".
    case unrecognizedStep
}

/// Upstream's `HiChain.Response.Step1Data`.
public struct HiChainStep1Data: Equatable {
    public var isoSalt: [UInt8]
    public var peerAuthId: [UInt8]
    public var peerUserType: Int
    public var token: [UInt8]

    init(payload: [String: Any]) throws {
        guard
            let isoSaltHex = payload["isoSalt"] as? String,
            let peerAuthIdHex = payload["peerAuthId"] as? String,
            let peerUserType = payload["peerUserType"] as? Int,
            let tokenHex = payload["token"] as? String
        else {
            throw HiChainResponseError.malformedPayload
        }
        self.isoSalt = try hiChainHexDecode(isoSaltHex)
        self.peerAuthId = try hiChainHexDecode(peerAuthIdHex)
        self.peerUserType = peerUserType
        self.token = try hiChainHexDecode(tokenHex)
    }
}

/// Upstream's `HiChain.Response.Step2Data`.
public struct HiChainStep2Data: Equatable {
    public var returnCodeMac: [UInt8]

    init(payload: [String: Any]) throws {
        guard let returnCodeMacHex = payload["returnCodeMac"] as? String else {
            throw HiChainResponseError.malformedPayload
        }
        self.returnCodeMac = try hiChainHexDecode(returnCodeMacHex)
    }
}

/// Upstream's `HiChain.Response.Step3Data`.
public struct HiChainStep3Data: Equatable {
    public var nonce: [UInt8]
    public var encAuthToken: [UInt8]

    init(payload: [String: Any]) throws {
        guard
            let nonceHex = payload["nonce"] as? String,
            let encAuthTokenHex = payload["encAuthToken"] as? String
        else {
            throw HiChainResponseError.malformedPayload
        }
        self.nonce = try hiChainHexDecode(nonceHex)
        self.encAuthToken = try hiChainHexDecode(encAuthTokenHex)
    }
}

/// Upstream's `HiChain.Response.Step4Data`: just the raw TLV tag `0x01`
/// string (`type != 0`, so `parseTlv` never treats it as JSON). Nothing
/// in `GetHiChainRequest.processResponse` reads this value — it's
/// captured here only because upstream captures it too, not because
/// this project has a known use for it yet.
public struct HiChainStep4Data: Equatable {
    public var data: String?
}

/// Which step's data a `HiChainResponse` carries.
public enum HiChainStepData: Equatable {
    case step1(HiChainStep1Data)
    case step2(HiChainStep2Data)
    case step3(HiChainStep3Data)
    case step4(HiChainStep4Data)
}

/// Upstream's `HiChain.Response.parseTlv`. `errorCode` is `0` unless a
/// `type == 0` response's payload explicitly carries one (upstream:
/// a plain instance field, checked by `GetHiChainRequest.processResponse`
/// before it even looks at `step`).
public struct HiChainResponse: Equatable {
    public var data: HiChainStepData
    public var errorCode: Int

    public init(tlv: HuaweiTLV) throws {
        let type = try tlv.byte(0x04)
        if type == 0x00 {
            guard
                let root = try JSONSerialization.jsonObject(with: Data(try tlv.string(0x01).utf8)) as? [String: Any],
                let payload = root["payload"] as? [String: Any]
            else {
                throw HiChainResponseError.malformedPayload
            }
            errorCode = (payload["errorCode"] as? Int) ?? 0
            if payload["isoSalt"] != nil {
                data = .step1(try HiChainStep1Data(payload: payload))
            } else if payload["returnCodeMac"] != nil {
                data = .step2(try HiChainStep2Data(payload: payload))
            } else if payload["encAuthToken"] != nil {
                data = .step3(try HiChainStep3Data(payload: payload))
            } else {
                throw HiChainResponseError.unrecognizedStep
            }
        } else {
            errorCode = 0
            data = .step4(HiChainStep4Data(data: try? tlv.string(0x01)))
        }
    }
}

/// Inverse of `HuaweiCrypto.hexdump`. See `HiChainResponseError
/// .invalidHexField` above for why malformed input is rejected rather
/// than silently truncated or corrupted, unlike either of upstream's
/// own hex decoders (`GB.hexStringToByteArray`, used here; and the
/// differently-behaved `StringUtils.hexToBytes`, which pads an
/// odd-length input instead of crashing — not the one this path uses).
func hiChainHexDecode(_ hex: String) throws -> [UInt8] {
    guard hex.count % 2 == 0 else {
        throw HiChainResponseError.invalidHexField(hex)
    }
    var bytes = [UInt8]()
    bytes.reserveCapacity(hex.count / 2)
    var chars = Substring(hex)
    while !chars.isEmpty {
        let hi = chars.removeFirst()
        let lo = chars.removeFirst()
        guard let hiValue = hi.hexDigitValue, let loValue = lo.hexDigitValue else {
            throw HiChainResponseError.invalidHexField(hex)
        }
        bytes.append(UInt8(hiValue << 4 | loValue))
    }
    return bytes
}
