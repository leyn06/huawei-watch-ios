// Antipode — an independent iOS client for Huawei wearables
//
// This file is a Swift port of the remaining, previously-unported
// commands of the DeviceConfig top-level service (service id 0x01)
// from:
//
//     Gadgetbridge — devices/huawei/packets/DeviceConfig.java
//                    (SupportedServices, DateFormat, TimeRequest,
//                    ProductInfo, BatteryLevel, ActivateOnLiftRequest,
//                    DndDeleteRequest, DndAddRequest,
//                    FactoryResetRequest, PhoneInfo,
//                    NavigateOnRotateRequest, WearLocationRequest,
//                    DndLiftWristType, GetDefaultSwitch,
//                    AcceptAgreement, TimeZoneIdRequest,
//                    ConnectStatusRequest, ExpandCapability, WearStatus,
//                    SetUpDeviceStatusRequest, ReverseCapabilities,
//                    ActivityType)
//                    devices/huawei/HuaweiUtil.java
//                    (getTimeAndZoneId, shared by TimeRequest and
//                    TimeZoneIdRequest)
//     Copyright (C) 2024 Damien Gaignon, Martin.JM, Vitalii Tomin and
//     other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// This file is the result of a line-by-line completeness audit of
// DeviceConfig.java against this project's existing ports
// (PairingPackets.swift, DeviceCapabilityPackets.swift,
// PermissionCheckPackets.swift, CameraRemotePackets.swift) and the
// `DeviceConfigCommand` enum in Commands.swift. Every command ported
// here already had an enum case except `activityType` (0x12), which
// had a doc comment confirming it live but, it turns out, no actual
// Swift request/response type — now added alongside the rest.
//
// Deliberately NOT ported here (see Commands.swift's doc comment on
// `supportedCommands`):
//   - `SupportedCommands` (0x03)'s `Request`: its MTU/slice-size-
//     chunking logic is tied to connection-layer state out of scope.
//     (Its static lookup table and `Response` decoding are *not* out
//     of scope and are ported separately — see
//     `SupportedCommandsPackets.swift`.)
// `HiChain` (0x28) was also deferred here at first ("a large multi-step
// security handshake, too large for this pass") but is no longer out of
// scope — its wire shapes are ported in `HiChainPackets.swift` and its
// crypto math in `HiChainSequence.swift`; see `case hiChain` in
// Commands.swift for what that is and isn't.
//
// Running tally of commands in this service whose own upstream
// `Response.parseTlv()` is a confirmed no-op (reads nothing at all),
// so this port has no corresponding Swift Response type for them:
// `activityType`, `menstrual`/`modifyTime` (MenstrualPackets.swift),
// `hrRriTest`/`openOrClose` (HrRriTestPackets.swift),
// `getDefaultSwitch`, `wearStatus`, `reverseCapabilities` — six so far.
//
// Two naming notes, following the precedent already established by
// `WeatherForecastEcho` (WeatherPackets.swift) and
// `MusicControlUploadFileInfoRequest`: `SupportedServices.java`'s
// `OutgoingRequest` and `DateFormat.java`'s `OutgoingRequest` are both,
// despite the name, parse-only/inbound types that are never actually
// sent (both set `this.complete = false`; `SupportedServices`'s even
// overrides `serialize()` to return `null`). Renamed here to
// `SupportedServicesEcho`/`DateFormatEcho` to avoid the misleading
// "Request" suffix, with this note as the cross-reference.

import Foundation

// MARK: - Shared helpers

