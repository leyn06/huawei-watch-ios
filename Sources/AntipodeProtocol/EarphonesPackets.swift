// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/Earphones.java
//     Copyright (C) 2024-2025 Martin.JM, Ilya Nikitenkov
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// A non-P2P top-level service (service id 0x2B): FreeBuds-style
// earphone controls -- the overall audio mode (off/ANC/transparency),
// per-sub-mode settings (ANC strength, "clear voice"/voice-boost
// on/off), pause-when-removed-from-ear, in-ear detection state, and a
// "better audio quality" toggle. Upstream's own header comment credits
// https://mmk.pw/en/posts/freebuds-4i-proto/ and a handful of other
// community reverse-engineering writeups as its source, not Huawei
// documentation.
//
// The enum values used below (`EarphonesAudioMode`, `EarphonesANCMode`,
// `EarphonesVoiceBoostMode`, `EarphonesAudioQualityMode`) don't live in
// Earphones.java itself -- upstream nests them inside four separate
// request-builder/orchestration classes under
// `service/devices/huawei/requests/` (`SetAudioModeRequest.AudioMode`,
// `SetANCModeRequest.ANCMode`, `SetVoiceBoostRequest.VoiceBoostMode`,
// `SetBetterAudioQualityRequest.AudioQualityMode`). Those
// request-builder classes are themselves out of this project's scope
// (see `Commands.swift`'s header: the stateful BLE-orchestration layer
// depends on the crypto/handshake layer ported separately) -- they
// were read here only as the sole source for these byte codes, not
// ported as a whole.

import Foundation

/// `Earphones.id` upstream.
public enum EarphonesService {
    public static let id: UInt8 = 0x2B
}

/// `SetAudioModeRequest.AudioMode` upstream (in the request-builder
/// layer, not `Earphones.java` itself -- see this file's header).
/// Doubles as a "which sub-mode am I configuring" discriminator byte
/// for the `0x02`-tagged payloads below (`SetANCModeRequest`/
/// `SetVoiceBoostRequest` each send `.anc`'s or `.transparency`'s raw
/// value as their payload's first byte, not their own mode's value).
public enum EarphonesAudioMode: UInt8 {
    case off = 0x00
    case anc = 0x01
    case transparency = 0x02
}

/// `SetANCModeRequest.ANCMode` upstream.
public enum EarphonesANCMode: UInt8 {
    case normal = 0x00
    case comfort = 0x01
    case ultra = 0x02
    case dynamic = 0x03
}

/// `SetVoiceBoostRequest.VoiceBoostMode` upstream (Gadgetbridge's own
/// settings UI calls this feature "clear voice"). Note the codes are
/// **not** the usual `0`/`1` off/on pair this project sees almost
/// everywhere else -- `on = 0x01`, `off = 0x02`, confirmed directly
/// from source, not a transcription slip.
public enum EarphonesVoiceBoostMode: UInt8 {
    case on = 0x01
    case off = 0x02
}

/// `SetBetterAudioQualityRequest.AudioQualityMode` upstream.
public enum EarphonesAudioQualityMode: UInt8 {
    case off = 0x00
    case on = 0x01
}

// MARK: - InEarState (command 0x03)

/// `Earphones.InEarStateResponse` upstream (command 0x03): watch ->
/// phone-only, so this file has no request builder for it, only a
/// parser. No enum or named meaning exists upstream for any in-ear
/// state byte value (confirmed by grep -- there's no accompanying
/// `InEarState` enum anywhere in this codebase), so both fields stay
/// raw bytes here rather than being guessed into named cases.
public struct EarphonesInEarState: Equatable {
    public var leftState: UInt8
    public var rightState: UInt8

