// Antipode — an independent iOS client for Huawei wearables
//
// This file ports the *order of operations* Gadgetbridge follows to pair
// and configure a Huawei device — documented in prose in RESEARCH.md
// section 7 — into a concrete, testable Swift type. Nothing before this
// file connected the pieces already ported (TLV.swift, Crypto.swift,
// EncryptedEnvelope.swift, Framing.swift, Commands.swift) into something
// a real connection/pairing state machine could actually drive: each of
// those is a self-contained layer (encoding, crypto, envelope, wire
// framing, ID constants) with no shared notion of "what order do these
// go out in, and what do we do once we know whether the device is
// already bonded or which auth mode it wants". This is that notion.
//
// Ported from (order of operations only — not the crypto math, which
// Crypto.swift/EncryptedEnvelope.swift already cover):
//
//     Gadgetbridge — service/devices/huawei/HuaweiSupportProvider.java
//                    (initializeDeviceCheckStatus/DealHiChain/HiChainMode/
//                    HiChainLiteMode/NormalMode/Configure, and
//                    initializeDynamicServices)
//                    requests/GetHiChainRequest.java
//                    packets/DeviceConfig.java (DeviceStatus)
//     Copyright (C) 2024 Damien Gaignon, Martin.JM and other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// NOTE: this models *sequencing* only. It does not build or parse any
// packet — that's deliberate. Which request/response shape each step
// actually sends is already covered where it's known (Commands.swift
// has the service/command ID constants; the HiChain challenge/response
// math is in Crypto.swift). What was missing, and what this adds, is
// the ordering and branching logic a caller needs to know *when* to use
// which of those pieces. This is pure data/logic — no I/O, no
// Bluetooth, no transport — so it's fully testable without hardware,
// same as everything else in this package.
//
// This file replaces an earlier, simpler two-way (hiChain vs. simple)
// model that was written from a prose reading of RESEARCH.md before the
// underlying Java had been read line-by-line. Reading
// `HuaweiSupportProvider.java`/`GetHiChainRequest.java` directly
// surfaced a materially different, three-way branch with different PIN
// placement and a HiChain exchange that is actually two chained 4-step
// cycles, not one — see the doc comments below for exactly what
// changed and why.

import Foundation

/// Which Bluetooth transport/role the device coordinator reports via
/// `getHuaweiType()`. Only `.ble`/`.aw` change the sequencing logic
/// below (both get `BondParams`/`Bond` added to the "Normal" branch
/// that otherwise skips them) — everything else behaves like `.br`.
/// The Watch Fit 4 is confirmed `.br` (see RESEARCH.md section 3).
public enum HuaweiDeviceType: Equatable {
    case br
    case ble
    case aw
    case other
}

/// Which `GetHiChainRequest` operation a given exchange step belongs
/// to. `GetHiChainRequest` is a 4-step state machine that can run
/// *twice* back-to-back: once as `.auth` (operationCode `0x01`, only
/// on a genuinely first-ever connection, keyed off a user-confirmed
/// PIN code) and always once as `.bind` (operationCode `0x02`, keyed
/// off whatever secret key the `.auth` cycle just established, or —
/// on a reconnect — the secret key from the original pairing). The
/// `.bind` cycle is the one that ends with `paramsProvider.setSecretKey`
/// and hands off to post-bond configuration.
public enum HuaweiHiChainOperation: Equatable {
    case auth
    case bind
}

/// One step in the pairing/configuration sequence. Each case names a
/// request Gadgetbridge sends during `initializeDevice*`/pairing; see
/// `Commands.swift` for the service/command ID each one corresponds to
/// where that ID is already known.
public enum HuaweiPairingStep: Equatable {
    // Initial handshake, before we know anything about this device.
    case linkParams
    case deviceStatus

