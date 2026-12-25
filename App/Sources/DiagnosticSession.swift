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
    /// Every subscription has been answered, so an answer can be received.
    @Published private(set) var ready = false
    @Published private(set) var testing = false

    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeCharacteristics: [String: CBCharacteristic] = [:]
    private var reassemblers: [String: HuaweiPacketReassembler] = [:]
    private var awaitedSubscriptions: Set<String> = []
    private var probe: HandshakeProbe?
    private var probeTimer: DispatchWorkItem?
    /// How many of the last `lines` were logged since the app was launched.
    private var linesSinceLaunch = 0

    /// The journal is saved, so that a crash or a closed app does not lose it.
    private let savedJournal = "journal"
    private let keptLines = 600

    private let service = CBUUID(string: "FE86")
    private let answerDelay: TimeInterval = 5

    private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    override init() {
        super.init()
        lines = UserDefaults.standard.stringArray(forKey: savedJournal) ?? []
        logHeader()
        central = CBCentralManager(delegate: self, queue: nil)
    }

    var logText: String { lines.joined(separator: "\n") }

    /// The journal without what an earlier launch left in it.
    var linesOfThisLaunch: [String] { Array(lines.suffix(linesSinceLaunch)) }

    func log(_ message: String) {
        var new = lines
        new.append("\(clock.string(from: Date()))  \(message)")
        new.removeFirst(max(0, new.count - keptLines))
        lines = new
        linesSinceLaunch += 1
        UserDefaults.standard.set(new, forKey: savedJournal)
    }

    func clearLog() {
        lines = []
        linesSinceLaunch = 0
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
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        log("Diagnostic Montre \(version), iOS \(system.majorVersion).\(system.minorVersion)."
            + "\(system.patchVersion), \(model), le \(day.string(from: Date()))")
    }

    func scan() {
        guard central.state == .poweredOn else {
            log("Bluetooth indisponible (état \(central.state.rawValue))")
            return
        }
        devices = []
        // A watch already connected to the phone no longer advertises. The two
        // standard services (device information, battery) catch it if iOS
        // does not list it under FE86.
        let lookup = [service, CBUUID(string: "180A"), CBUUID(string: "180F")]
        for known in central.retrieveConnectedPeripherals(withServices: lookup) {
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
        forgetConnection()
    }

    private func forgetConnection() {
        stopTest(because: "connexion perdue")
        writeCharacteristics = [:]
        reassemblers = [:]
        awaitedSubscriptions = []
        writable = []
        ready = false
    }

    /// Runs `HandshakeProbe`: two read-only requests, on every channel.
    func runAutomaticTest() {
        guard ready, !testing else { return }
        var new = HandshakeProbe(writeCharacteristics: writable)
        log("Test automatique : début")
        testing = true
        let step = new.start()
        probe = new
        follow(step)
    }

    private func follow(_ step: HandshakeProbe.Step) {
        switch step {
        case .keepWaiting:
            return
        case .send(let request):
            let name = request.kind == .linkParams ? "LinkParams" : "DeviceStatus"
            log("Essai \(name) sur \(request.characteristic)\(request.tagSix ? " avec le tag 0x06" : "")")
            send(request.frames, to: request.characteristic)
            probeTimer?.cancel()
            let timer = DispatchWorkItem { [weak self] in
                guard let self, var probe = self.probe else { return }
                self.log("Pas de réponse en \(Int(self.answerDelay)) secondes")
                let next = probe.timeOut()
                self.probe = probe
                self.follow(next)
            }
            probeTimer = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + answerDelay, execute: timer)
        case .finished:
            summarize()
            endTest()
        }
    }

    private func stopTest(because reason: String) {
        guard testing else { return }
        log("Test automatique interrompu : \(reason)")
        summarize()
        endTest()
    }

    private func endTest() {
        probeTimer?.cancel()
        probeTimer = nil
        probe = nil
        testing = false
    }

    /// The lines that matter in a pasted journal.
    private func summarize() {
        guard let probe else { return }
        guard let answer = probe.linkParams, let request = probe.answeredRequest else {
            log("Bilan : aucune réponse LinkParams reconnue (essais : \(probe.linkParamsAttempts), "
                + "réponses illisibles : \(probe.unrecognizedAnswers))")
            return
        }
        log("Bilan : LinkParams répondu (envoi \(request.characteristic), réponse "
            + "\(probe.answerCharacteristic ?? "?"), tag 0x06 \(request.tagSix ? "oui" : "non"))")
        log("Bilan : \(describe(answer))")
        if let status = probe.deviceStatus {
            log("Bilan : DeviceStatus répondu, statut \(status.status.map { String($0) } ?? "absent")")
        } else {
            log("Bilan : pas de réponse DeviceStatus reconnue")
        }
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
        send(frames, to: uuid)
    }

    private func send(_ frames: [[UInt8]], to uuid: String) {
        guard let peripheral, let characteristic = writeCharacteristics[uuid] else {
            log("Pas de caractéristique \(uuid)")
            return
        }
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
            log("   LinkParams reconnu : \(describe(answer))")
        } catch {
            log("   réponse 01/01 non reconnue : \(error)")
        }
    }

    private func describe(_ answer: LinkParamsResponse) -> String {
        "protocole \(answer.protocolVersion), tranche \(answer.sliceSize), mtu \(answer.mtu), "
            + "mode \(answer.deviceSupportType), auth \(answer.authVersion)/\(answer.authAlgo), "
            + "appairage \(answer.bondState), chiffrement \(answer.encryptMethod)"
    }

    private func add(_ found: CBPeripheral, name: String?, note: String) {
        guard let name, !devices.contains(where: { $0.id == found.identifier }) else { return }
        let device = FoundDevice(peripheral: found, name: name, note: note)
        // Huawei devices go first: the list of nearby devices can be long.
        func isHuawei(_ name: String) -> Bool { name.localizedCaseInsensitiveContains("huawei") }
        if isHuawei(name) {
            devices.insert(device, at: devices.prefix { isHuawei($0.name) }.count)
        } else {
            devices.append(device)
        }
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

extension DiagnosticSession: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: status = "Prêt"
        case .poweredOff: status = "Bluetooth éteint"
        case .unauthorized: status = "Bluetooth refusé (voir Réglages)"
        default: status = "Bluetooth indisponible"
        }
        log("État Bluetooth : \(central.state.rawValue) (\(status))")
        // Without Bluetooth there is no disconnection callback to rely on.
        if central.state != .poweredOn {
            peripheral = nil
            devices = []
            forgetConnection()
        }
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
        forgetConnection()
    }
}

extension DiagnosticSession: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        if let error { log("Erreur services : \(error.localizedDescription)") }
        let services = peripheral.services ?? []
        log("Services : \(services.map { $0.uuid.uuidString }.joined(separator: ", "))")
        if error == nil, !services.contains(where: { $0.uuid == service }) {
            status = "Pas de service FE86"
            log("Pas de service FE86 : ce n'est sans doute pas la montre")
        }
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
                awaitedSubscriptions.insert(uuid)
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
        if awaitedSubscriptions.remove(uuid) != nil {
            ready = awaitedSubscriptions.isEmpty && !writable.isEmpty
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
                    if var probe {
                        let next = probe.receive(packet, from: uuid)
                        self.probe = probe
                        follow(next)
                    }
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
