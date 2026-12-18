import CoreBluetooth
import Foundation

// Finds bands and heart rate sensors near the Mac and shows two standard values of the one the
// user picks: Battery Level (180F/2A19) and Heart Rate Measurement (180D/2A37).
//
// It never speaks the Xiaomi protocol: no login, no FE95 characteristic, and no write except the
// notification subscriptions. It connects only when `monitor(_:)` is called, and Bluetooth itself
// starts at the first `scan()` or `monitor(_:)`. A Xiaomi session for the same band starts from
// its own central after `monitoring` is false again.
//
// Byte layouts, sources and what is still unmeasured: findings.md section 6.3.

@MainActor
final class MacScanner: NSObject, ObservableObject {
    struct Device: Identifiable, Equatable {
        /// `CBPeripheral.identifier`: stable on this Mac, so another central can retrieve the same band.
        let id: UUID
        var name: String
        /// dBm of the last advert; nil when the device is connected instead of advertising, or the search is not running.
        var rssi: Int?
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var status = "Bluetooth is not in use."
    @Published private(set) var scanning = false
    /// True from `monitor(_:)` until the connection is released, which includes connecting and disconnecting.
    @Published private(set) var monitoring = false
    @Published private(set) var heartRate: Int?
    @Published private(set) var battery: Int?

    // MARK: decoding

    struct HeartRateSample: Equatable {
        let bpm: Int
        /// nil when the sensor does not report skin contact.
        let contact: Bool?

        /// The value to show: nothing while the sensor says it has no skin contact or sends 0.
        var reading: Int? { contact == false || bpm == 0 ? nil : bpm }
    }

    /// Heart Rate Measurement: flags, then the rate as uint8 or (flags bit 0) uint16 little-endian.
    /// Flags bit 2 says the sensor reports skin contact and bit 1 is then that report.
    nonisolated static func heartRateSample(_ value: Data) -> HeartRateSample? {
        guard let flags = value.first else { return nil }
        let at = value.startIndex + 1
        let bpm: Int
        if flags & 0x01 == 0 {
            guard value.count >= 2 else { return nil }
            bpm = Int(value[at])
        } else {
            guard value.count >= 3 else { return nil }
            bpm = Int(value[at]) | Int(value[at + 1]) << 8
        }
        return HeartRateSample(bpm: bpm, contact: flags & 0x04 == 0 ? nil : flags & 0x02 != 0)
    }

    /// Battery Level: one byte, percent; values above 100 are reserved.
    nonisolated static func batteryLevel(_ value: Data) -> Int? {
        guard let level = value.first, level <= 100 else { return nil }
        return Int(level)
    }

    /// The last two bytes of the address in MiBeacon service data, as the band prints them at the end of its name.
    /// Frame control (2), product (2), counter (1), then the address least significant byte first when frame-control bit 4 is set.
    nonisolated static func beaconSuffix(_ serviceData: Data) -> String? {
        guard serviceData.count >= 11, let control = serviceData.first, control & 0x10 != 0 else { return nil }
        let at = serviceData.startIndex
        return String(format: "%02X%02X", serviceData[at + 6], serviceData[at + 5])
    }

    // MARK: the list

    /// What one advert says, without CoreBluetooth types.
    struct Advert {
        /// The advertised local name, or the name the system remembers.
        var name: String?
        /// 180D is among the advertised services.
        var heartRate = false
        /// FE95 is among the advertised services or carries service data.
        var xiaomi = false
        /// FE95 service data.
        var beacon: Data?
        var connectable = true
        /// 127 when the radio gave none.
        var rssi = 127

        var isCandidate: Bool {
            connectable && (heartRate || xiaomi || name?.range(of: "xiaomi", options: [.caseInsensitive, .anchored]) != nil)
        }
    }

    /// The candidates in the order they first appeared, so a row does not move under the pointer.
    struct Roster {
        enum Change { case ignored, signal, listed }

        /// A device not heard for this long leaves the list, and its signal is dropped.
        static let expiry: TimeInterval = 15

        private enum Rank: Int { case anonymous, kind, address, named }

        private struct Entry {
            var device: Device
            var rank: Rank
            var heard: Date?
            var listed: Date
        }

        private var entries: [Entry] = []

        var devices: [Device] { entries.map(\.device) }

        func name(of id: UUID) -> String? {
            entries.first { $0.device.id == id }?.device.name
        }

        /// An advert arrived. `.listed` when a row appeared or got a better name.
        mutating func heard(_ id: UUID, _ advert: Advert, at now: Date) -> Change {
            record(id, advert, at: now, onAir: true)
        }

