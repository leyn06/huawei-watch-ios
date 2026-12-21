// Antipode — tests for `ResponseRouting.swift`.
// Licensed under the GNU Affero General Public License v3.0 or later.

import XCTest
@testable import AntipodeProtocol

final class ResponseRoutingTests: XCTestCase {

    private func frame(_ service: UInt8, _ command: UInt8, _ payload: [UInt8] = [1, 2]) -> [UInt8] {
        HuaweiPacketSerializer.serialize(serviceId: service, commandId: command, payload: payload)[0]
    }

    private func packet(_ service: UInt8, _ command: UInt8) -> ReassembledHuaweiPacket {
        ReassembledHuaweiPacket(serviceId: service, commandId: command, payload: [1, 2])
    }

    func testFirstMatchWinsAndIsRemoved() {
        let router = HuaweiResponseRouter()
        router.add(PendingResponse(id: 1, serviceId: 1, commandId: 2))
        router.add(PendingResponse(id: 2, serviceId: 1, commandId: 2))
        XCTAssertEqual(router.receive(frame(1, 2)).routed, [.response(requestId: 1, packet(1, 2))])
        XCTAssertEqual(router.receive(frame(1, 2)).routed, [.response(requestId: 2, packet(1, 2))])
        XCTAssertEqual(router.receive(frame(1, 2)).routed, [.unsolicited(packet(1, 2))])
    }

    func testPersistentRequestStaysRegistered() {
        let router = HuaweiResponseRouter()
        router.add(PendingResponse(id: 7, serviceId: 3, commandId: 4, autoRemove: false))
        _ = router.receive(frame(3, 4))
        XCTAssertEqual(router.receive(frame(3, 4)).routed, [.response(requestId: 7, packet(3, 4))])
        router.remove(id: 7)
        XCTAssertTrue(router.pending.isEmpty)
    }

    func testConcatenatedAndSplitChunks() {
        let router = HuaweiResponseRouter()
        let second = frame(5, 6)
        let first = router.receive(frame(1, 2) + Array(second[0..<4]))
        XCTAssertEqual(first.routed, [.unsolicited(packet(1, 2))])
        XCTAssertNil(first.error)
        XCTAssertEqual(router.receive(Array(second[4...])).routed, [.unsolicited(packet(5, 6))])
    }

    func testErrorKeepsEarlierPacketsAndRecovers() {
        let router = HuaweiResponseRouter()
        let result = router.receive(frame(1, 2) + [0x00, 0x00])
        XCTAssertEqual(result.routed, [.unsolicited(packet(1, 2))])
        XCTAssertNotNil(result.error)
        XCTAssertEqual(router.receive(frame(1, 2)).routed, [.unsolicited(packet(1, 2))])
    }
}
