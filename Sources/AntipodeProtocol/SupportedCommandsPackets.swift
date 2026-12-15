// Antipode — an independent iOS client for Huawei wearables
//
// This file is a *partial* Swift port of:
//
//     Gadgetbridge — devices/huawei/packets/DeviceConfig.java
//                    (SupportedCommands, service 0x01 / command 0x03)
//     Copyright (C) 2024 Damien Gaignon, Martin.JM, Vitalii Tomin and
//     other contributors
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// This Swift port is licensed, like the original, under the GNU Affero
// General Public License v3.0 or later. See /LICENSE at the repository
// root for the full license text.
//
// `SupportedCommands` was previously flagged entirely out of scope —
// see `DeviceConfigGapPackets.swift`'s header and the doc comment on
// `DeviceConfigCommand.supportedCommands` in Commands.swift — as one
// command needing "a large static lookup table, MTU-chunking logic
// tied to connection state, and a custom exception type". Re-reading
// `SupportedCommands` line by line shows that's really two independent
// pieces, not one:
//
//   - The static `commandsPerService` table and `Response.parseTlv()`
//     (decoding a per-service supported-command bitmap back into real
//     command-id bytes via that table) touch no connection-layer state
//     at all. Ported here in full.
//   - `Request`'s construction (`addCommandsForService`) computes a
//     `maxSize` from `paramsProvider.getSliceSize()` — the watch's
//     negotiated MTU/slice size — and packs as many (service, commands)
//     pairs as fit under it before the response would overflow a
//     single reassembled packet. This project's payload builders are
//     plain, stateless functions with no notion of a live connection's
//     negotiated slice size; introducing one here would be new
//     architecture, not a port. The request side stays deliberately
//     unported — see RESEARCH.md.
//
// Two further notes on faithfulness, beyond the per-type doc comments
// below:
//
//   - Upstream's `Response.parseTlv()` can throw in two places that
//     aren't its own explicit `SupportedCommandsListException`: a
//     `commandsPerService.get(service)` lookup on a service byte the
//     table doesn't know returns Java `null`, so indexing into it next
//     throws an unchecked `NullPointerException`; and a bitmap longer
//     than its service's known-command list throws an unchecked
//     `ArrayIndexOutOfBoundsException`. Both are modeled below as
//     additional `SupportedCommandsListError` cases rather than left to
//     crash, because Swift has no catchable equivalent to a Java
//     unchecked exception here — an out-of-bounds array access in
//     Swift traps the process outright, which is a worse failure mode
//     against live device bytes than upstream's own (still a bug, but
//     catchable) crash. This is a safety necessity for parsing
//     attacker/device-controlled input, not a guess at different
//     intended behavior.
//   - No upstream JUnit test exists for this command; test vectors in
//     `SupportedCommandsPacketsTests.swift` were computed independently
//     with a Python TLV encoder.

// MARK: - Known command ids per service (commandsPerService)

/// Mirrors `DeviceConfig.SupportedCommands.commandsPerService` exactly,
/// keyed by service id (the same raw values as `HuaweiService`).
///
/// Upstream's own table skips several service bytes entirely, each
/// marked with its own `// No 0x1C`-style comment (`0x0E`, `0x1C`,
/// `0x1E`, `0x1F`, `0x28`, `0x29`, `0x2C`, `0x2F`, `0x31` are all
/// absent here too, faithfully) — and goes one step further for
/// `0x21`: a `//put(0x21, new byte[] {0x01});` line, commented out in
/// the Java source itself rather than merely never written. Per this
/// project's rule of never porting commented-out/non-live upstream
/// code as a real, active type, `0x21` has no entry here either —
/// reproducing that upstream disabled it, not guessing it back in.
public let supportedCommandsPerService: [UInt8: [UInt8]] = [
    0x01: [0x04, 0x07, 0x08, 0x09, 0x0A, 0x0D, 0x0E, 0x10, 0x11, 0x12, 0x13, 0x14, 0x1B, 0x1A, 0x1D, 0x21, 0x22, 0x23, 0x24, 0x29, 0x2A, 0x2B, 0x32, 0x2E, 0x31, 0x30, 0x35, 0x36, 0x37, 0x2F],
    0x02: [0x01, 0x04, 0x05, 0x06, 0x07, 0x08],
    0x03: [0x01, 0x03, 0x04],
    0x04: [0x01],
    0x05: [0x01],
    0x06: [0x01],
    0x07: [0x01, 0x03, 0x05, 0x07, 0x08, 0x09, 0x0A, 0x0E, 0x10, 0x13, 0x16, 0x15, 0x17, 0x18, 0x1B, 0x1C, 0x1D, 0x1E, 0x21, 0x22, 0x23, 0x24, 0x25, 0x28, 0x29, 0x06, 0x1F],
    0x08: [0x01, 0x02, 0x03],
    0x09: [0x01, 0x0B, 0x0C, 0x0D, 0x0E, 0x0F],
    0x0A: [0x01, 0x09, 0x0A],
    0x0B: [0x01, 0x03],
    0x0C: [0x01],
    0x0D: [0x01],
    // No 0x0E upstream.
    0x0F: [0x01, 0x03, 0x05, 0x06, 0x07, 0x08, 0x0A, 0x0B, 0x0C],
    0x10: [0x01],
    0x11: [0x01],
    0x12: [0x01],
    0x13: [0x01],
    0x14: [0x01],
    0x15: [0x01],
    0x16: [0x01, 0x03, 0x07],
    0x17: [0x01, 0x04, 0x06, 0x07, 0x0B, 0x0C, 0x10, 0x12, 0x15, 0x17],
    0x18: [0x01, 0x02, 0x04, 0x05, 0x06, 0x09],
    0x19: [0x01, 0x04],
    0x1A: [0x01, 0x03, 0x07, 0x05, 0x06],
    0x1B: [0x01, 0x0F, 0x19, 0x1A],
    // No 0x1C upstream.
    0x1D: [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A],
    // No 0x1E upstream.
    // No 0x1F upstream.
    0x20: [0x01, 0x02, 0x03, 0x04, 0x09, 0x0A],
    // 0x21 is commented out upstream itself — not ported, see header.
    0x22: [0x01],
    0x23: [0x02, 0x0B],
    0x24: [0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07, 0x08, 0x09, 0x0A, 0x0B, 0x0C],
    0x25: [0x02, 0x04, 0x0E],
    0x26: [0x02, 0x03],
    0x27: [0x01, 0x0E],
    // No 0x28 upstream.
    // No 0x29 upstream.
    0x2A: [0x01, 0x06],
    0x2B: [0x12],
    // No 0x2C upstream.
    0x2D: [0x01],
    0x2E: [0x01, 0x02, 0x03],
    // No 0x2F upstream.
    0x30: [0x01],
    // No 0x31 upstream.
    0x32: [0x01],
    0x33: [0x01, 0x02],
    0x34: [0x01],
    0x35: [0x03, 0x04],
]

