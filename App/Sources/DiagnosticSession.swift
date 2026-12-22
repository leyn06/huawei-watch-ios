// Raw BLE probe: shows every byte in both directions and interprets as little
// as possible. It deliberately does not reuse `WatchConnection`, because the
// open questions (RESEARCH.md, open question #1) need control over which write
// characteristic is used and visibility of each notify characteristic.
//
// Licensed under the GNU Affero General Public License v3.0 or later. See /LICENSE.

import AntipodeProtocol
import CoreBluetooth
import Foundation

struct FoundDevice: Identifiable {
    let peripheral: CBPeripheral
    var name: String
    var note: String
    var id: UUID { peripheral.identifier }
}

/// All CoreBluetooth callbacks arrive on the main queue (`queue: nil`).
final class DiagnosticSession: NSObject, ObservableObject {
    @Published private(set) var devices: [FoundDevice] = []
    @Published private(set) var status = "Initialisation"
    @Published private(set) var lines: [String] = []
    @Published private(set) var writable: [String] = []

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristics: [String: CBCharacteristic] = [:]
    private var reassemblers: [String: HuaweiPacketReassembler] = [:]

    private let service = CBUUID(string: "FE86")

    private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    override init() {
        super.init()
        logHeader()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    var logText: String { lines.joined(separator: "\n") }

    func log(_ message: String) {
        lines.append("\(clock.string(from: Date()))  \(message)")
    }

    func clearLog() {
        lines = []
        logHeader()
    }

    /// First line of the journal, so that a pasted log says where it comes from.
    private func logHeader() {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: info.machine) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        log("Diagnostic Montre \(version), iOS \(system.majorVersion).\(system.minorVersion)."
            + "\(system.patchVersion), \(model)")
    }

    func scan() {
        guard central.state == .poweredOn else {
            log("Bluetooth indisponible (état \(central.state.rawValue))")
            return
        }
        devices = []
        // A watch already connected to the phone no longer advertises.
        for known in central.retrieveConnectedPeripherals(withServices: [service]) {
            add(known, name: known.name, note: "déjà connectée à l'iPhone")
        }
        // Unfiltered: it is not confirmed that the watch advertises FE86.
        central.scanForPeripherals(withServices: nil, options: nil)
        status = "Recherche en cours"
        log("Recherche lancée")
    }

    func connect(_ device: FoundDevice) {
        central.stopScan()
        disconnect()
        peripheral = device.peripheral
        device.peripheral.delegate = self
        status = "Connexion à \(device.name)"
        log(status)
        central.connect(device.peripheral, options: nil)
    }

    func disconnect() {
        if let peripheral { central.cancelPeripheralConnection(peripheral) }
        peripheral = nil
        writeCharacteristics = [:]
        reassemblers = [:]
        writable = []
    }

    /// Sends the first pairing request (service 0x01, command 0x01), unencrypted.
    func sendLinkParams(to uuid: String, includeTagSix: Bool) {
        guard let peripheral, let characteristic = writeCharacteristics[uuid] else {
            log("Pas de caractéristique \(uuid)")
            return
        }
        let request = LinkParamsRequest(deviceType: includeTagSix ? .aw : .br)
        let frames = HuaweiPacketSerializer.serialize(
            serviceId: 0x01,
            commandId: 0x01,
            payload: request.buildRequestTLV().serialize()
        )
        for frame in frames {
            log("→ \(uuid)  \(hex(frame))")
            peripheral.writeValue(Data(frame), for: characteristic, type: .withoutResponse)
        }
    }