    /// `GetPincodeRequest` — shown to the user on the *phone* side so
    /// they can confirm the code the watch is displaying. Appears
    /// *before* the exchange it gates, not after: see
    /// `HuaweiAuthMode.hiChain`/`.hiChainLite` below for the exact
    /// condition each branch uses.
    case pinCodeRequest

    /// `GetSecurityNegotiationRequest` — only sent when `authMode`
    /// (from the `LinkParams` response) indicates some form of HiChain
    /// is in play; its `authType` response field is what actually
    /// decides HiChain-full vs. HiChain-Lite. See
    /// `HuaweiAuthModeResolver` below.
    case securityNegotiation

    /// One message of a `GetHiChainRequest` 4-step exchange. `step` is
    /// 1-indexed (1...4). See `HuaweiHiChainOperation` above for why
    /// there can be up to two of these cycles back-to-back. This case
    /// only names *which* step comes next — the actual request bytes
    /// (`HiChainStepOneRequest`...`HiChainStepFourRequest`) and the
    /// HMAC/HKDF/AES-GCM math that produces their field values
    /// (`hiChainDerivePSK`, `hiChainSelfToken`, etc.) are ported
    /// separately in `HiChainPackets.swift`/`HiChainSequence.swift`;
    /// wiring this step enum to those still belongs to whatever drives
    /// a live pairing session, same as every other case in this enum.
    case hiChainExchange(operation: HuaweiHiChainOperation, step: Int)

    // Non-HiChain / HiChain-Lite branch requests.
    case auth
    case bondParams
    case bond

    // `initializeDeviceConfigure()`'s own queue — always runs once
    // bonding (or the "already bonded" path) hands off to it.
    // `supportedServices` is fixed last: Gadgetbridge's own comment
    // says "MUST BE LAST - it indirectly kicks off
    // initializeDynamicServices", i.e. everything below this group
    // depends on knowing which services are supported, which this
    // step is what discovers.
    case productInfo
    case setTime
    case batteryLevel
    case supportedServices

    // A curated subset of `initializeDynamicServices()`'s queue — see
    // `dynamicServicesQueue` below for which upstream requests these
    // correspond to, in what confirmed relative order, and why most of
    // upstream's ~45-entry queue isn't reproduced here.
    case acceptAgreements
    case activityType
    case wearStatus
    case connectStatus
    /// Collapses three upstream requests
    /// (`GetDndLiftWristTypeRequest`, `SendDndDeleteRequest`,
    /// `SendDndAddRequest`) into one step; they always run together.
    case doNotDisturbSettings
    case menstrualCapability
    /// Collapses two upstream requests
    /// (`SendNotifyHeartRateCapabilityRequest`,
    /// `SendNotifyRestHeartRateCapabilityRequest`).
    case heartRateNotifyCapability
    case fitnessUserInfo
    case runPaceConfig
    case fitnessThresholds
    case fitnessGoal
    case notificationCapabilities
    case notificationConstraints
    case activateOnLift
    case wearLocation
    case navigateOnRotate
    /// Phone -> watch notification settings (`NotificationsCommand`,
    /// not to be confused with `notificationCapabilities` above).
    case notificationSettings
    /// The DND-while-not-worn toggle — see the correction note on
    /// `NotificationsCommand.wearMessagePush` in Commands.swift: this is
    /// not a messaging step, despite the name upstream.
    case wearMessagePushSetting

    /// A runtime capability bitmap, negotiated once service
    /// 0x01/command 0x37 (`ExpandCapability`) is itself confirmed
    /// supported — see the doc comments on `HuaweiUserInfo`'s
    /// `unknownGenderSupported`/`precisionWeightKg` in
    /// FitnessConfiguration.swift. Kept as a named step for reference,
    /// but its exact position in the configuration queue hasn't been
    /// confirmed from source (it wasn't visible in the specific
    /// `initRequestQueue` lists read from `HuaweiSupportProvider.java`),
    /// so it's deliberately left out of `dynamicServicesQueue` below
    /// rather than guessed at.
    case expandCapability
}