/// Mirrors `HuaweiUtil.getTimeAndZoneId`'s hour/minute offset encoding
/// (the first 6 bytes of it, specifically): a negative UTC offset is
/// flagged by adding 128 to the (now-positive) hour count rather than
/// via a sign bit, narrowed exactly like Java's own `(byte)` cast
/// (two's-complement truncation, so e.g. a -12h offset's hour byte is
/// `140` truncated to `-116`, not a crash); the minute byte keeps
/// Java's own truncating-toward-zero division/remainder sign, so a
/// negative offset's minute byte is itself negative. Both callers
/// (`TimeRequest`/`TimeZoneIdRequest`) only ever consume these two
/// bytes as one big-endian `Int16` (`ByteBuffer.getShort`), which this
/// helper produces directly rather than round-tripping through a
/// literal two-byte buffer.
func packedHuaweiUtcOffset(utcOffsetSeconds: Int) -> Int16 {
    let hourByte = UInt8(bitPattern: utcOffsetSeconds < 0
        ? Int8(truncatingIfNeeded: (-utcOffsetSeconds) / 3600 + 128)
        : Int8(truncatingIfNeeded: utcOffsetSeconds / 3600))
    let minuteByte = UInt8(bitPattern: Int8(truncatingIfNeeded: (utcOffsetSeconds / 60) % 60))
    return Int16(bitPattern: (UInt16(hourByte) << 8) | UInt16(minuteByte))
}

/// Mirrors Java's `String.trim()` (used by `ProductInfo.Response` on
/// `productModel`): strips leading/trailing characters whose scalar
/// value is `<= U+0020`, which is narrower than Swift's
/// `.whitespacesAndNewlines` character set (broader Unicode
/// whitespace) -- faithfully reproducing Java's exact, narrower
/// definition rather than substituting Swift's.
func javaTrim(_ s: String) -> String {
    var scalars = Array(s.unicodeScalars)
    while let first = scalars.first, first.value <= 0x20 { scalars.removeFirst() }
    while let last = scalars.last, last.value <= 0x20 { scalars.removeLast() }
    return String(String.UnicodeScalarView(scalars))
}

// MARK: - ActivateOnLiftRequest (0x09)

public enum ActivateOnLiftRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.activateOnLift.rawValue

    public static func payload(activate: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, activate).serialize()
    }
}

// MARK: - DndDeleteRequest (0x0B) / DndAddRequest (0x0C)

/// Deletes all DND rules. Fixed payload, no parameters upstream.
public enum DndDeleteRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.dndDelete.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x81, object: HuaweiTLV().put(0x02, UInt8(0x01))).serialize()
    }
}

/// Adds/replaces a DND rule. `cycle`/`dndLiftWristType` are Java `int`
/// parameters upstream, narrowed via a bare `(byte)`/`(short)` cast
/// before being written -- mirrored here with `truncatingIfNeeded`
/// rather than widening the public parameter types to match the
/// narrower wire size.
public enum DndAddRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.dndAdd.rawValue

    public static func payload(
        dndEnable: Bool,
        start: [UInt8],
        end: [UInt8],
        cycle: Int,
        dndLiftWristType: Int,
        allowDndLiftWrist: Bool
    ) -> [UInt8] {
        let dndTlv = HuaweiTLV()
            .put(0x02, UInt8(0x01))
            .put(0x03, dndEnable)
            .put(0x04, UInt8(0x00))
            .put(0x05, start)
            .put(0x06, end)
            .put(0x07, UInt8(truncatingIfNeeded: cycle))
        if allowDndLiftWrist {
            dndTlv.put(0x08, Int16(truncatingIfNeeded: dndLiftWristType))
        }
        return HuaweiTLV().put(0x81, object: dndTlv).serialize()
    }
}

// MARK: - FactoryResetRequest (0x0D)

public enum FactoryResetRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.factoryReset.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, UInt8(0x01)).serialize()
    }
}

// MARK: - PhoneInfo (0x10)

