import Combine
import CoreBluetooth
import Foundation

/// The state of the Mac app: the bands the user picked, their keys, and the one Bluetooth user
/// at a time. The scanner (standard battery and heart rate) and a `BandLink` session never hold
/// a band together: a session starts only after the scanner released its connection, and the
/// scanner is not used while a session runs. Nothing here uses Bluetooth until the user asks:
/// the scanner makes its central at the first search, and the link is made at the first session.
@MainActor
final class MacAppModel: ObservableObject {
    enum Pane: String, CaseIterable, Identifiable {
        case overview, key, controls, history, diagnostics

        var id: String { rawValue }

        var title: String {
            switch self {
            case .overview: return "Overview"
            case .key: return "Key & pairing"
            case .controls: return "Controls"
            case .history: return "History"
            case .diagnostics: return "Diagnostics"
            }
        }
    }

    /// A band the user picked, kept on this Mac by its CoreBluetooth identifier.
    struct SavedBand: Codable, Identifiable, Equatable {
        let id: UUID
        var label: String
        /// The user typed the label, so the band's own name does not replace it.
        var renamed: Bool
        var model: String?
        var firmware: String?
    }

    enum KeyState: Equatable {
        case missing
        case stored(keys: Int, localPairing: Bool)
        case unreadable(String)
    }

    /// A key the user gave that no login has confirmed yet. It lives in memory only.
    struct Candidate: Equatable {
        let record: MacCredentials.Record
        let source: String
    }

    struct Running: Equatable {
        let token: Int
        let band: UUID
        let action: MacAction
        /// The credentials this session logs in with; nil for a probe or a pairing.
        let record: MacCredentials.Record?
        let fromCandidate: Bool
        /// The scanner still holds its connection; the link has not been asked yet.
        var releasing = true
        var loggedIn = false
        /// The one setting a write session wrote; its row shows only what the band returns after the write.
        var writtenSetting: MiMonitoring.Setting?
        var facts = MacSessionFacts()
    }

    struct Ended: Equatable {
        let action: MacAction
        let outcome: BandLink.Outcome
        let at: Date
        let loggedIn: Bool
        let verdict: MacVerdict
    }

    struct Notice: Identifiable, Equatable {
        let id: Int
        let band: UUID?
        let text: String
    }

    /// What the last session of this run read from a band.
    struct Readout {
        var battery: Int?
        var charging: Bool?
        var stats: MiAuth.LiveStats?
        var files: (done: Int, total: Int)?
    }

    private enum Keys {
        static let bands = "bands"
        static let selection = "selection"
        static let pane = "pane"
        static let userID = "identity.user"
        static let appDeviceID = "identity.appDevice"
    }

    let scanner = MacScanner()
    let history: MacHistory?
    /// Why the history store did not open; nil when it did.
    let historyFailure: String?
    /// Made at the first session: its init starts Bluetooth.
    private(set) var link: BandLink?

    @Published private(set) var bands: [SavedBand]
    @Published private(set) var selection: UUID?
    @Published var pane: Pane {
        didSet { defaults.set(pane.rawValue, forKey: Keys.pane) }
    }
    @Published private(set) var running: Running?
    @Published private(set) var setup: XiaomiSetup?
    /// The last session with a key, per band.
    @Published private(set) var sessions: [UUID: Ended] = [:]
    /// The last probe or pairing, per band.
    @Published private(set) var pairings: [UUID: Ended] = [:]
    @Published private(set) var keyStates: [UUID: KeyState] = [:]
    @Published private(set) var candidates: [UUID: Candidate] = [:]
    /// Keys the band confirmed that the Keychain did not take. They are used from memory and
    /// can be saved again, so a confirmed pairing is not lost with a failed save.
    @Published private(set) var unsaved: [UUID: MacCredentials.Record] = [:]
    /// Health monitoring settings as the band returned them in this run.
    @Published private(set) var settings: [UUID: [MiMonitoring.Setting: Data]] = [:]
    @Published private(set) var notices: [Notice] = []
    /// The band whose standard sensors were last asked for; the scanner's status is about it.
    @Published private(set) var standardBand: UUID?