        /// The system holds a connection to this device, so it does not advertise and has no signal.
        mutating func connected(_ id: UUID, name: String?, at now: Date) -> Change {
            record(id, Advert(name: name), at: now, onAir: false)
        }

        /// Drops what was not heard lately and returns the dropped ids. `kept` stays whatever its age.
        mutating func prune(at now: Date, keeping kept: UUID?) -> [UUID] {
            var gone: [UUID] = []
            entries.removeAll { entry in
                guard entry.device.id != kept, now.timeIntervalSince(entry.listed) > Self.expiry else { return false }
                gone.append(entry.device.id)
                return true
            }
            for i in entries.indices where entries[i].device.rssi != nil {
                if let heard = entries[i].heard, now.timeIntervalSince(heard) <= Self.expiry { continue }
                entries[i].device.rssi = nil
            }
            return gone
        }

        /// The search stopped: the rows stay to pick from, their signal is no longer current.
        mutating func quiet() {
            for i in entries.indices {
                entries[i].device.rssi = nil
                entries[i].heard = nil
            }
        }

        mutating func reset(keeping kept: UUID?) {
            entries.removeAll { $0.device.id != kept }
            quiet()
        }

        private mutating func record(_ id: UUID, _ advert: Advert, at now: Date, onAir: Bool) -> Change {
            let rssi = onAir && advert.rssi != 127 ? advert.rssi : nil
            guard let i = entries.firstIndex(where: { $0.device.id == id }) else {
                guard !onAir || advert.isCandidate, let (rank, name) = Self.label(id, advert, above: nil) else { return .ignored }
                entries.append(Entry(device: Device(id: id, name: name, rssi: rssi), rank: rank, heard: onAir ? now : nil, listed: now))
                return .listed
            }
            entries[i].listed = now
            if onAir { entries[i].heard = now }
            if let rssi { entries[i].device.rssi = rssi }
            guard let (rank, name) = Self.label(id, advert, above: entries[i].rank) else { return .signal }
            entries[i].rank = rank
            entries[i].device.name = name
            return .listed
        }

        /// The best name this advert allows, when it beats the one the row has: a real name, else the
        /// end of the address as the band shows it, else the start of the id so two nameless rows differ.
        private static func label(_ id: UUID, _ advert: Advert, above rank: Rank?) -> (Rank, String)? {
            let floor = rank?.rawValue ?? -1
            if floor < Rank.named.rawValue, let name = advert.name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return (.named, name)
            }
            if floor < Rank.address.rawValue, let suffix = advert.beacon.flatMap(MacScanner.beaconSuffix) {
                return (.address, "Xiaomi device \(suffix)")
            }
            if floor < Rank.kind.rawValue, advert.xiaomi || advert.heartRate {
                return (.kind, "\(advert.xiaomi ? "Xiaomi device" : "Heart rate sensor") #\(id.uuidString.prefix(4))")
            }
            if floor < Rank.anonymous.rawValue {
                return (.anonymous, "Bluetooth device #\(id.uuidString.prefix(4))")
            }
            return nil
        }
    }

    // MARK: actions

    /// Searches for candidates until `stop()` or `monitor(_:)`. Starts Bluetooth (and the system's permission prompt) at first use;
    /// `scanning` is already true while Bluetooth starts.
    func scan() {
        guard !scanning else { return }
        switch radio() {
        case .ready(let central):
            beginScan(central)
        case .starting:
            wantsScan = true
            scanning = true
        case .unavailable:
            break
        }
    }

    /// Ends the search and releases the monitored device. `monitoring` turns false when the system confirms the release.
    func stop() {
        let wasBusy = scanning || queued != nil
        queued = nil
        endScan()
        if session != nil {
            release()
        } else {
            monitoring = false
            if wasBusy { status = "Stopped." }
        }
    }

    /// Connects to the device the user picked and shows its battery and heart rate. Ends the search and any other monitoring first.
    func monitor(_ id: UUID) {
        if let session, session.phase != .releasing, session.peripheral.identifier == id { return }
        endScan()
        queued = id
        monitoring = true
        if session != nil {
            release()
            return
        }
        switch radio() {
        case .ready(let central):
            connectQueued(central)
        case .starting:
            break
        case .unavailable:
            queued = nil
            monitoring = false
        }
    }

    // MARK: state

    private enum Radio {
        case ready(CBCentralManager), starting, unavailable
    }

    private enum Phase {
        case connecting, discovering, live, releasing
    }