/// Builds the plaintext payload for `PhoneInfo.Request`: for each
/// requested-info tag byte, the phone sends back a *canned* value --
/// upstream deliberately fakes most fields rather than reporting the
/// phone's real info. Each case's upstream comment names the
/// real-world field it's forcing; reproduced verbatim below (tags
/// `0x00`/`0x0F` write nothing at all, not even a bare tag marker --
/// distinct from `0x02`/`0x04`/`0x15`, which write a bare tag with an
/// implicit empty value).
public enum PhoneInfoRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.phoneInfo.rawValue

    public static func payload(phoneInfo: [UInt8]) -> [UInt8] {
        let tlv = HuaweiTLV()
        for b in phoneInfo {
            switch b {
            case 0x00, 0x0F:
                break
            case 0x02: // Force phone manufacturer to ""
                tlv.put(b)
            case 0x04: // Force phone model to ""
                tlv.put(b)
            case 0x08: // Force Android version to "14"
                tlv.put(b, "14")
            case 0x11: // Force AppVersion to 16.0.8.300
                tlv.put(b, Int32(1_600_008_300))
            case 0x15: // Force buildOSPlatformVersion to ""
                tlv.put(b)
            default: // 0x10 EmuiBuildVersion, 0x13 buildOsEnable,
                     // 0x14 buildOSApiVersion, 0x16 phoneCapability,
                     // and any other byte upstream didn't name -- all
                     // forced to a single zero byte.
                tlv.put(b, UInt8(0x00))
            }
        }
        return tlv.serialize()
    }
}

/// Parses `PhoneInfo.Response`. Notable upstream quirk, faithfully
/// reproduced: when not a bare ack, upstream sizes the `info` byte
/// array to `this.tlv.length()` -- the serialized **byte** length of
/// the whole TLV, not its element count -- then only fills the first
/// `elementCount` slots (one tag byte per element, via
/// `this.tlv.get()`). Since every element costs at least 2 serialized
/// bytes, `length() >= 2 * elementCount` always holds, so the array
/// is over-allocated and never overflows, but its trailing entries
/// are zero-initialized padding, not a meaningful tag `0x00`.
/// `info.count` is therefore larger than the number of tags actually
/// present; this is not a bug in this port.
public struct PhoneInfoResponse: Equatable {
    public let isAck: Bool
    public let info: [UInt8]?

    public static func parse(_ tlv: HuaweiTLV) -> PhoneInfoResponse {
        if tlv.elements.count == 1,
           HuaweiResultCode.read(from: tlv)?.rawValue == HuaweiResultCode.success.rawValue {
            return PhoneInfoResponse(isAck: true, info: nil)
        }
        var info = [UInt8](repeating: 0, count: tlv.length)
        for (i, element) in tlv.elements.enumerated() {
            info[i] = element.tag
        }
        return PhoneInfoResponse(isAck: false, info: info)
    }
}

// MARK: - NavigateOnRotateRequest (0x1B) / WearLocationRequest (0x1A)

public enum NavigateOnRotateRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.navigateOnRotate.rawValue

    public static func payload(navigate: Bool) -> [UInt8] {
        HuaweiTLV().put(0x01, navigate).serialize()
    }
}

public enum WearLocationRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.wearLocation.rawValue

    public static func payload(location: UInt8) -> [UInt8] {
        HuaweiTLV().put(0x01, location).serialize()
    }
}

// MARK: - DndLiftWristType (0x1D)

public enum DndLiftWristTypeRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.dndLiftWristType.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `dndLiftWristType` is a Java `short` widened to `int` on assignment
/// upstream (`(int) this.tlv.getShort(0x01)`) -- a sign-extending
/// widen, not a narrowing cast, mirrored by reading the `Int16` and
/// converting to `Int` directly.
public struct DndLiftWristTypeResponse: Equatable {
    public let dndLiftWristType: Int

    public static func parse(_ tlv: HuaweiTLV) throws -> DndLiftWristTypeResponse {
        DndLiftWristTypeResponse(dndLiftWristType: Int(try tlv.int16(0x01)))
    }
}

// MARK: - GetDefaultSwitchRequest (0x21)