public extension HuaweiPairingStep {
    /// The `(serviceId, commandId)` pair this step sends on the wire,
    /// for the subset of steps where that's actually confirmed from a
    /// source already in this project — PairingPackets.swift's own MARK
    /// comments, an identically-named Commands.swift case (not merely a
    /// similar-looking one), or an explicit cross-reference comment on
    /// the step's own declaration above.
    ///
    /// Returns `nil` for everything else, deliberately: `setTime`,
    /// `hiChainExchange` (a multi-step exchange with no single id — see
    /// `HuaweiHiChainOperation`), `acceptAgreements`, `activityType`,
    /// `wearStatus`, `connectStatus`, `doNotDisturbSettings`,
    /// `menstrualCapability`, `heartRateNotifyCapability`,
    /// `fitnessUserInfo`, `fitnessThresholds`, `fitnessGoal`, and
    /// `notificationSettings` don't have a confirmed numeric ID
    /// documented anywhere in this project yet. Several of them have a
    /// Commands.swift case that merely *looks* plausible (e.g.
    /// `fitnessGoal` vs. `FitnessDataCommand.motionGoal`,
    /// `fitnessThresholds` vs. `.mediumToStrengthThreshold`) — matching
    /// those in would be exactly the "elimination/pattern-matching"
    /// Commands.swift's own header warns against, so they're left
    /// unmapped on purpose rather than guessed at.
    var confirmedWireIdentifier: (serviceId: UInt8, commandId: UInt8)? {
        let deviceConfig = HuaweiService.deviceConfig.rawValue
        let notifications = HuaweiService.notifications.rawValue
        let fitnessData = HuaweiService.fitnessData.rawValue

        switch self {
        case .linkParams:
            return (deviceConfig, DeviceConfigCommand.linkParams.rawValue)
        case .deviceStatus:
            return (deviceConfig, DeviceConfigCommand.deviceStatus.rawValue)
        case .securityNegotiation:
            return (deviceConfig, DeviceConfigCommand.securityNegotiation.rawValue)
        case .pinCodeRequest:
            return (deviceConfig, DeviceConfigCommand.pinCode.rawValue)
        case .auth:
            return (deviceConfig, DeviceConfigCommand.auth.rawValue)
        case .bondParams:
            return (deviceConfig, DeviceConfigCommand.bondParams.rawValue)
        case .bond:
            return (deviceConfig, DeviceConfigCommand.bond.rawValue)
        case .productInfo:
            return (deviceConfig, DeviceConfigCommand.productInfo.rawValue)
        case .batteryLevel:
            return (deviceConfig, DeviceConfigCommand.batteryLevel.rawValue)
        case .supportedServices:
            return (deviceConfig, DeviceConfigCommand.supportedServices.rawValue)
        case .activateOnLift:
            return (deviceConfig, DeviceConfigCommand.activateOnLift.rawValue)
        case .wearLocation:
            return (deviceConfig, DeviceConfigCommand.wearLocation.rawValue)
        case .navigateOnRotate:
            return (deviceConfig, DeviceConfigCommand.navigateOnRotate.rawValue)
        case .expandCapability:
            // See this case's own doc comment above: service 0x01 /
            // command 0x37, confirmed but deliberately not queued yet.
            return (deviceConfig, 0x37)
        case .notificationCapabilities:
            return (notifications, NotificationsCommand.notificationCapabilities.rawValue)
        case .notificationConstraints:
            return (notifications, NotificationsCommand.notificationConstraints.rawValue)
        case .wearMessagePushSetting:
            return (notifications, NotificationsCommand.wearMessagePush.rawValue)
        case .runPaceConfig:
            return (fitnessData, FitnessDataCommand.runPaceConfig.rawValue)
        default:
            return nil
        }
    }
}

