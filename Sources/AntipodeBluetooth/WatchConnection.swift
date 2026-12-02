// Antipode — an independent iOS client for Huawei wearables
//
// CoreBluetooth transport. Connects to the Watch Fit 4's confirmed custom
// `0xFE86` service, writes outgoing frames to the write-without-response
// characteristics (`0xFE01`/`0xFE05`), subscribes to the notify
// characteristics (`0xFE02`/`0xFE06`), and feeds incoming bytes through
// AntipodeProtocol's `HuaweiPacketReassembler`.
//
// GATT layout confirmed against a real Watch Fit 4 via LightBlue (service
// scan, then each characteristic's own Properties screen) — see
// RESEARCH.md, "First real-device confirmation" and the two
// property-confirmation notes under it (2026-12-02). FE01/FE05 are
// write-without-response only (no read, no notify); FE02/FE06 are
// notify-only (no read, no write) — that's directly confirmed, not
// inferred. Which pair the real protocol actually uses, and whether both
// are live for one connection, is still open (RESEARCH.md open question
// #1's unresolved follow-up), so this type subscribes to both and treats
// either write characteristic as usable, deferring that question to
// whatever responses actually come back once this is run against the
// real device.
//
// This file is original work for this project (not a port — Gadgetbridge
// talks RFCOMM on Android, not BLE, so there's no equivalent upstream
// code to port here), licensed like the rest of this project under the
// GNU Affero General Public License v3.0 or later. See /LICENSE at the
// repository root for the full license text.
//
// NOTE: this type deliberately only moves bytes. It does not decrypt
// (EncryptedEnvelope.swift/Crypto.swift), parse TLV (TLV.swift), or drive
// the pairing/auth state machine (PairingSequence.swift/
// PairingPackets.swift) — wiring those together into a full session is
// the next layer up, not this file's job. Untested against the real
// device yet: this is a first cut, written from the confirmed GATT
// layout, not yet exercised against real hardware (no Bluetooth in the
// cloud sandbox this was written in — see RESEARCH.md's note on that
// limitation).

import CoreBluetooth
import Foundation
import AntipodeProtocol

/// GATT identifiers for the Watch Fit 4's custom Huawei Link Protocol
/// service, confirmed by direct device inspection — see file header.
public enum HuaweiGATT {
    public static let serviceUUID = CBUUID(string: "FE86")

    /// Write-without-response only (confirmed via LightBlue Properties).
    public static let writeCharacteristicUUIDs: [CBUUID] = [
        CBUUID(string: "FE01"),
        CBUUID(string: "FE05")
    ]

    /// Notify only (confirmed via LightBlue Properties).
    public static let notifyCharacteristicUUIDs: [CBUUID] = [
        CBUUID(string: "FE02"),
        CBUUID(string: "FE06")
    ]

    public static let allCharacteristicUUIDs: [CBUUID] =
        writeCharacteristicUUIDs + notifyCharacteristicUUIDs
}

public enum WatchConnectionError: Error, Equatable {
    case notReady
    case serviceNotFound
    case noWriteCharacteristic
}

/// Delegate for watch-connection lifecycle events and incoming packets.
public protocol WatchConnectionDelegate: AnyObject {
    /// Fired once at least one notify characteristic has confirmed it is
    /// subscribed and a write characteristic has been found — the
    /// earliest point at which `send` can succeed.
    func watchConnectionDidConnect(_ connection: WatchConnection)
    func watchConnection(_ connection: WatchConnection, didDisconnectWithError error: Error?)
    func watchConnection(_ connection: WatchConnection, didFail error: Error)
    func watchConnection(_ connection: WatchConnection, didReceive packet: ReassembledHuaweiPacket)
}

/// Scans for, connects to, and exchanges Huawei Link Protocol packets with
/// a Watch Fit 4 (or any peripheral exposing the same `0xFE86` service)
/// over CoreBluetooth.
public final class WatchConnection: NSObject {
    public weak var delegate: WatchConnectionDelegate?

    /// Slice size for outgoing writes, in bytes. Matches
    /// `HuaweiPacketSerializer`'s pre-negotiation default; update once a
    /// `LinkParamsResponse.sliceSize` has been read for this connection
    /// (see PairingPackets.swift).
    public var sliceSize: Int = 0xF4

    private let central: CBCentralManager
    private var peripheral: CBPeripheral?
    private var writeCharacteristic: CBCharacteristic?
    private var hasReportedConnected = false
    private let reassembler = HuaweiPacketReassembler()

    /// When set (by `connect(to:)`), scanning/discovery only considers a
    /// peripheral with this identifier — lets a caller reconnect to a
    /// previously-paired device instead of accepting any `0xFE86`
    /// advertiser found while scanning.
    private var targetIdentifier: UUID?

    public init(delegate: WatchConnectionDelegate? = nil, queue: DispatchQueue? = nil) {
        self.delegate = delegate
        self.central = CBCentralManager(delegate: nil, queue: queue)
        super.init()
        self.central.delegate = self
    }