    /// Upstream's own default for a missing tag is `(byte) -1`, i.e.
    /// the bit pattern `0xFF` -- almost certainly an "unknown"
    /// sentinel, though upstream never says so explicitly. Because
    /// both underlying reads already default rather than throw,
    /// `parse` is non-throwing, the same shape as
    /// `FileUploadPackets.swift`'s `FileUploadDeviceResponse.parse`.
    public static func parse(_ tlv: HuaweiTLV) -> EarphonesInEarState {
        EarphonesInEarState(
            leftState: tlv.byte(0x08, default: 0xFF),
            rightState: tlv.byte(0x09, default: 0xFF)
        )
    }
}

// MARK: - SetAudioMode / SetANCMode / SetVoiceBoost (command 0x04)
//
// All three request types below share the identical command id --
// `Earphones.SetAudioModeRequest.id`, `Earphones.SetANCModeRequest.id`,
// and `Earphones.SetVoiceBoostRequest.id` are all literally `0x04` in
// upstream's own source, confirmed by reading the file directly, not
// assumed from similar-looking names. They're told apart by which TLV
// tag they use (`0x01` for the overall audio mode, `0x02` for a
// per-sub-mode setting) and, for the two `0x02`-tagged ones, by a
// leading discriminator byte identifying *which* sub-mode the second
// byte's value applies to. Kept as three separate functions rather
// than collapsed into one shared helper, mirroring upstream's own
// choice to keep them as three separate nested classes instead of one.

/// `Earphones.SetAudioModeRequest` upstream: switches the earphones'
/// overall audio mode (off / ANC / transparency). The payload's second
/// byte is upstream's own `newState == AudioMode.OFF ? 0x00 : (byte)
/// 0xff` -- an enable flag that's `0x00` only for `.off`, `0xFF` for
/// either of the other two modes, not a value tied to the specific
/// mode chosen.
public enum EarphonesSetAudioModeRequest {
    public static let commandId: UInt8 = EarphonesCommand.setAudioSubMode.rawValue

    public static func payload(mode: EarphonesAudioMode) -> [UInt8] {
        let enableFlag: UInt8 = mode == .off ? 0x00 : 0xFF
        return HuaweiTLV()
            .put(0x01, [mode.rawValue, enableFlag])
            .serialize()
    }
}

/// `Earphones.SetANCModeRequest` upstream: sets the ANC strength level
/// while in ANC mode. The payload's first byte is always
/// `EarphonesAudioMode.anc`'s raw value (`0x01`) -- a discriminator
/// identifying "this `0x02` payload configures the ANC sub-mode", not
/// this request's own mode value.
public enum EarphonesSetANCModeRequest {
    public static let commandId: UInt8 = EarphonesCommand.setAudioSubMode.rawValue

    public static func payload(mode: EarphonesANCMode) -> [UInt8] {
        HuaweiTLV()
            .put(0x02, [EarphonesAudioMode.anc.rawValue, mode.rawValue])
            .serialize()
    }
}

/// `Earphones.SetVoiceBoostRequest` upstream: toggles "clear
/// voice"/voice-boost while in transparency mode. The payload's first
/// byte is always `EarphonesAudioMode.transparency`'s raw value
/// (`0x02`) -- the same discriminator role as `EarphonesAudioMode.anc`
/// plays for `EarphonesSetANCModeRequest` above.
public enum EarphonesSetVoiceBoostRequest {
    public static let commandId: UInt8 = EarphonesCommand.setAudioSubMode.rawValue

    public static func payload(mode: EarphonesVoiceBoostMode) -> [UInt8] {
        HuaweiTLV()
            .put(0x02, [EarphonesAudioMode.transparency.rawValue, mode.rawValue])
            .serialize()
    }
}

// MARK: - SetPauseWhenRemovedFromEar (command 0x10)

/// `Earphones.SetPauseWhenRemovedFromEar` upstream (command 0x10): a
/// plain on/off toggle. Upstream's own comment, `// TODO: enum for new
/// state`, is left as a plain `Bool` parameter here too -- there's
/// nothing further to resolve, since upstream itself only ever treats
/// this as a boolean.
public enum EarphonesSetPauseWhenRemovedFromEarRequest {
    public static let commandId: UInt8 = EarphonesCommand.setPauseWhenRemovedFromEar.rawValue