    private enum Feed: Equatable {
        case unknown, absent, waiting, live, noContact, lost
        case refused(String)

        var usable: Bool {
            switch self {
            case .waiting, .live, .noContact, .lost: return true
            case .unknown, .absent, .refused: return false
            }
        }
    }

    private struct Session {
        let peripheral: CBPeripheral
        let name: String
        var phase = Phase.connecting
        var deadline: Date?
        var heart = Feed.unknown
        var power = Feed.unknown
        var lastBeat: Date?
        /// Why the session is being released, when it is not the user's doing.
        var closing: String?
    }

    private static let heartRateService = CBUUID(string: "180D")
    private static let heartRateMeasurement = CBUUID(string: "2A37")
    private static let batteryService = CBUUID(string: "180F")
    private static let batteryLevelValue = CBUUID(string: "2A19")
    private static let xiaomiService = CBUUID(string: "FE95")

    /// A band bound to a phone may never answer a Mac; CoreBluetooth itself waits without limit.
    private static let connectTimeout: TimeInterval = 20
    private static let discoveryTimeout: TimeInterval = 15
    /// Sensors notify about once a second; after this long the last rate is no longer shown.
    private static let staleAfter: TimeInterval = 10

    private var central: CBCentralManager?
    private var roster = Roster()
    /// CoreBluetooth connects only to a peripheral the app still holds.
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var wantsScan = false
    /// The device to connect once Bluetooth is on or the previous session is released.
    private var queued: UUID?
    private var session: Session?
    private var ticker: Task<Void, Never>?

    private func radio() -> Radio {
        guard let central else {
            central = CBCentralManager(delegate: self, queue: nil)
            status = "Starting Bluetooth…"
            return .starting
        }
        switch central.state {
        case .poweredOn:
            return .ready(central)
        case .unknown, .resetting:
            status = "Starting Bluetooth…"
            return .starting
        case .poweredOff:
            status = "Bluetooth is off. Turn it on in System Settings, then search again."
        case .unauthorized:
            status = CBCentralManager.authorization == .restricted
                ? "Bluetooth is restricted on this Mac."
                : "Freeband is not allowed to use Bluetooth. Allow it in System Settings › Privacy & Security › Bluetooth."
        case .unsupported:
            status = "This Mac has no Bluetooth Low Energy."
        @unknown default:
            status = "Bluetooth is not available."
        }
        return .unavailable
    }

    // MARK: search

    private func beginScan(_ central: CBCentralManager) {
        let kept = session?.peripheral.identifier
        wantsScan = false
        roster.reset(keeping: kept)
        peripherals = peripherals.filter { $0.key == kept }
        scanning = true
        if session == nil, queued == nil { status = "Searching for bands and heart rate sensors…" }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        listConnected(central, at: Date())
        publish()
        startTicker()
    }

    private func endScan() {
        wantsScan = false
        guard scanning else { return }
        scanning = false
        if let central, central.state == .poweredOn { central.stopScan() }
        roster.quiet()
        publish()
    }

    private func listConnected(_ central: CBCentralManager, at now: Date) {
        for peripheral in central.retrieveConnectedPeripherals(withServices: [Self.heartRateService, Self.xiaomiService]) {
            _ = roster.connected(peripheral.identifier, name: peripheral.name, at: now)
            if peripherals[peripheral.identifier] == nil { peripherals[peripheral.identifier] = peripheral }
        }
    }

    private func publish() {
        let list = roster.devices
        if list != devices { devices = list }
    }

    private func startTicker() {
        guard ticker == nil else { return }
        ticker = Task { [weak self] in
            while true {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, self.tick() else { return }
            }
        }
    }

    /// Once a second while searching or monitoring: ages the list, ends a connection that does not come, drops a stale rate.
    private func tick() -> Bool {
        let now = Date()
        if scanning, let central, central.state == .poweredOn {
            listConnected(central, at: now)
            for id in roster.prune(at: now, keeping: session?.peripheral.identifier) { peripherals[id] = nil }
            publish()
        }
        if let current = session {
            switch current.phase {
            case .connecting:
                if let deadline = current.deadline, now >= deadline {
                    release("\(current.name) did not answer within \(Int(Self.connectTimeout)) seconds. It may be out of range, busy with another device, or not accepting this Mac. If it is a Xiaomi band, turning on Settings › Workout settings › HR broadcast on the band may help; then try again.")
                }
            case .discovering:
                if let deadline = current.deadline, now >= deadline {
                    release("\(current.name) connected but did not list its services.")
                }
            case .live:
                if let last = current.lastBeat, now.timeIntervalSince(last) > Self.staleAfter, current.heart != .lost {
                    session?.heart = .lost
                    heartRate = nil
                    settle()
                }
            case .releasing:
                break
            }
        }
        if scanning || session != nil { return true }
        ticker = nil
        return false
    }