/// Bare-tag-marker request. `Response.parseTlv()` is a confirmed
/// no-op upstream -- see this file's header tally -- so there's no
/// corresponding Swift Response type.
public enum GetDefaultSwitchRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.getDefaultSwitch.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

// MARK: - AcceptAgreementRequest (0x30)

/// Sends three fixed agreement-acceptance blocks under one `0x81`
/// container, each shaped `{name, 0x04=0x01, version, timestamp}`.
/// `timestamp` is `String.valueOf(System.currentTimeMillis())`
/// upstream -- a **string** of the epoch-milliseconds value, not a
/// binary integer -- so the caller supplies the millis and this
/// function stringifies it, matching upstream exactly rather than
/// writing a binary field that would parse differently. Notably,
/// upstream's own constructor never sets `this.complete = true`,
/// unlike every other request in this service -- flagged, not
/// "fixed", per this project's rule of transcribing upstream quirks
/// rather than smoothing them over.
public enum AcceptAgreementRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.acceptAgreement.rawValue

    private static let agreementVersion = "20230508-20230508-0-0"

    private static func agreement(name: String, timestampMillis: Int64) -> HuaweiTLV {
        HuaweiTLV()
            .put(0x03, name)
            .put(0x04, UInt8(0x01))
            .put(0x05, agreementVersion)
            .put(0x06, String(timestampMillis))
    }

    public static func payload(timestampMillis: Int64) -> [UInt8] {
        let list = HuaweiTLV()
            .put(0x82, object: agreement(name: "software_update_service_statement", timestampMillis: timestampMillis))
            .put(0x82, object: agreement(name: "device_information_management", timestampMillis: timestampMillis))
            .put(0x82, object: agreement(name: "user_license_agreement", timestampMillis: timestampMillis))
        return HuaweiTLV().put(0x81, object: list).serialize()
    }
}

// MARK: - ConnectStatusRequest (0x35)

public enum ConnectStatusRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.connectStatus.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, UInt8(0x01)).serialize()
    }
}

// MARK: - ExpandCapability (0x37)

public enum ExpandCapabilityRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.expandCapability.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// `expandCapabilities` is read as raw, unguarded bytes upstream
/// (`this.tlv.getBytes(0x01)`, no decoding attempted) -- not to be
/// confused with `ReverseCapabilitiesRequest`'s own, differently
/// hardcoded 4-byte bitmap below. This is also the confirmed missing
/// piece `WeatherPackets.swift`'s `WeatherSettings.uvIndexSupported`
/// doc comment already pointed to ("// ExpandCapabilityRequest",
/// upstream's own comment) as coming from "a capability packet outside
/// Weather.java entirely" -- resolved here, not acted on there, since
/// decoding which bit of `expandCapabilities` means UV-index support
/// isn't itself confirmed.
public struct ExpandCapabilityResponse: Equatable {
    public let expandCapabilities: [UInt8]

    public static func parse(_ tlv: HuaweiTLV) throws -> ExpandCapabilityResponse {
        ExpandCapabilityResponse(expandCapabilities: try tlv.bytes(0x01))
    }
}

// MARK: - WearStatusRequest (0x3D)

/// Bare-tag-marker request. `Response.parseTlv()` is a confirmed
/// no-op upstream -- see this file's header tally.
public enum WearStatusRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.wearStatus.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

// MARK: - SetUpDeviceStatusRequest (0x3E)

/// `relationShip` is a Java `int` parameter narrowed via a bare
/// `(byte)` cast before being written -- mirrored with
/// `truncatingIfNeeded` rather than narrowing the public parameter
/// type.
public enum SetUpDeviceStatusRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.setUpDeviceStatus.rawValue

    public static func payload(relationShip: Int, deviceName: String) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, UInt8(truncatingIfNeeded: relationShip))
            .put(0x02, deviceName)
            .put(0x03, UInt8(0x00))
            .serialize()
    }
}