    /// Decodes the answer to our own request (01/01) so the tester can tell at
    /// a glance whether the ported format matches the watch.
    private func describeLinkParams(_ packet: ReassembledHuaweiPacket) {
        guard packet.serviceId == 0x01, packet.commandId == 0x01 else { return }
        do {
            let answer = try LinkParamsResponse(tlv: HuaweiTLV().parse(packet.payload))
            log("   LinkParams reconnu : protocole \(answer.protocolVersion), tranche \(answer.sliceSize), "
                + "mtu \(answer.mtu), mode \(answer.deviceSupportType), auth \(answer.authVersion)/\(answer.authAlgo), "
                + "appairage \(answer.bondState), chiffrement \(answer.encryptMethod)")
        } catch {
            log("   réponse 01/01 non reconnue : \(error)")
        }
    }

    private func add(_ found: CBPeripheral, name: String?, note: String) {
        guard let name, !devices.contains(where: { $0.id == found.identifier }) else { return }
        devices.append(FoundDevice(peripheral: found, name: name, note: note))
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

extension DiagnosticSession: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        status = central.state == .poweredOn ? "Prêt" : "Bluetooth indisponible"
        log("État Bluetooth : \(central.state.rawValue)")
    }

    func centralManager(_ central: CBCentralManager, didDiscover found: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        let name = found.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        add(found, name: name, note: "signal \(rssi) dBm")
    }

    func centralManager(_ central: CBCentralManager, didConnect connected: CBPeripheral) {
        status = "Connecté"
        log("Connecté, découverte des services")
        log("Longueur max d'écriture sans réponse : \(connected.maximumWriteValueLength(for: .withoutResponse))")
        connected.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect failed: CBPeripheral, error: Error?) {
        status = "Échec de connexion"
        log("Échec : \(error?.localizedDescription ?? "inconnu")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral gone: CBPeripheral, error: Error?) {
        // Ignore the late callback of a connection that was already replaced.
        guard peripheral == nil || gone.identifier == peripheral?.identifier else { return }
        status = "Déconnecté"
        log("Déconnecté \(error?.localizedDescription ?? "")")
        writable = []
        writeCharacteristics = [:]
    }
}

extension DiagnosticSession: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { log("Erreur services : \(error.localizedDescription)") }
        let services = peripheral.services ?? []
        log("Services : \(services.map { $0.uuid.uuidString }.joined(separator: ", "))")
        for found in services { peripheral.discoverCharacteristics(nil, for: found) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor found: CBService, error: Error?) {
        if let error { log("Erreur caractéristiques : \(error.localizedDescription)") }
        for characteristic in found.characteristics ?? [] {
            let uuid = characteristic.uuid.uuidString
            log("\(found.uuid.uuidString)/\(uuid) propriétés 0x\(String(characteristic.properties.rawValue, radix: 16))")
            guard found.uuid == service else { continue }
            if characteristic.properties.contains(.writeWithoutResponse) {
                writeCharacteristics[uuid] = characteristic
                writable = writeCharacteristics.keys.sorted()
            }
            if characteristic.properties.contains(.notify) {
                peripheral.setNotifyValue(true, for: characteristic)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid.uuidString
        if let error {
            log("Abonnement \(uuid) refusé : \(error.localizedDescription)")
        } else {
            log("Abonnement \(uuid) : \(characteristic.isNotifying ? "actif" : "inactif")")
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid.uuidString
        if let error { log("Erreur \(uuid) : \(error.localizedDescription)") }
        guard let data = characteristic.value else { return }
        var pending = Array(data)
        log("← \(uuid)  \(hex(pending))")
        let reassembler = reassemblers[uuid] ?? HuaweiPacketReassembler()
        reassemblers[uuid] = reassembler
        while !pending.isEmpty {
            do {
                let result = try reassembler.feed(pending)
                if let packet = result.packet {
                    log(String(format: "   paquet %02X/%02X, %d octets de contenu",
                               packet.serviceId, packet.commandId, packet.payload.count))
                    describeLinkParams(packet)
                }
                guard result.leftover.count < pending.count else { break }
                pending = result.leftover
            } catch {
                log("   non décodé : \(error)")
                reassemblers[uuid] = nil
                break
            }
        }
    }
}