    // MARK: session

    private func connectQueued(_ central: CBCentralManager) {
        guard let id = queued else { return }
        queued = nil
        guard let peripheral = peripherals[id] ?? central.retrievePeripherals(withIdentifiers: [id]).first else {
            monitoring = false
            status = "That device is no longer known to this Mac. Search again."
            return
        }
        peripherals[id] = peripheral
        let name = roster.name(of: id) ?? peripheral.name ?? "the device"
        peripheral.delegate = self
        session = Session(peripheral: peripheral, name: name, deadline: Date().addingTimeInterval(Self.connectTimeout))
        monitoring = true
        heartRate = nil
        battery = nil
        status = "Connecting to \(name)…"
        central.connect(peripheral, options: nil)
        startTicker()
    }

    /// Gives the device back: unsubscribes, cancels the connection (also a pending one) and waits for the system to confirm.
    private func release(_ reason: String? = nil) {
        guard var current = session, current.phase != .releasing else { return }
        current.phase = .releasing
        current.deadline = nil
        current.closing = reason
        session = current
        heartRate = nil
        battery = nil
        status = reason ?? "Releasing \(current.name)…"
        guard let central, central.state == .poweredOn else {
            ended(reason ?? "Released \(current.name).")
            return
        }
        let peripheral = current.peripheral
        if peripheral.state == .connected {
            for service in peripheral.services ?? [] {
                for characteristic in service.characteristics ?? [] where characteristic.isNotifying {
                    peripheral.setNotifyValue(false, for: characteristic)
                }
            }
        }
        central.cancelPeripheralConnection(peripheral)
    }

    /// The system no longer holds the connection for this app.
    private func ended(_ text: String) {
        session?.peripheral.delegate = nil
        session = nil
        heartRate = nil
        battery = nil
        status = text
        if queued != nil, let central, central.state == .poweredOn {
            connectQueued(central)
        } else {
            monitoring = queued != nil
        }
    }

    /// Says what the device really offers, and releases it when that is nothing.
    private func settle() {
        guard let current = session, current.phase == .discovering || current.phase == .live else { return }
        if current.heart == .unknown || current.power == .unknown { return }
        var text: String
        switch current.heart {
        case .unknown, .waiting:
            text = "Connected to \(current.name), no heart rate yet. On a Xiaomi band, turn on Settings › Workout settings › HR broadcast or start a workout."
        case .live:
            text = "Live heart rate from \(current.name)."
        case .noContact:
            text = "\(current.name) reports no skin contact."
        case .lost:
            text = "\(current.name) stopped sending heart rate."
        case .absent:
            text = "\(current.name) has no standard heart rate service."
        case .refused(let why):
            text = "\(current.name) refused heart rate notifications: \(why)"
        }
        switch current.power {
        case .absent:
            text += " It has no standard battery service."
        case .refused(let why):
            text += " Its battery level could not be read: \(why)"
        case .unknown, .waiting, .live, .noContact, .lost:
            break
        }
        guard current.heart.usable || current.power.usable else {
            release(text)
            return
        }
        session?.phase = .live
        session?.deadline = nil
        status = text
    }

    /// The session these callbacks belong to, while it still reads from the device.
    private func reading(_ peripheral: CBPeripheral) -> Session? {
        guard let current = session, current.peripheral === peripheral,
              current.phase == .discovering || current.phase == .live else { return nil }
        return current
    }
}

// MARK: - CoreBluetooth