    /// Starts scanning for any peripheral advertising the `0xFE86`
    /// service. Only takes effect once `central.state == .poweredOn`;
    /// CoreBluetooth silently ignores scan requests made before that, so
    /// callers scanning immediately after `init` should retry (or wrap
    /// this type) on their own `centralManagerDidUpdateState` if they
    /// need to know when it's safe to call this.
    public func startScanning() {
        central.scanForPeripherals(withServices: [HuaweiGATT.serviceUUID], options: nil)
    }

    public func stopScanning() {
        central.stopScan()
    }

    /// Connects directly to a previously-discovered peripheral (e.g. one
    /// retained from an earlier scan, or looked up again via
    /// `CBCentralManager.retrievePeripherals(withIdentifiers:)`), skipping
    /// the scan step.
    public func connect(to peripheral: CBPeripheral) {
        stopScanning()
        hasReportedConnected = false
        writeCharacteristic = nil
        self.peripheral = peripheral
        self.targetIdentifier = peripheral.identifier
        peripheral.delegate = self
        central.connect(peripheral, options: nil)
    }

    public func disconnect() {
        guard let peripheral else { return }
        central.cancelPeripheralConnection(peripheral)
    }

    /// Serializes `payload` into one or more framed packets (slicing per
    /// `sliceSize` when needed) and writes each with
    /// `CBCharacteristicWriteType.withoutResponse` — confirmed the only
    /// write type either write characteristic supports, so there is no
    /// GATT-level acknowledgement to wait on; a caller needing
    /// confirmation that the watch received this should watch for the
    /// protocol's own response packet via the delegate instead.
    public func send(serviceId: UInt8, commandId: UInt8, payload: [UInt8]) {
        guard let peripheral, let writeCharacteristic else {
            delegate?.watchConnection(self, didFail: WatchConnectionError.notReady)
            return
        }
        let frames = HuaweiPacketSerializer.serialize(
            serviceId: serviceId,
            commandId: commandId,
            payload: payload,
            sliceSize: sliceSize
        )
        for frame in frames {
            peripheral.writeValue(Data(frame), for: writeCharacteristic, type: .withoutResponse)
        }
    }

    private func feed(_ bytes: [UInt8]) {
        var pending = bytes
        while !pending.isEmpty {
            let result: (packet: ReassembledHuaweiPacket?, leftover: [UInt8])
            do {
                result = try reassembler.feed(pending)
            } catch {
                delegate?.watchConnection(self, didFail: error)
                return
            }
            if let packet = result.packet {
                delegate?.watchConnection(self, didReceive: packet)
            }
            guard result.leftover.count < pending.count else { break } // no progress; avoid looping forever
            pending = result.leftover
        }
    }
}

extension WatchConnection: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Intentionally empty: this type doesn't surface Bluetooth
        // permission/power state on its own. A caller that needs to show
        // "turn on Bluetooth" UI should observe `central.state` through
        // its own CBCentralManagerDelegate wrapper, or this type can grow
        // a dedicated delegate method once that's actually needed.
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard targetIdentifier == nil || peripheral.identifier == targetIdentifier else { return }
        connect(to: peripheral)
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([HuaweiGATT.serviceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        delegate?.watchConnection(self, didFail: error ?? WatchConnectionError.notReady)
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        writeCharacteristic = nil
        hasReportedConnected = false
        delegate?.watchConnection(self, didDisconnectWithError: error)
    }
}

extension WatchConnection: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error {
            delegate?.watchConnection(self, didFail: error)
            return
        }
        guard let service = peripheral.services?.first(where: { $0.uuid == HuaweiGATT.serviceUUID }) else {
            delegate?.watchConnection(self, didFail: WatchConnectionError.serviceNotFound)
            return
        }
        peripheral.discoverCharacteristics(HuaweiGATT.allCharacteristicUUIDs, for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        if let error {
            delegate?.watchConnection(self, didFail: error)
            return
        }
        for characteristic in service.characteristics ?? [] {
            if HuaweiGATT.writeCharacteristicUUIDs.contains(characteristic.uuid), writeCharacteristic == nil {
                writeCharacteristic = characteristic
            }
            if HuaweiGATT.notifyCharacteristicUUIDs.contains(characteristic.uuid) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
        guard writeCharacteristic != nil else {
            delegate?.watchConnection(self, didFail: WatchConnectionError.noWriteCharacteristic)
            return
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            delegate?.watchConnection(self, didFail: error)
            return
        }
        guard characteristic.isNotifying, !hasReportedConnected, writeCharacteristic != nil else { return }
        hasReportedConnected = true
        delegate?.watchConnectionDidConnect(self)
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        if let error {
            delegate?.watchConnection(self, didFail: error)
            return
        }
        guard let data = characteristic.value else { return }
        feed(Array(data))
    }
}
