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
//                    (the initializeDevice*/onAuthenticationSuccess
//                    methods' call order)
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

import Foundation

/// One step in the pairing/configuration sequence. Each case names a
/// request Gadgetbridge sends during `initializeDevice*`/pairing; see
/// `Commands.swift` for the service/command ID each one corresponds to
/// where that ID is already known.
public enum HuaweiPairingStep: Equatable {
    // Initial handshake, before we know anything about this device.
    case linkParams
    case deviceStatus

    // HiChain / HiChain-Lite secure-pairing branch (DeviceConfigCommand
    // doesn't carry single ids for these — they're multi-step exchanges;
    // see RESEARCH.md section 4 for the crypto math itself).
    case securityNegotiation
    /// HiChain is a 4-step exchange. `step` is 1-indexed (1...4).
    case hiChainExchange(step: Int)
    /// Only present when the device shows a PIN on its own screen for
    /// the user to confirm — not every pairing needs this.
    case pinCodeConfirmation

    // Non-HiChain branch, for devices/modes that skip secure pairing.
    case auth
    case bondParams
    case bond

    // Post-bond configuration queue. `supportedServices` deliberately
    // comes last within this first sub-group: Gadgetbridge indirectly
    // triggers per-service capability requests off the back of it, so
    // anything that depends on knowing which services are supported
    // must be requested after it, not before.
    case batteryLevel
    case productInfo
    case setTime
    case supportedServices

    case expandCapability
    case acceptAgreements
    case activityType
    case connectStatus
    case doNotDisturbSettings
    case wearStatus
    case menstrualCapability
    case heartRateNotifyCapability
    case fitnessUserInfo
    case fitnessGoal
    case runPaceConfig
    case fitnessThresholds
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
}

/// Which secure-pairing path a device negotiates after `deviceStatus`.
/// Which mode the Watch Fit 4 actually uses is unknown — see
/// RESEARCH.md open question #3 — so callers building a real connection
/// must get this from the device's own response, not assume one.
public enum HuaweiPairingMode: Equatable {
    /// HiChain / HiChain-Lite, with an optional on-device PIN
    /// confirmation step.
    case hiChain(requiresPinConfirmation: Bool)
    /// The simpler Auth -> BondParams -> Bond sequence used by devices
    /// or modes that don't negotiate HiChain.
    case simple
}

/// Builds the ordered sequence of `HuaweiPairingStep`s for a pairing
/// session, branching on what `deviceStatus` reported.
///
/// This intentionally takes already-known facts (is the device already
/// bonded, which pairing mode did it pick) rather than deciding them —
/// deciding them means parsing a real `GetDeviceStatusRequest` response,
/// which depends on the TLV tags in that response and is out of scope
/// here (nobody has confirmed those tags from source yet). This type is
/// the ordering logic that sits downstream of that decision.
public enum HuaweiPairingSequence {
    /// The full sequence for a session that starts from scratch: link
    /// params, device status, then — only if `alreadyBonded` is false —
    /// the branch named by `mode`, then the post-bond configuration
    /// queue. When `alreadyBonded` is true, `mode` is ignored: Gadgetbridge
    /// skips straight to the post-bond queue in that case, so a caller
    /// may pass `.simple` as a placeholder.
    public static func steps(alreadyBonded: Bool, mode: HuaweiPairingMode) -> [HuaweiPairingStep] {
        var steps: [HuaweiPairingStep] = [.linkParams, .deviceStatus]

        if !alreadyBonded {
            steps.append(contentsOf: bondingSteps(mode: mode))
        }

        steps.append(contentsOf: postBondConfigurationQueue)
        return steps
    }

    /// Just the bonding branch (HiChain vs. simple), with no link-params/
    /// device-status/post-bond steps around it — useful for testing or
    /// driving the branch in isolation once `deviceStatus` is already in
    /// hand.
    public static func bondingSteps(mode: HuaweiPairingMode) -> [HuaweiPairingStep] {
        switch mode {
        case .hiChain(let requiresPinConfirmation):
            var steps: [HuaweiPairingStep] = [.securityNegotiation]
            for exchangeStep in 1...4 {
                steps.append(.hiChainExchange(step: exchangeStep))
            }
            if requiresPinConfirmation {
                steps.append(.pinCodeConfirmation)
            }
            return steps
        case .simple:
            return [.auth, .bondParams, .bond]
        }
    }

    /// The configuration requests Gadgetbridge fires once a device is
    /// bonded (or was found already bonded), in the order
    /// `HuaweiSupportProvider.java` sends them. `supportedServices` is
    /// fixed as the last element of its leading sub-group — see the
    /// doc comment on `HuaweiPairingStep.supportedServices`.
    public static let postBondConfigurationQueue: [HuaweiPairingStep] = [
        .batteryLevel,
        .productInfo,
        .setTime,
        .supportedServices,

        .expandCapability,
        .acceptAgreements,
        .activityType,
        .connectStatus,
        .doNotDisturbSettings,
        .wearStatus,
        .menstrualCapability,
        .heartRateNotifyCapability,
        .fitnessUserInfo,
        .fitnessGoal,
        .runPaceConfig,
        .fitnessThresholds,
        .notificationCapabilities,
        .notificationConstraints,
        .activateOnLift,
        .wearLocation,
        .navigateOnRotate,
        .notificationSettings,
        .wearMessagePushSetting,
    ]
}