// The central is created with `queue: nil`, so every callback arrives on the main queue.
extension MacScanner: @preconcurrency CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if case .ready(let central) = radio() {
            if wantsScan {
                beginScan(central)
            } else if session == nil, queued == nil {
                status = "Bluetooth is on."
            }
            if session == nil { connectQueued(central) }
            return
        }
        let text = status
        let restarting = central.state == .unknown || central.state == .resetting
        let search = restarting && (scanning || wantsScan)
        if !restarting { queued = nil }
        scanning = search
        wantsScan = search
        roster.reset(keeping: nil)
        peripherals.removeAll()
        publish()
        if let current = session {
            ended(restarting ? "Bluetooth restarted and the connection to \(current.name) closed." : text)
        } else {
            monitoring = queued != nil
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard scanning else { return }
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID]
        let overflow = advertisementData[CBAdvertisementDataOverflowServiceUUIDsKey] as? [CBUUID]
        let beacon = (advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[Self.xiaomiService]
        func lists(_ uuid: CBUUID) -> Bool {
            services?.contains(uuid) == true || overflow?.contains(uuid) == true
        }
        let advert = Advert(
            name: advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name,
            heartRate: lists(Self.heartRateService),
            xiaomi: beacon != nil || lists(Self.xiaomiService),
            beacon: beacon,
            connectable: (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue ?? true,
            rssi: RSSI.intValue)
        guard roster.heard(peripheral.identifier, advert, at: Date()) == .listed else { return }
        peripherals[peripheral.identifier] = peripheral
        publish()
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard let current = session, current.peripheral === peripheral, current.phase == .connecting else { return }
        session?.phase = .discovering
        session?.deadline = Date().addingTimeInterval(Self.discoveryTimeout)
        status = "Connected to \(current.name). Reading its sensors…"
        peripheral.discoverServices([Self.heartRateService, Self.batteryService])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard let current = session, current.peripheral === peripheral else { return }
        ended(current.closing ?? "Could not connect to \(current.name)\(error.map { ": \($0.localizedDescription)" } ?? ".")")
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard let current = session, current.peripheral === peripheral else { return }
        if current.phase == .releasing {
            ended(current.closing ?? "Released \(current.name).")
        } else {
            ended("\(current.name) disconnected\(error.map { ": \($0.localizedDescription)" } ?? ".")")
        }
    }
}

extension MacScanner: @preconcurrency CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let current = reading(peripheral), current.phase == .discovering else { return }
        if let error {
            release("\(current.name) did not list its services: \(error.localizedDescription)")
            return
        }
        let services = peripheral.services ?? []
        if let service = services.first(where: { $0.uuid == Self.heartRateService }) {
            peripheral.discoverCharacteristics([Self.heartRateMeasurement], for: service)
        } else {
            session?.heart = .absent
        }
        if let service = services.first(where: { $0.uuid == Self.batteryService }) {
            peripheral.discoverCharacteristics([Self.batteryLevelValue], for: service)
        } else {
            session?.power = .absent
        }
        settle()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard reading(peripheral)?.phase == .discovering else { return }
        let missing = error.map { Feed.refused($0.localizedDescription) } ?? .absent
        if service.uuid == Self.heartRateService {
            if let measurement = service.characteristics?.first(where: { $0.uuid == Self.heartRateMeasurement }),
               !measurement.properties.isDisjoint(with: [.notify, .indicate]) {
                session?.heart = .waiting
                peripheral.setNotifyValue(true, for: measurement)
            } else {
                session?.heart = missing
            }
        } else if service.uuid == Self.batteryService {
            let level = service.characteristics?.first { $0.uuid == Self.batteryLevelValue }
            let offered = level?.properties.intersection([.read, .notify]) ?? []
            if let level, !offered.isEmpty {
                session?.power = .waiting
                if offered.contains(.read) { peripheral.readValue(for: level) }
                if offered.contains(.notify) { peripheral.setNotifyValue(true, for: level) }
            } else {
                session?.power = missing
            }
        }
        settle()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard reading(peripheral) != nil, let error else { return }
        if characteristic.uuid == Self.heartRateMeasurement {
            session?.heart = .refused(error.localizedDescription)
            heartRate = nil
        } else if characteristic.uuid == Self.batteryLevelValue, !characteristic.properties.contains(.read) {
            session?.power = .refused(error.localizedDescription)
        } else {
            return
        }
        settle()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let current = reading(peripheral) else { return }
        if characteristic.uuid == Self.heartRateMeasurement {
            guard error == nil, let sample = characteristic.value.flatMap(Self.heartRateSample) else { return }
            session?.lastBeat = Date()
            session?.heart = sample.reading != nil ? .live : sample.contact == false ? .noContact : .waiting
            if heartRate != sample.reading { heartRate = sample.reading }
        } else if characteristic.uuid == Self.batteryLevelValue {
            if let error {
                guard battery == nil else { return }
                session?.power = .refused(error.localizedDescription)
            } else if let level = characteristic.value.flatMap(Self.batteryLevel) {
                session?.power = .live
                if battery != level { battery = level }
            } else {
                session?.power = .refused("the device sent a level outside 0 to 100.")
                battery = nil
            }
        } else {
            return
        }
        if session?.heart != current.heart || session?.power != current.power { settle() }
    }
}