/// Which secure-pairing branch `HuaweiSupportProvider.initializeDeviceDealHiChain()`
/// takes. This is a genuine three-way branch, not the hiChain-vs-simple
/// split this type modeled before: `.normal` is the *only* branch that
/// skips HiChain negotiation entirely (and even it still conditionally
/// adds BondParams/Bond — see `bondingSteps(...)` below). Which branch
/// the Watch Fit 4 actually uses is unknown — see RESEARCH.md open
/// question #3 — so callers building a real connection must derive
/// this from the device's own responses via `HuaweiAuthModeResolver`,
/// not assume one.
public enum HuaweiAuthMode: Equatable {
    /// `authMode == 0`. No HiChain negotiation at all.
    case normal
    /// `GetSecurityNegotiationRequest`'s `authType` is `0x01` or `0x02`.
    case hiChainLite
    /// `authType` is `0x0186A0`, or satisfies `isHiChain3(authType)`
    /// (`authType` 5 or 6).
    case hiChain
}

/// Pure decision logic mirroring `HuaweiSupportProvider`'s
/// `isHiChain()`/`isHiChainLite()`/`isHiChain3()`/`initializeDeviceDealHiChain()`.
/// Kept separate from `HuaweiAuthMode` itself so each check can be
/// tested against the exact byte values upstream branches on, the same
/// way `HuaweiAuthMode` is kept separate from `HuaweiPairingSequence`.
public enum HuaweiAuthModeResolver {
    /// Mirrors `isHiChainLite()`. NOTE: upstream's own comment on this
    /// method claims it covers authMode "2||3||8", but the method body
    /// only actually checks `authMode == 0x02` — an unreconciled
    /// comment-vs-code discrepancy, ported faithfully here (matching
    /// the code, not the comment) rather than "fixed", since there's no
    /// way to know from source alone which one upstream actually
    /// intended. Similar in kind to the `MotionGoal`/`ENCRYPTION_COUNTER_MAX`
    /// discrepancies already noted elsewhere in RESEARCH.md.
    public static func isHiChainLite(authMode: Int) -> Bool {
        authMode == 0x02
    }

    /// Mirrors `isHiChain()`: true whenever `authMode` calls for *some*
    /// HiChain negotiation (full or Lite) rather than Normal mode.
    public static func isHiChain(authMode: Int) -> Bool {
        authMode == 0x01 || authMode == 0x03 || authMode == 0x04 || isHiChainLite(authMode: authMode)
    }

    /// Mirrors `isHiChain3()`'s XOR-based check against authType values
    /// 5 and 6. This is a *different* field than `authMode` above — it
    /// comes from `GetSecurityNegotiationRequest`'s response, sent only
    /// once `isHiChain(authMode:)` is already true.
    public static func isHiChain3(authType: Int) -> Bool {
        (authType ^ 1) == 4 || (authType ^ 2) == 4
    }

    /// `authMode == 0` means Normal mode and no `GetSecurityNegotiationRequest`
    /// is ever sent — this tells a caller whether that request is
    /// needed before `resolveHiChainVariant(authType:)` can be called.
    public static func needsSecurityNegotiation(authMode: Int) -> Bool {
        isHiChain(authMode: authMode)
    }

    /// Resolves `GetSecurityNegotiationRequest`'s `authType` response
    /// field into HiChain-full vs. HiChain-Lite. Returns `nil` for an
    /// `authType` matching neither recognized set — upstream's own
    /// `initializeDeviceDealHiChain()` has no visible `else` branch for
    /// that case either, so there is no confirmed behavior to port for
    /// it; a caller hitting `nil` here is in genuinely unconfirmed
    /// territory, not a bug in this function.
    public static func resolveHiChainVariant(authType: Int) -> HuaweiAuthMode? {
        if authType == 0x0186A0 || isHiChain3(authType: authType) {
            return .hiChain
        }
        if authType == 0x01 || authType == 0x02 {
            return .hiChainLite
        }
        return nil
    }
}