    public static func payload(enabled: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, enabled).serialize()
    }
}

// MARK: - GetAudioMode (command 0x2A)

/// `Earphones.GetAudioModeRequest.Request` upstream (command 0x2A): a
/// bare query, no parameters. **Flagged, not silently fixed**:
/// upstream's own constructor never assigns `this.tlv` at all (unlike
/// its sibling `GetBetterAudioQuality.Request` below, which has the
/// identical empty-constructor shape but explicitly sets `this.tlv =
/// new HuaweiTLV()`) -- serializing it as shipped would throw a
/// `NullPointerException` in the generic `HuaweiPacket.serialize()`
/// path. This reads as a plain oversight (a missing initializer line),
/// not a deliberate different wire shape, so this port gives it the
/// same empty-TLV payload its sibling's explicit initialization
/// implies was intended, while recording the discrepancy here rather
/// than silently assuming it away.
public enum EarphonesGetAudioModeRequest {
    public static let commandId: UInt8 = EarphonesCommand.getAudioMode.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().serialize()
    }
}

/// Parses `Earphones.GetAudioModeRequest.Response` upstream.
/// `fullState` is `getShort(0x01)` (a plain 2-byte big-endian signed
/// read); `state` is upstream's own `(byte) this.fullState` -- a
/// narrowing cast that keeps only the low 8 bits of `fullState`,
/// carrying no further documented meaning (upstream's own comment:
/// `// TODO: enum`).
public struct EarphonesAudioModeState: Equatable {
    public var fullState: Int16
    public var state: UInt8

    public static func parse(_ tlv: HuaweiTLV) throws -> EarphonesAudioModeState {
        let fullState = try tlv.int16(0x01)
        return EarphonesAudioModeState(
            fullState: fullState,
            state: UInt8(truncatingIfNeeded: fullState)
        )
    }
}

// MARK: - SetBetterAudioQuality (command 0xA2)

/// `Earphones.SetBetterAudioQuality` upstream (command 0xA2).
/// Upstream's own `Response.parseTlv()` override is empty but for a
/// `// TODO:` comment -- confirmed from source to genuinely read
/// nothing yet, not merely undocumented here, so no response parser is
/// ported for it.
public enum EarphonesSetBetterAudioQualityRequest {
    public static let commandId: UInt8 = EarphonesCommand.setBetterAudioQuality.rawValue

    public static func payload(mode: EarphonesAudioQualityMode) -> [UInt8] {
        HuaweiTLV().put(0x01, mode.rawValue).serialize()
    }
}

// MARK: - GetBetterAudioQuality (command 0xA3)

/// `Earphones.GetBetterAudioQuality.Request` upstream (command 0xA3):
/// a bare query, no parameters. Unlike `GetAudioModeRequest.Request`
/// above, this sibling class *does* explicitly initialize `this.tlv =
/// new HuaweiTLV()` -- the asymmetry this file's `EarphonesGetAudioModeRequest`
/// doc comment relies on as evidence of what that other class's
/// missing initializer was meant to produce.
public enum EarphonesGetBetterAudioQualityRequest {
    public static let commandId: UInt8 = EarphonesCommand.getBetterAudioQuality.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().serialize()
    }
}

/// Parses `Earphones.GetBetterAudioQuality.Response` upstream:
/// `AudioQualityMode.fromBoolean(this.tlv.getByte(0x02, (byte) 0) ==
/// 1)`. Because the underlying read already defaults rather than
/// throws, this parser is non-throwing.
public enum EarphonesGetBetterAudioQualityResponse {
    public static func parse(_ tlv: HuaweiTLV) -> EarphonesAudioQualityMode {
        tlv.byte(0x02, default: 0) == 1 ? .on : .off
    }
}