// MARK: - ReverseCapabilitiesRequest (0x3F)

/// Upstream hardcodes a fixed 4-byte capabilities bitmap with only a
/// vague comment ("Bits like ext capabilities") and no decoding
/// attempted -- reproduced as-is, undecoded, rather than guessed at.
/// `Response.parseTlv()` is a confirmed no-op upstream -- see this
/// file's header tally.
public enum ReverseCapabilitiesRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.reverseCapabilities.rawValue

    private static let capabilities: [UInt8] = [0xFD, 0xF7, 0x73, 0x7A]

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01, capabilities).serialize()
    }
}

// MARK: - SupportedServices (0x02)

/// `SupportedServices.java`'s own confirmed static reference table of
/// every service id this project's target device class is expected to
/// support, plus its header comments (reproduced verbatim below,
/// undecoded): the device should always support service `0x01`;
/// `notDeviceCapabilities = 0x1C, 0x1E, 0x1F, 0x28, 0x29, 0x2C, 0x2F,
/// 0x31`, but `services = 0x1E, 0x28, 0x2C, 0x31`; and service `0x21`
/// depends on "MiddleWear support". None of that cross-referencing
/// logic is acted on here -- this is informational only, carried over
/// because it's a real confirmed upstream constant, not a guess.
public enum SupportedServicesService {
    public static let knownSupportedServices: [UInt8] = [
        0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A,
        0x0B, 0x0C, 0x0D, 0x0E, 0x0F, 0x10, 0x11, 0x12, 0x13, 0x14,
        0x15, 0x16, 0x17, 0x18, 0x19, 0x1A, 0x1B, 0x1D, 0x20,
        0x22, 0x23, 0x24, 0x25, 0x26, 0x27, 0x2A, 0x2B, 0x2D, 0x2E,
        0x30, 0x32, 0x33, 0x34, 0x35
    ]
}

public enum SupportedServicesRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.supportedServices.rawValue

    public static func payload(allSupportedServices: [UInt8]) -> [UInt8] {
        HuaweiTLV().put(0x01, allSupportedServices).serialize()
    }
}

public struct SupportedServicesResponse: Equatable {
    public let supportedServices: [UInt8]

    public static func parse(_ tlv: HuaweiTLV) throws -> SupportedServicesResponse {
        SupportedServicesResponse(supportedServices: try tlv.bytes(0x02))
    }
}

/// `SupportedServices.OutgoingRequest` upstream -- see this file's
/// header for why this is renamed away from "Request": never actually
/// sent (`complete = false`, `serialize()` returns `null`), it exists
/// purely to parse an inbound echo of the services list back.
public struct SupportedServicesEcho: Equatable {
    public let allSupportedServices: [UInt8]

    public static func parse(_ tlv: HuaweiTLV) throws -> SupportedServicesEcho {
        SupportedServicesEcho(allSupportedServices: try tlv.bytes(0x01))
    }
}

// MARK: - DateFormat (0x04)

public enum DateFormatRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.dateFormat.rawValue

    public static func payload(dateFormat: UInt8, timeFormat: UInt8) -> [UInt8] {
        HuaweiTLV()
            .put(0x81, object: HuaweiTLV()
                .put(0x02, dateFormat)
                .put(0x03, timeFormat)
            )
            .serialize()
    }
}

/// `DateFormat.OutgoingRequest` upstream -- see this file's header for
/// why this is renamed away from "Request": parse-only/inbound
/// (`complete = false`), each field individually `contains()`-guarded
/// with Java's own field-initializer default of `0`.
public struct DateFormatEcho: Equatable {
    public let dateFormat: UInt8
    public let timeFormat: UInt8

    /// Both fields guarded with Java field-initializer defaults of
    /// `0`; non-throwing, same convention as `TimeRequestResponse`
    /// below.
    public static func parse(_ tlv: HuaweiTLV) -> DateFormatEcho {
        DateFormatEcho(
            dateFormat: tlv.byte(0x02, default: 0),
            timeFormat: tlv.byte(0x03, default: 0)
        )
    }
}

