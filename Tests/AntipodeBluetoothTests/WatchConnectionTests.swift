// Antipode — an independent iOS client for Huawei wearables
//
// Licensed under the GNU Affero General Public License v3.0 or later.
// See /LICENSE at the repository root for the full license text.
//
// These tests deliberately don't exercise real CoreBluetooth I/O — there's
// no Bluetooth hardware in CI (macos-15 runner, no paired peripheral), and
// faking CBCentralManager/CBPeripheral would need a mocking layer this
// project doesn't have yet. What's checked here is the part that's safe
// and meaningful to check without hardware: the GATT identifiers match
// what RESEARCH.md documents as confirmed against the real device, and
// the type's plain Swift state (no CoreBluetooth calls involved) behaves
// as expected.

import XCTest
import CoreBluetooth
import AntipodeProtocol
@testable import AntipodeBluetooth

final class WatchConnectionTests: XCTestCase {
    func testServiceUUIDMatchesConfirmedDeviceScan() {
        XCTAssertEqual(HuaweiGATT.serviceUUID, CBUUID(string: "FE86"))
    }

    func testWriteCharacteristicsMatchConfirmedWriteWithoutResponseOnlyPair() {
        XCTAssertEqual(
            Set(HuaweiGATT.writeCharacteristicUUIDs),
            Set([CBUUID(string: "FE01"), CBUUID(string: "FE05")])
        )
    }

    func testNotifyCharacteristicsMatchConfirmedNotifyOnlyPair() {
        XCTAssertEqual(
            Set(HuaweiGATT.notifyCharacteristicUUIDs),
            Set([CBUUID(string: "FE02"), CBUUID(string: "FE06")])
        )
    }

    func testAllCharacteristicsIsExactlyWritePlusNotifyWithNoOverlap() {
        let writeSet = Set(HuaweiGATT.writeCharacteristicUUIDs)
        let notifySet = Set(HuaweiGATT.notifyCharacteristicUUIDs)
        XCTAssertTrue(writeSet.isDisjoint(with: notifySet))
        XCTAssertEqual(Set(HuaweiGATT.allCharacteristicUUIDs), writeSet.union(notifySet))
    }

    func testDefaultSliceSizeMatchesSerializerPreNegotiationDefault() {
        // Instantiating WatchConnection only constructs a CBCentralManager
        // (no scanning, no I/O), which is safe even with no Bluetooth
        // hardware present -- it just ends up in a non-powered-on state.
        let connection = WatchConnection()
        XCTAssertEqual(connection.sliceSize, 0xF4)
    }

    func testSendBeforeConnectingReportsNotReadyRatherThanCrashing() {
        final class RecordingDelegate: WatchConnectionDelegate {
            var failures: [Error] = []
            func watchConnectionDidConnect(_ connection: WatchConnection) {}
            func watchConnection(_ connection: WatchConnection, didDisconnectWithError error: Error?) {}
            func watchConnection(_ connection: WatchConnection, didFail error: Error) { failures.append(error) }
            func watchConnection(_ connection: WatchConnection, didReceive packet: ReassembledHuaweiPacket) {}
        }

        let delegateRecorder = RecordingDelegate()
        let connection = WatchConnection(delegate: delegateRecorder)
        connection.send(serviceId: 0x01, commandId: 0x01, payload: [])

        XCTAssertEqual(delegateRecorder.failures.count, 1)
        XCTAssertEqual(delegateRecorder.failures.first as? WatchConnectionError, .notReady)
    }
}
