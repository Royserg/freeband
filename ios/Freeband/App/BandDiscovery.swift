import Combine
import CoreBluetooth

@MainActor final class BandDiscovery: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate {
    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        let address: String?
        let signal: Int?
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var status = ""
    private let service = CBUUID(string: "FE95")
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var searching = false
    private var expected: String?

    func start(address: String?) {
        stop()
        devices.removeAll()
        peripherals.removeAll()
        expected = address
        searching = true
        if let central { centralManagerDidUpdateState(central) }
        else { central = CBCentralManager(delegate: self, queue: .main) }
    }

    func stop() {
        searching = false
        if central?.isScanning == true { central?.stopScan() }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard searching else { return }
        devices.removeAll()
        guard central.state == .poweredOn else {
            status = BandLink.message(for: central.state)
            return
        }
        status = String(localized: "Searching nearby… Keep your band awake and disconnect it from other devices.")
        for device in central.retrieveConnectedPeripherals(withServices: [service]) {
            include(device, name: device.name, address: nil, signal: nil)
        }
        central.scanForPeripherals(withServices: nil)
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData info: [String: Any], rssi: NSNumber) {
        guard searching, (info[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue != false else { return }
        let beacon = (info[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[service]
        let name = info[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let services = info[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let lower = name?.lowercased() ?? ""
        guard beacon != nil || services.contains(service) || lower.hasPrefix("xiaomi") || lower.hasPrefix("redmi") else { return }
        include(peripheral, name: name, address: beacon.flatMap(BandLink.beaconMAC), signal: rssi.intValue == 127 ? nil : rssi.intValue)
    }

    private func include(_ peripheral: CBPeripheral, name: String?, address: String?, signal: Int?) {
        let id = peripheral.identifier
        let index = devices.firstIndex { $0.id == id }
        let mac = address ?? index.flatMap { devices[$0].address }
        if let expected, let mac, expected != mac {
            if let index { devices.remove(at: index) }
            return
        }
        let fallback = "Xiaomi · \(mac.map { String($0.suffix(4)) } ?? String(id.uuidString.prefix(4)))"
        let label = name.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        let device = Device(id: id, name: label, address: mac, signal: signal)
        peripherals[id] = peripheral
        if let index { devices[index] = device } else { devices.append(device) }
    }
}