    private let defaults: UserDefaults
    private var subscriptions: Set<AnyCancellable> = []
    private var token = 0
    private var noticeSerial = 0
    private var bluetoothUsed = false
    private var notificationID = UInt32(Date().timeIntervalSince1970) % 100_000

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = Self.decode(defaults.string(forKey: Keys.bands))
        bands = saved
        pane = defaults.string(forKey: Keys.pane).flatMap(Pane.init) ?? .overview
        let restored = defaults.string(forKey: Keys.selection).flatMap(UUID.init)
        selection = saved.contains { $0.id == restored } ? restored : nil
        do {
            history = try MacHistory()
            historyFailure = nil
        } catch {
            history = nil
            historyFailure = MacHistory.describe(error)
        }
        // The window needs sensor availability, not each new reading.
        scanner.$scanning.combineLatest(scanner.$monitoring, scanner.$devices, scanner.$status)
            .dropFirst().sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        for reading in [scanner.$heartRate, scanner.$battery] {
            reading.map { $0 != nil }.removeDuplicates().dropFirst()
                .sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        }
        history?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        if let selection { refreshKeyState(selection) }
    }

    // MARK: bands

    var selectedBand: SavedBand? {
        bands.first { $0.id == selection }
    }

    /// Devices the search lists that are not saved yet.
    var nearby: [MacScanner.Device] {
        scanner.devices.filter { device in !bands.contains { $0.id == device.id } }
    }

    /// Selecting a device from the search saves it on this Mac. It connects to nothing.
    func select(_ id: UUID?) {
        guard setup == nil, id != selection else { return }
        if let id, !bands.contains(where: { $0.id == id }) {
            guard let device = scanner.devices.first(where: { $0.id == id }) else { return }
            bands.append(SavedBand(id: id, label: device.name, renamed: false, model: nil, firmware: nil))
            saveBands()
        }
        if standardBand != id {
            if scanner.monitoring { scanner.stop() }
            standardBand = nil
        }
        selection = id
        defaults.set(id?.uuidString, forKey: Keys.selection)
        if let id { refreshKeyState(id) }
    }

    func rename(_ id: UUID, to label: String) {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, let index = bands.firstIndex(where: { $0.id == id }) else { return }
        bands[index].label = label
        bands[index].renamed = true
        saveBands()
    }

    /// Takes the band off this Mac's list and removes its key from the Keychain. The stored
    /// history stays on disk, and nothing is sent to the band.
    func removeBand(_ id: UUID) {
        guard setup == nil, running?.band != id else { return }
        do {
            try MacCredentials.remove(id)
        } catch {
            note(id, "The key could not be removed from the Keychain, so the band stays in the list: \(MacHistory.describe(error))")
            return
        }
        if standardBand == id {
            scanner.stop()
            standardBand = nil
        }
        bands.removeAll { $0.id == id }
        saveBands()
        candidates[id] = nil
        unsaved[id] = nil
        keyStates[id] = nil
        sessions[id] = nil
        pairings[id] = nil
        settings[id] = nil
        notices.removeAll { $0.band == id }
        if selection == id { select(nil) }
    }

    private func saveBands() {
        guard let data = try? JSONEncoder().encode(bands) else { return }
        defaults.set(String(decoding: data, as: UTF8.self), forKey: Keys.bands)
    }

    private static func decode(_ json: String?) -> [SavedBand] {
        guard let json, let bands = try? JSONDecoder().decode([SavedBand].self, from: Data(json.utf8)) else { return [] }
        return bands
    }

    // MARK: search and standard sensors

    /// A session is being prepared or runs: the scanner is not used meanwhile.
    var sessionBusy: Bool { running != nil || setup != nil }

    func search() {
        guard !sessionBusy, !scanner.monitoring else { return }
        standardBand = nil
        bluetoothUsed = true
        scanner.scan()
    }

    func stopSearch() {
        guard !scanner.monitoring else { return }
        scanner.stop()
    }

    /// Battery and heart rate through the standard services, without the band's key.
    func readSensors(_ id: UUID) {
        guard !sessionBusy else { return }
        standardBand = id
        bluetoothUsed = true
        scanner.monitor(id)
    }

    func stopSensors() {
        scanner.stop()
    }

    /// The scanner is connecting to this band or reading it.
    func sensorsActive(_ id: UUID) -> Bool {
        scanner.monitoring && standardBand == id
    }

    // MARK: keys

    func refreshKeyState(_ id: UUID) {
        do {
            if let record = try MacCredentials.load(id) {
                keyStates[id] = .stored(keys: record.keys.count, localPairing: record.appDeviceID != nil)
            } else {
                keyStates[id] = .missing
            }
        } catch {
            keyStates[id] = .unreadable(MacHistory.describe(error))
        }
    }

    /// A session with a key can start: one is stored, or a confirmed one waits in memory.
    func hasKey(_ id: UUID) -> Bool {
        if unsaved[id] != nil { return true }
        if case .stored = keyStates[id] { return true }
        return false
    }

    private func credentials(_ id: UUID) throws -> MacCredentials.Record? {
        try unsaved[id] ?? MacCredentials.load(id)
    }

    /// A key the user typed. It is checked for its form only; the band says whether it is right.
    func useTypedKey(_ text: String, for id: UUID) throws {
        candidates[id] = Candidate(record: try MacCredentials.manual(text), source: "typed")
    }

    /// The keys of the one band the user chose from a Mi Fitness folder.
    func useImportedKeys(_ group: [BandKey], for id: UUID) throws {
        candidates[id] = Candidate(record: try MacCredentials.imported(group), source: "Mi Fitness folder")
    }

    func discardCandidate(_ id: UUID) {
        candidates[id] = nil
    }

    /// Stores a key that no login confirmed. Only while nothing is stored for the band, so a key
    /// that works is never replaced by one that was not tried.
    func saveCandidateUnverified(_ id: UUID) {
        guard let candidate = candidates[id], keyStates[id] == .missing, unsaved[id] == nil else { return }
        do {
            try MacCredentials.save(candidate.record, for: id)
            candidates[id] = nil
        } catch {
            note(id, "The key could not be saved in the Keychain: \(MacHistory.describe(error))")
        }
        refreshKeyState(id)
    }

    /// Tries again to put a confirmed key into the Keychain.
    func persist(_ id: UUID) {
        guard let record = unsaved[id] else { return }
        do {
            try MacCredentials.save(record, for: id)
            unsaved[id] = nil
        } catch {
            note(id, "The key could not be saved in the Keychain: \(MacHistory.describe(error)) It is kept in memory until Freeband quits. Save it again before you quit.")
        }
        refreshKeyState(id)
    }

    var hasUnsavedKeys: Bool { !unsaved.isEmpty }

    /// Brings the band whose confirmed key is not saved, and the way to save it, on screen.
    func showUnsavedKey() {
        guard let id = unsaved.keys.first else { return }
        select(id)
        pane = .key
    }

    /// Removes the key from this Mac. Nothing is sent to the band: its pairing stays as it is.
    func forgetKey(_ id: UUID) {
        guard running?.band != id else { return }
        do {
            try MacCredentials.remove(id)
            unsaved[id] = nil
            candidates[id] = nil
            settings[id] = nil
        } catch {
            note(id, "The key could not be removed from the Keychain: \(MacHistory.describe(error))")
        }
        refreshKeyState(id)
    }

    private func keep(_ record: MacCredentials.Record, for id: UUID) {
        unsaved[id] = record
        persist(id)
    }

    func presentSetup(_ band: SavedBand) {
        guard !sessionBusy, selection == band.id else { return }
        setup = XiaomiSetup(label: band.label, operation: .pair(band.id, expectedAddress: nil))
    }

    func closeSetup() {
        setup?.stop()
        setup = nil
    }

    func setupLink(for owner: XiaomiSetup) async throws -> BandLink {
        guard setup === owner, running == nil else { throw CancellationError() }
        standardBand = nil
        scanner.stop()
        guard await scannerReleased() else { throw BandLink.LinkError.channelUnavailable }
        try Task.checkCancellation()
        guard setup === owner else { throw CancellationError() }
        bluetoothUsed = true
        return makeLink()
    }

    func receiveXiaomiKey(_ key: Data, for id: UUID, confirmed: Bool) -> String {
        let record = MacCredentials.Record(keys: [key], appDeviceID: nil)
        pairings[id] = nil
        if confirmed {
            do {
                let previous = try credentials(id)
                let earlier = (previous?.keys ?? []).filter { $0 != key }
                return storeXiaomiKey(MacCredentials.Record(keys: [key] + earlier, appDeviceID: nil), for: id)
            } catch {
                candidates[id] = Candidate(record: record, source: "Xiaomi account")
                return "The band confirmed pairing but Keychain could not read the previous entry. The new key is in memory. Verify with the band before quitting."
            }
        }
        candidates[id] = Candidate(record: record, source: "Xiaomi account")
        return "Key retrieved, not yet saved. Close this sheet and choose Verify with the band. No stored key has changed."
    }

    private func storeXiaomiKey(_ record: MacCredentials.Record, for id: UUID) -> String {
        candidates[id] = nil
        keep(record, for: id)
        return unsaved[id] == nil
            ? "The band confirmed pairing. Its key is in Keychain. Close this sheet and run Overview › Check, then Sync. Internet is no longer needed."
            : "The band confirmed pairing but the key is in memory only. Close this sheet and choose Save again before quitting."
    }

    // MARK: sessions

    /// Asks the band how it would pair. Needs no key and writes only the first step of a pairing.
    func probe(_ id: UUID) {
        begin(.probe, on: id) { $0.startMac(id, keys: [], appDeviceID: nil, purpose: .bindProbe) }
    }

    /// A local pairing to the end, when the user asked for it. `code`: what the band shows, if it shows a code.
    func pair(_ id: UUID, code: String) {
        let identity = identity()
        let config = MiBind.Config(userID: identity.user, appDeviceID: identity.appDevice, deviceName: "Freeband",
                                   dynamicCode: code.trimmingCharacters(in: .whitespacesAndNewlines))
        begin(.pair, on: id) { $0.pairMac(id, config: config) }
    }

    func check(_ id: UUID) { session(.check, on: id, purpose: .check) }
    func live(_ id: UUID) { session(.live, on: id, purpose: .live) }

    func sync(_ id: UUID) {
        guard history != nil else {
            note(id, "The history store did not open, so a sync has nowhere to keep the band's files.")
            return
        }
        session(.sync, on: id, purpose: .sync)
    }

    /// A check with the key that waits in memory. The key is stored only when the band accepts the login.
    func verifyCandidate(_ id: UUID) {
        guard let candidate = candidates[id] else { return }
        let record = candidate.record
        begin(.verifyKey, on: id, record: record, fromCandidate: true) {
            $0.startMac(id, keys: record.keys, appDeviceID: record.appDeviceID, purpose: .check)
        }
    }

    func setClock(_ id: UUID) {
        session(.setClock, on: id, purpose: .send([MiAuth.clockCommand(is24Hour: MiAuth.phoneUses24Hour)]))
    }

    func findBand(_ id: UUID, start: Bool) {
        session(.findBand(start: start), on: id, purpose: .send([MiAuth.findBandCommand(start: start)]))
    }

    func notify(_ id: UUID, title: String, body: String) {
        notificationID &+= 1
        let command = MiAuth.notificationCommand(id: notificationID, appName: "Freeband", title: title, body: body)
        session(.notify, on: id, purpose: .send([command]))
    }

    func apply(_ face: WatchFaceInstall, to id: UUID) {
        guard selection == id, let design = face.builtIn else { return }
        session(.watchFace(design), on: id, purpose: .watchFace(face))
    }

    func checkQuickApps(_ id: UUID) {
        session(.checkQuickApps, on: id, purpose: .inventory(.checkQuickApps))
    }

    func readSettings(_ id: UUID) {
        session(.readSettings, on: id, purpose: .send(MiMonitoring.Setting.allCases.map(MiMonitoring.get)))
    }

    /// Writes one setting and reads it back, so the row shows the band's own answer.
    func write(_ setting: MiMonitoring.Setting, _ body: Data?, on id: UUID) {
        guard let body else { return }
        session(.writeSetting, on: id, purpose: .send([MiMonitoring.set(setting, body), MiMonitoring.get(setting)]), writing: setting)
    }

    /// Ends what runs: a session that waits for the scanner is dropped, a running one is stopped.
    func stop() {
        if let setup { setup.stop(); return }
        guard var current = running else { return }
        if current.releasing {
            running = nil
            return
        }
        current.facts.stopped = true
        running = current
        link?.stop()
    }

    /// At quit: lets go of every connection.
    func shutdown() {
        closeSetup()
        scanner.stop()
        link?.stop()
    }

    private func session(_ action: MacAction, on id: UUID, purpose: BandLink.Purpose, writing: MiMonitoring.Setting? = nil) {
        let record: MacCredentials.Record
        do {
            guard let found = try credentials(id) else {
                note(id, "There is no key for this band on this Mac. Add its key or pair the band first.")
                refreshKeyState(id)
                return
            }
            record = found
        } catch {
            note(id, "The key for this band could not be read: \(MacHistory.describe(error))")
            refreshKeyState(id)
            return
        }
        begin(action, on: id, record: record, writing: writing) {
            $0.startMac(id, keys: record.keys, appDeviceID: record.appDeviceID, purpose: purpose)
        }
    }

    /// Releases the scanner, waits until the system confirmed that, then lets `job` start the link.
    private func begin(_ action: MacAction, on id: UUID, record: MacCredentials.Record? = nil, fromCandidate: Bool = false,
                       writing: MiMonitoring.Setting? = nil, job: @escaping (BandLink) -> Void) {
        guard !sessionBusy else { return }
        token += 1
        var started = Running(token: token, band: id, action: action, record: record, fromCandidate: fromCandidate)
        started.writtenSetting = writing
        started.facts.historyOpen = history != nil
        let current = started
        running = current
        if action.isPairing { pairings[id] = nil } else { sessions[id] = nil }
        standardBand = nil
        bluetoothUsed = true
        scanner.stop()
        Task { [weak self] in
            guard let self else { return }
            let released = await self.scannerReleased()
            guard self.running?.token == current.token else { return }
            guard released else {
                self.running = nil
                self.note(id, "The standard sensor connection was not released in time, so no session was started. Try again.")
                return
            }
            let link = self.makeLink()
            guard !link.phase.isBusy else {
                self.running = nil
                self.note(id, "An earlier session is still closing. Try again in a moment.")
                return
            }
            self.running?.releasing = false
            job(link)
            // The link drops a request it cannot take without a callback.
            if self.running?.token == current.token, !link.phase.isBusy {
                self.running = nil
                self.note(id, "The session did not start. Try again.")
            }
        }
    }

    private func scannerReleased() async -> Bool {
        if !scanner.monitoring { return true }
        let scanner = scanner
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { @MainActor in
                for await monitoring in scanner.$monitoring.values where !monitoring { return true }
                return false
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    private func makeLink() -> BandLink {
        if let link { return link }
        let made = BandLink()
        made.onIdentified = { [weak self] id, keyIndex, name in self?.identified(id, keyIndex, name) }
        made.onSample = { [weak self] id, draft in self?.sample(id, draft) }
        made.onActivityFile = { [weak self] id, file, data in self?.file(id, file, data) }
        made.storedActivityFile = { [weak self] id, hex in self?.history?.fetchedAt(id, fileID: hex) }
        made.onDeviceInfo = { [weak self] id, info in self?.deviceInfo(id, info) }
        made.onMonitoring = { [weak self] id, setting, body in self?.returned(id, setting, body) }
        made.onMacBound = { [weak self] id, bound in self?.bound(id, bound) }
        made.onFinish = { [weak self] id, outcome in self?.finished(id, outcome) }
        made.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        link = made
        return made
    }

    // MARK: link callbacks

    /// The band confirmed a login. Only now is a key that waited in memory stored.
    private func identified(_ id: UUID, _ keyIndex: Int, _ name: String?) {
        guard var current = running, current.band == id, let record = current.record else { return }
        let first = !current.loggedIn
        current.loggedIn = true
        running = current
        if first {
            // From here the band answers afresh: a setting it does not return again must not stay on screen.
            if current.action == .readSettings {
                settings[id] = nil
            } else if let written = current.writtenSetting {
                settings[id]?[written] = nil
            }
            let confirmed = MacAppLogic.confirmed(record, keyIndex: keyIndex)
            if current.fromCandidate {
                candidates[id] = nil
                keep(confirmed, for: id)
            } else if unsaved[id] != nil {
                unsaved[id] = confirmed
            } else if confirmed != record {
                do {
                    try MacCredentials.save(confirmed, for: id)
                } catch {
                    note(id, "The order of the keys could not be saved: \(MacHistory.describe(error))")
                }
            }
        }
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
           let index = bands.firstIndex(where: { $0.id == id }), !bands[index].renamed, bands[index].label != name {
            bands[index].label = name
            saveBands()
        }
    }

    /// The band confirmed a pairing. The key is taken whatever else is going on: it cannot be made again.
    private func bound(_ id: UUID, _ result: MiBind.Bound) {
        let earlier = unsaved[id] ?? (try? MacCredentials.load(id)) ?? nil
        candidates[id] = nil
        keep(MacAppLogic.bound(result, replacing: earlier), for: id)
    }

    private func sample(_ id: UUID, _ draft: SampleDraft) {
        guard running?.band == id else { return }
        if draft.kind == "battery" { running?.facts.battery = true } else { running?.facts.stats = true }
        guard let history else { return }
        do {
            try history.store(id, sample: draft)
            running?.facts.readingsStored += 1
        } catch {
            running?.facts.storeFailures += 1
            note(id, "A reading could not be stored in the history: \(MacHistory.describe(error))")
        }
    }

    private func file(_ id: UUID, _ file: ActivityFileID, _ data: Data) {
        guard running?.band == id else { return }
        guard let history else {
            running?.facts.storeFailures += 1
            return
        }
        do {
            try history.store(id, file: file, data: data)
            running?.facts.filesStored += 1
        } catch {
            running?.facts.storeFailures += 1
            note(id, "A file from the band could not be stored: \(MacHistory.describe(error)) It stays on the band and comes with the next sync.")
        }
    }

    private func returned(_ id: UUID, _ setting: MiMonitoring.Setting, _ body: Data) {
        guard running?.band == id else { return }
        settings[id, default: [:]][setting] = body
        running?.facts.settingsReturned += 1
    }

    private func deviceInfo(_ id: UUID, _ info: MiAuth.DeviceInfo) {
        guard running?.band == id, let index = bands.firstIndex(where: { $0.id == id }) else { return }
        if !info.model.isEmpty { bands[index].model = info.model }
        if !info.firmware.isEmpty { bands[index].firmware = info.firmware }
        saveBands()
    }

    private func finished(_ id: UUID, _ outcome: BandLink.Outcome) {
        guard let current = running, current.band == id, !current.releasing else { return }
        running = nil
        var facts = current.facts
        if current.action.isPairing { facts.status = link?.macPairingStatus ?? "" }
        if current.action == .checkQuickApps { facts.quickAppSummary = link?.inventory?.quickAppSummary }
        if current.loggedIn, current.action.catalog == nil, let history {
            do {
                try history.finish(id)
            } catch {
                facts.storeFailures += 1
                note(id, "The history could not be saved: \(MacHistory.describe(error))")
            }
        }
        let verdict = MacAppLogic.verdict(current.action, outcome, facts)
        let ended = Ended(action: current.action, outcome: outcome, at: Date(), loggedIn: current.loggedIn, verdict: verdict)
        if current.action.isPairing { pairings[id] = ended } else { sessions[id] = ended }
    }

    // MARK: what the views show

    /// What the running session of this band is doing; nil when none runs.
    func progress(for id: UUID) -> String? {
        guard let current = running, current.band == id else { return nil }
        if current.releasing { return "Releasing the Bluetooth sensor connection…" }
        if current.action.isPairing {
            let status = link?.macPairingStatus ?? ""
            return status.isEmpty ? "Connecting to the band…" : status
        }
        if current.action.catalog != nil, let progress = link?.faceProgress { return progress.status }
        switch link?.phase {
        case .searching: return "Looking for the band…"
        case .connecting: return "Connecting…"
        case .authenticating: return "Logging in…"
        case .reading: return current.action == .sync ? "Logged in. Reading the band's files…" : "Logged in. Reading…"
        case .live: return "Logged in. Live readings…"
        default: return "Finishing…"
        }
    }

    /// Values a session of this run read from this band; nil when the link has none for it.
    func readout(for id: UUID) -> Readout? {
        guard let link, link.bandID == id, running?.band == id ? running?.loggedIn == true : sessions[id]?.loggedIn == true else {
            return nil
        }
        return Readout(battery: link.battery, charging: link.deviceState?.charging, stats: link.stats, files: link.fileProgress)
    }

    func dismiss(_ notice: Notice) {
        notices.removeAll { $0.id == notice.id }
    }

    private func note(_ band: UUID?, _ text: String) {
        guard !notices.contains(where: { $0.band == band && $0.text == text }) else { return }
        noticeSerial += 1
        notices.append(Notice(id: noticeSerial, band: band, text: text))
        if notices.count > 5 { notices.removeFirst() }
    }

    /// One user id and one app device id for this Mac, made at the first pairing. The band gets
    /// them in a pairing and the app device id again at every login (docs/BIND.md sections 2 and 6).
    private func identity() -> (user: String, appDevice: String) {
        func stable(_ key: String) -> String {
            if let stored = defaults.string(forKey: key), (1...64).contains(stored.utf8.count) { return stored }
            let made = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
            defaults.set(made, forKey: key)
            return made
        }
        return (stable(Keys.userID), stable(Keys.appDeviceID))
    }

    // MARK: diagnostics

    /// The state of the app for one band in words. It has no identifier, no name, no key, no
    /// packet and no log line: only counts, codes and the model and firmware every unit shares.
    func diagnostics(for id: UUID) -> [String] {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let system = ProcessInfo.processInfo.operatingSystemVersion
        var lines = ["Freeband for Mac \(version) (\(build)), macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"]

        if let link {
            lines.append("Bluetooth: \(Self.name(link.bluetooth))")
        } else {
            lines.append(bluetoothUsed ? "Bluetooth: used for search or standard sensors only" : "Bluetooth: not used in this run")
        }
        lines.append("Search: \(scanner.scanning ? "running" : "off"), \(scanner.devices.count) device(s) listed")
        lines.append("Standard sensors: " + (sensorsActive(id)
            ? "active (heart rate \(scanner.heartRate == nil ? "none" : "received"), battery \(scanner.battery == nil ? "none" : "received"))"
            : "off"))

        let band = bands.first { $0.id == id }
        lines.append("Band: model \(band?.model ?? "not read"), firmware \(band?.firmware ?? "not read")")

        switch keyStates[id] {
        case .stored(let keys, let localPairing):
            lines.append("Key: stored, \(keys) candidate(s), \(localPairing ? "from a local pairing" : "no app device id")")
        case .unreadable: lines.append("Key: the Keychain entry cannot be read")
        case .missing, nil: lines.append("Key: none stored")
        }
        if unsaved[id] != nil { lines.append("Key: a confirmed key is in memory only (the Keychain did not take it)") }
        if candidates[id] != nil { lines.append("Key: an unverified key waits in memory") }

        if let current = running, current.band == id {
            lines.append("Session: \(current.action.label) running, \(current.releasing ? "waiting for the scanner" : current.loggedIn ? "logged in" : "not logged in")")
        } else {
            lines.append("Session: none running")
        }
        for (title, ended) in [("Last session", sessions[id]), ("Last probe or pairing", pairings[id])] {
            guard let ended else { continue }
            lines.append("\(title): \(ended.action.label), \(ended.outcome.label), \(ended.at.formatted(date: .abbreviated, time: .standard))")
            if ended.action.isPairing { lines.append("  \(ended.verdict.detail)") }
        }

        if let history {
            let snapshot = history.snapshot(id)
            lines.append("History: \(snapshot.fileCount) file(s), \(snapshot.days.count) day(s), \(snapshot.problems.count) file(s) not read in full"
                + (snapshot.loadError == nil ? "" : ", the store could not be read")
                + (history.lastError == nil ? "" : ", a store error is shown in History"))
        } else {
            lines.append("History: the store did not open")
        }
        return lines
    }

    private static func name(_ state: CBManagerState) -> String {
        switch state {
        case .poweredOn: return "on"
        case .poweredOff: return "off"
        case .unauthorized: return "not allowed for Freeband"
        case .unsupported: return "not supported"
        case .resetting: return "resetting"
        default: return "starting"
        }
    }
}