/// Builds the ordered sequence of `HuaweiPairingStep`s for a pairing
/// session.
public enum HuaweiPairingSequence {
    /// Mirrors `HuaweiSupportProvider.initializeDeviceCheckStatus()`'s
    /// decision for whether this is a fresh pairing (do auth
    /// negotiation) or a reconnect to an already-bonded device.
    ///
    /// BLE devices are *always* treated as not-yet-bonded regardless of
    /// what `GetDeviceStatusRequest` reports — upstream's own comment:
    /// "Only BLE known, check later for AW and SMART". For every other
    /// device type, the response's optional `status` byte (tag `0x01`,
    /// `nil` meaning "absent", which upstream defaults to `-1`)
    /// decides it: `-1`, `0`, or `1` all mean *not yet bonded*; any
    /// other value means already bonded.
    ///
    /// IMPORTANT CAVEAT: when this returns `true`, upstream's own
    /// handler for that path — `initializeDeviceNotify()` — is an
    /// empty `// TODO: Implement` stub in the Gadgetbridge source as of
    /// the mirror this was confirmed against (`darkydtm/gadgetbridge`,
    /// synced 2026-07-13). There is no reference behavior to copy for
    /// "already bonded, skip straight to configuration" — going
    /// straight to `postBondConfigurationQueue` in that case (as
    /// `steps(...)` below does) is a reasonable inference, not a
    /// confirmed port, and should be treated as an open question in
    /// its own right when a real connection is built.
    public static func isAlreadyBonded(deviceStatus: Int?, deviceType: HuaweiDeviceType) -> Bool {
        if deviceType == .ble { return false }
        let status = deviceStatus ?? -1
        return !(status == -1 || status == 0 || status == 1)
    }

    /// The full sequence for a session that starts from scratch: link
    /// params, device status, then — only if `alreadyBonded` is false
    /// — the branch named by `authMode`, then the post-bond
    /// configuration queue.
    public static func steps(
        alreadyBonded: Bool,
        authMode: HuaweiAuthMode,
        deviceType: HuaweiDeviceType,
        firstConnection: Bool,
        existingPinCode: Data?,
        authVersion: Int
    ) -> [HuaweiPairingStep] {
        var steps: [HuaweiPairingStep] = [.linkParams, .deviceStatus]

        if !alreadyBonded {
            steps.append(contentsOf: bondingSteps(
                authMode: authMode,
                deviceType: deviceType,
                firstConnection: firstConnection,
                existingPinCode: existingPinCode,
                authVersion: authVersion
            ))
        }

        steps.append(contentsOf: postBondConfigurationQueue)
        return steps
    }

    /// Just the bonding branch, with no link-params/device-status/
    /// post-bond steps around it — useful for testing or driving the
    /// branch in isolation once `deviceStatus` (and, for HiChain,
    /// `authType`) are already in hand.
    ///
    /// Mirrors, exactly:
    ///   - `initializeDeviceNormalMode`: `Auth` alone, unless `deviceType`
    ///     is `.ble`/`.aw`, in which case also `BondParams` -> `Bond`.
    ///   - `initializeDeviceHiChainLiteMode`: optional leading
    ///     `GetPincodeRequest` (exactly when `existingPinCode == nil &&
    ///     authVersion != 0x02`, upstream's own condition — note the
    ///     Java uses bitwise `&`, not `&&`, which is equivalent here
    ///     since both operands are booleans) -> `Auth` -> `BondParams`
    ///     -> `Bond`.
    ///   - `initializeDeviceHiChainMode`: optional leading
    ///     `GetPincodeRequest` + a full `.auth`-operation HiChain cycle
    ///     (exactly when `firstConnection`), followed *always* by a
    ///     `.bind`-operation HiChain cycle. On a reconnect
    ///     (`firstConnection == false`), only the `.bind` cycle runs,
    ///     keyed off the previously-established secret key rather than
    ///     a PIN.
    public static func bondingSteps(
        authMode: HuaweiAuthMode,
        deviceType: HuaweiDeviceType,
        firstConnection: Bool,
        existingPinCode: Data?,
        authVersion: Int
    ) -> [HuaweiPairingStep] {
        switch authMode {
        case .normal:
            var steps: [HuaweiPairingStep] = [.auth]
            if deviceType == .ble || deviceType == .aw {
                steps.append(contentsOf: [.bondParams, .bond])
            }
            return steps

        case .hiChainLite:
            var steps: [HuaweiPairingStep] = []
            if existingPinCode == nil && authVersion != 0x02 {
                steps.append(.pinCodeRequest)
            }
            steps.append(contentsOf: [.auth, .bondParams, .bond])
            return steps

        case .hiChain:
            var steps: [HuaweiPairingStep] = []
            if firstConnection {
                steps.append(.pinCodeRequest)
                steps.append(contentsOf: (1...4).map { HuaweiPairingStep.hiChainExchange(operation: .auth, step: $0) })
            }
            steps.append(contentsOf: (1...4).map { HuaweiPairingStep.hiChainExchange(operation: .bind, step: $0) })
            return steps
        }
    }