// MARK: - Response (command 0x03)

/// One `(service, commands)` pair from a decoded `SupportedCommands`
/// response — mirrors upstream's nested `Response.CommandsList`.
public struct SupportedCommandsEntry: Equatable {
    public var service: UInt8
    public var commands: [UInt8]

    public init(service: UInt8, commands: [UInt8]) {
        self.service = service
        self.commands = commands
    }
}

/// Mirrors the three explicit throw sites of upstream's own
/// `SupportedCommandsListException`, plus two further cases standing
/// in for a crash upstream would hit via an unchecked Java exception —
/// see this file's header for why those two are modeled rather than
/// left to trap.
public enum SupportedCommandsListError: Error, Equatable {
    /// Upstream: `"Commandslist is not yet set"` — a `0x04` (bitmap)
    /// element appeared before any `0x02` (service) element.
    case bitmapBeforeService
    /// Upstream: `"Unknown tag encountered"` — an element tag other
    /// than `0x02`/`0x04` appeared inside the `0x81` container. The
    /// offending tag is carried here for diagnostics; upstream's own
    /// message carries no such detail.
    case unknownTag(UInt8)
    /// Upstream: `"CommandLists is empty"` — the `0x81` container had
    /// no elements at all.
    case empty
    /// Stands in for upstream's unchecked `NullPointerException`: a
    /// `0x02` service byte this project's `supportedCommandsPerService`
    /// table has no entry for.
    case unknownService(UInt8)
    /// Stands in for upstream's unchecked
    /// `ArrayIndexOutOfBoundsException`: a `0x04` bitmap longer than
    /// its service's known-command list.
    case bitmapIndexOutOfRange(service: UInt8, bitmapLength: Int, knownCommandCount: Int)
}

public enum SupportedCommandsResponse {
    public static let commandId: UInt8 = DeviceConfigCommand.supportedCommands.rawValue

    /// Mirrors `SupportedCommands.Response.parseTlv()`: walks the
    /// `0x81` container's elements in the order they were parsed (not
    /// grouped by tag — matching upstream's own
    /// `for (HuaweiTLV.TLV tlv : containerTLV.get())`), starting a new
    /// entry on each `0x02` (a single raw service-id byte) and, on each
    /// following `0x04` (a one-byte-per-known-command bitmap), looking
    /// up which command-id bytes are flagged `1` in
    /// `supportedCommandsPerService[service]` by position.
    public static func parse(_ tlv: HuaweiTLV) throws -> [SupportedCommandsEntry] {
        let container = try tlv.object(0x81)

        var result: [SupportedCommandsEntry] = []

        for element in container.elements {
            switch element.tag {
            case 0x02:
                let service = element.value.first ?? 0
                result.append(SupportedCommandsEntry(service: service, commands: []))
            case 0x04:
                guard !result.isEmpty else {
                    throw SupportedCommandsListError.bitmapBeforeService
                }
                let service = result[result.count - 1].service
                guard let knownCommands = supportedCommandsPerService[service] else {
                    throw SupportedCommandsListError.unknownService(service)
                }
                guard element.value.count <= knownCommands.count else {
                    throw SupportedCommandsListError.bitmapIndexOutOfRange(
                        service: service,
                        bitmapLength: element.value.count,
                        knownCommandCount: knownCommands.count
                    )
                }
                var commands: [UInt8] = []
                for (i, flag) in element.value.enumerated() where flag == 1 {
                    commands.append(knownCommands[i])
                }
                result[result.count - 1].commands = commands
            default:
                throw SupportedCommandsListError.unknownTag(element.tag)
            }
        }

        guard !result.isEmpty else {
            throw SupportedCommandsListError.empty
        }

        return result
    }
}
