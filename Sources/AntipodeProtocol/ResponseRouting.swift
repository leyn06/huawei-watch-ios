// Antipode — an independent iOS client for Huawei wearables
//
// Ported from:
//
//     Gadgetbridge — service/devices/huawei/ResponseManager.java
//     (and `Request.handleResponse(HuaweiPacket)`'s matching rule)
//     https://codeberg.org/Freeyourgadget/Gadgetbridge
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.

/// A request waiting for a response. `id` is the caller's own handle.
public struct PendingResponse: Equatable {
    public let id: Int
    public let serviceId: UInt8
    public let commandId: UInt8
    /// `false` keeps the entry registered after a match. Upstream
    /// overrides this for file-download blocks and stress calibration.
    public let autoRemove: Bool

    public init(id: Int, serviceId: UInt8, commandId: UInt8, autoRemove: Bool = true) {
        self.id = id
        self.serviceId = serviceId
        self.commandId = commandId
        self.autoRemove = autoRemove
    }
}

public enum RoutedPacket: Equatable {
    case response(requestId: Int, ReassembledHuaweiPacket)
    /// Nothing was waiting for it: upstream's `AsynchronousResponse`.
    case unsolicited(ReassembledHuaweiPacket)
}

/// Not thread-safe; use one per connection, from one queue (upstream
/// synchronizes its handler list instead).
public final class HuaweiResponseRouter {
    private var reassembler = HuaweiPacketReassembler()
    public private(set) var pending: [PendingResponse] = []

    public init() {}

    public func add(_ request: PendingResponse) {
        pending.append(request)
    }

    public func remove(id: Int) {
        if let index = pending.firstIndex(where: { $0.id == id }) {
            pending.remove(at: index)
        }
    }

    /// Routes every packet completed by `data`, which may hold part of
    /// one packet or several. Matching is service id plus command id,
    /// first registered wins. On a framing error the rest of the chunk
    /// and all partial state are dropped, as upstream does, but packets
    /// already routed from the same chunk are still returned.
    public func receive(_ data: [UInt8]) -> (routed: [RoutedPacket], error: Error?) {
        var routed: [RoutedPacket] = []
        var remaining = data
        repeat {
            do {
                let (packet, leftover) = try reassembler.feed(remaining)
                remaining = leftover
                if let packet { routed.append(route(packet)) }
            } catch {
                reassembler = HuaweiPacketReassembler()
                return (routed, error)
            }
        } while !remaining.isEmpty
        return (routed, nil)
    }

    private func route(_ packet: ReassembledHuaweiPacket) -> RoutedPacket {
        guard let index = pending.firstIndex(where: {
            $0.serviceId == packet.serviceId && $0.commandId == packet.commandId
        }) else {
            return .unsolicited(packet)
        }
        let request = pending[index]
        if request.autoRemove { pending.remove(at: index) }
        return .response(requestId: request.id, packet)
    }
}