    /// `initializeDeviceConfigure()`'s own queue — always runs, in this
    /// exact order confirmed from source. `supportedServices` is fixed
    /// last — see the doc comment on `HuaweiPairingStep.supportedServices`.
    public static let coreConfigurationQueue: [HuaweiPairingStep] = [
        .productInfo,
        .setTime,
        .batteryLevel,
        .supportedServices,
    ]

    /// A curated subset of `initializeDynamicServices()`'s queue, in
    /// the exact *relative* order confirmed from source (there are
    /// confirmed, unmodeled upstream requests between several of
    /// these — e.g. `SendExtendedAccountRequest`, `GetSettingRelatedRequest`,
    /// `SendReverseCapabilitiesRequest`, `SendSetUpDeviceStatusRequest`
    /// all come before `acceptAgreements`'s position; `SendHeartRateZonesConfig`,
    /// `SetMediumToStrengthThresholdRequest` sit between
    /// `fitnessThresholds` and `fitnessGoal`; `GetWatchfaceParams`,
    /// camera-remote setup, app-info, and music-info requests sit
    /// between `notificationConstraints` and `activateOnLift`; and the
    /// real queue continues afterward with timezone/language/date-format/
    /// activity-reminder/TruSleep/sleep-breath/contacts/OTA/country-code/
    /// workout-capability/ECG requests this port doesn't model at all).
    /// Upstream's own comment on this queue: "All of the below check
    /// that they are supported and otherwise they skip themselves" —
    /// i.e. each request is self-gating at runtime by device
    /// capability, not conditionally queued by the caller. This subset
    /// covers what this project's stated goals need (fitness/HealthKit
    /// sync, on-watch messaging); see RESEARCH.md section 7 for the
    /// full confirmed upstream list.
    public static let dynamicServicesQueue: [HuaweiPairingStep] = [
        .acceptAgreements,
        .activityType,
        .wearStatus,
        .connectStatus,
        .doNotDisturbSettings,
        .menstrualCapability,
        .heartRateNotifyCapability,
        .fitnessUserInfo,
        .runPaceConfig,
        .fitnessThresholds,
        .fitnessGoal,
        .notificationCapabilities,
        .notificationConstraints,
        .activateOnLift,
        .wearLocation,
        .navigateOnRotate,
        .notificationSettings,
        .wearMessagePushSetting,
    ]

    /// `coreConfigurationQueue` followed by `dynamicServicesQueue` —
    /// kept as one combined list for callers that don't need to treat
    /// the two upstream methods (`initializeDeviceConfigure()` vs.
    /// `initializeDynamicServices()`) separately.
    public static var postBondConfigurationQueue: [HuaweiPairingStep] {
        coreConfigurationQueue + dynamicServicesQueue
    }
}