// MARK: - TimeRequest (0x05)

/// Builds `TimeRequest`'s payload from the first 6 bytes of
/// `HuaweiUtil.getTimeAndZoneId` (see `packedHuaweiUtcOffset` above):
/// 4 bytes of big-endian epoch seconds at tag `0x01`, then the
/// hour/minute offset pair repacked as one big-endian `Int16` at tag
/// `0x02`. The zone-id tail that `getTimeAndZoneId` also produces is
/// discarded entirely here, matching upstream exactly -- `TimeRequest`
/// only ever reads the first 6 bytes of that buffer
/// (`timeAndZoneId.getInt(0)` / `.getShort(4)`); see
/// `TimeZoneIdRequest` below for the sibling that keeps the zone-id
/// tail too.
public enum TimeRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.timeRequest.rawValue

    public static func payload(epochSeconds: Int32, utcOffsetSeconds: Int) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, epochSeconds)
            .put(0x02, packedHuaweiUtcOffset(utcOffsetSeconds: utcOffsetSeconds))
            .serialize()
    }
}

public struct TimeRequestResponse: Equatable {
    public let deviceTime: Int

    /// Guarded with a Java field-initializer default of `0`; like
    /// `EarphonesPackets.swift`'s and `FileUploadPackets.swift`'s own
    /// default-only parsers, this one is non-throwing.
    public static func parse(_ tlv: HuaweiTLV) -> TimeRequestResponse {
        TimeRequestResponse(deviceTime: tlv.asInteger(0x01, default: 0))
    }
}

// MARK: - ProductInfo (0x07)

/// Builds `ProductInfo.Request`'s payload: a different fixed list of
/// bare-tag-marker requests depending on `deviceType`. Upstream's own
/// commented-out `else if (AW Compatible)` branch (never implemented)
/// is recorded here only as a comment, not a guessed-at third case --
/// see `HuaweiDeviceType` in PairingSequence.swift for the existing
/// enum reused here.
public enum ProductInfoRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.productInfo.rawValue

    /// Tags requested when `deviceType == .aw` upstream.
    public static let awTags: [UInt8] = [0x01, 0x02, 0x03, 0x07, 0x09, 0x0A, 0x0C, 0x11]
    /// Tags requested for every other device type upstream. (Upstream
    /// has a commented-out, never-implemented third branch here --
    /// `// else if (AW Compatible)` -- not reproduced as a case.)
    public static let defaultTags: [UInt8] = [
        0x01, 0x02, 0x07, 0x09, 0x0A, 0x11, 0x12, 0x16,
        0x1A, 0x1D, 0x1E, 0x1F, 0x20, 0x21, 0x22, 0x23
    ]

    public static func payload(deviceType: HuaweiDeviceType) -> [UInt8] {
        let tlv = HuaweiTLV()
        for tag in (deviceType == .aw ? awTags : defaultTags) {
            tlv.put(tag)
        }
        return tlv.serialize()
    }
}

/// Parses `ProductInfo.Response`. Upstream's own doc comment lists 8
/// further tags under a `// TODO: extend:` block (BTVersion,
/// productType, phoneNumber, macAddress, IMEI, openSourceVersion, a
/// second `serialNumber` reference that duplicates the already-read
/// tag `0x09`, eMMCId, healthAppSupport) that are documented but never
/// actually read by `parseTlv()` -- another instance of this upstream
/// file's "comment documents more than the code reads" pattern, not
/// reproduced as fields here since nothing reads them.
public struct ProductInfoResponse: Equatable {
    public let hardwareVersion: String?
    public let softwareVersion: String
    public let serialNumber: String?
    /// Upstream calls `.trim()` on this specific field only -- see
    /// `javaTrim` above.
    public let productModel: String
    public let packageName: String?
    public let deviceName: String?
    public let regionCode: Int
    public let otaSignatureLength: Int

    public static func parse(_ tlv: HuaweiTLV) throws -> ProductInfoResponse {
        ProductInfoResponse(
            hardwareVersion: tlv.contains(0x03) ? try tlv.string(0x03) : nil,
            softwareVersion: try tlv.string(0x07),
            serialNumber: tlv.contains(0x09) ? try tlv.string(0x09) : nil,
            productModel: javaTrim(try tlv.string(0x0A)),
            packageName: tlv.contains(0x0F) ? try tlv.string(0x0F) : nil,
            deviceName: tlv.contains(0x11) ? try tlv.string(0x11) : nil,
            regionCode: tlv.contains(0x14) ? try tlv.asInteger(0x14) : 0,
            otaSignatureLength: tlv.contains(0x27) ? try tlv.asInteger(0x27) : 256
        )
    }
}

// MARK: - BatteryLevel (0x08, and its async sibling 0x27)

/// Bare-tag-marker request, shared by both `batteryLevel` (`0x08`)
/// and its async-receive-only sibling `batteryLevelChanged` (`0x27`,
/// upstream's own `id_change` constant) -- same request shape for
/// both, per Commands.swift's doc comment on `batteryLevelChanged`.
public enum BatteryLevelRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.batteryLevel.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}

/// Parses `BatteryLevel.Response` -- also the shape of a
/// `batteryLevelChanged` (`0x27`) push, per upstream's own comment
/// ("Same format, async (receive) only"). `multi_level`/`status` are
/// read via `getBytes(tag, null)` upstream -- a literal Java `null`
/// default, not an empty-array default -- so these are genuinely
/// optional here (`nil` when absent), not the project's usual
/// non-optional `bytes(_:default:)` convention.
public struct BatteryLevelResponse: Equatable {
    public let level: UInt8
    public let multiLevel: [UInt8]?
    public let status: [UInt8]?

    public static func parse(_ tlv: HuaweiTLV) throws -> BatteryLevelResponse {
        BatteryLevelResponse(
            level: try tlv.byte(0x01),
            multiLevel: tlv.contains(0x02) ? try tlv.bytes(0x02) : nil,
            status: tlv.contains(0x03) ? try tlv.bytes(0x03) : nil
        )
    }
}

// MARK: - TimeZoneIdRequest (0x32)

/// Builds `TimeZoneIdRequest`'s payload from the *entire*
/// `HuaweiUtil.getTimeAndZoneId` buffer: the same first 6 bytes as
/// `TimeRequest` above (epoch seconds at tag `0x01`, packed
/// hour/minute offset at tag `0x02`), plus the zone-id tail -- the
/// raw UTF-8 bytes of the IANA zone id string (e.g. "Europe/Paris"),
/// unterminated -- at tag `0x03`.
public enum TimeZoneIdRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.timeZoneId.rawValue

    public static func payload(epochSeconds: Int32, utcOffsetSeconds: Int, zoneId: String) -> [UInt8] {
        HuaweiTLV()
            .put(0x01, epochSeconds)
            .put(0x02, packedHuaweiUtcOffset(utcOffsetSeconds: utcOffsetSeconds))
            .put(0x03, [UInt8](zoneId.utf8))
            .serialize()
    }
}

// MARK: - ActivityTypeRequest (0x12)

/// Bare-tag-marker request. `Response.parseTlv()` is a confirmed
/// no-op upstream -- see this file's header tally (this is the first
/// entry in it). Previously only referenced by a doc comment on
/// `DeviceConfigCommand.activityType` confirming it live; no Swift
/// type existed for it until now.
public enum ActivityTypeRequest {
    public static let commandId: UInt8 = DeviceConfigCommand.activityType.rawValue

    public static func payload() -> [UInt8] {
        HuaweiTLV().put(0x01).serialize()
    }
}
