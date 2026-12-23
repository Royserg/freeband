import CoreBluetooth
import Foundation

/// What a session needs to find and unlock one band.
struct BandTarget {
    let id: UUID
    let name: String
    let mac: String?
    let macSuffix: String?
    /// Candidate auth keys, tried in order until the band's HMAC matches.
    let keys: [Data]
    var appDeviceID: String? = nil
    var pairedPeripheral: UUID? = nil
    var selectedPeripheral: UUID? = nil

    func hasSamePairing(as other: BandTarget) -> Bool {
        id == other.id && selectedPeripheral == nil && other.selectedPeripheral == nil &&
            pairedPeripheral == other.pairedPeripheral && appDeviceID == other.appDeviceID && keys == other.keys
    }
}

/// The diagnostics log. Only the screen that shows it watches it.
final class BandLog: ObservableObject {
    @Published private(set) var lines: [String] = []

    fileprivate func append(_ line: String, limit: Int) {
        lines.append(line)
        if lines.count > limit { lines.removeFirst(lines.count - limit) }
    }
}

/// One BLE session with a band at a time: find it (iOS connection or advertisement), open an
/// SPP v2 session on FE95/005E/005F (or, on older bands, the V1 channel 0051/0052/0053),
/// authenticate as an iOS companion, read battery and live stats, then always hand the channel
/// back (unsubscribe, release the connection) so Mi Fitness keeps working. Protocol details:
/// findings.md, sections 4–6; V1: docs/BLE-V1.md.
///
/// Stay connected (`hold`, docs/STAY-CONNECTED.md) is the exception: a held session stays open
/// whenever no other session runs, so the band can reach the phone (Find Phone). It never touches
/// `phase`, `lastOutcome` or `onFinish`. Ordinary work can borrow the same authenticated V2 channel.
///
/// A Mac app starts its sessions through `startMac` and `pairMac` (docs/BIND.md section 11): the
/// band is the peripheral the user picked in a scanner, found again by its CoreBluetooth identifier.
final class BandLink: NSObject, ObservableObject {
    /// `notification` needs a matching transport receipt; `send` does not.
    /// `hold` is the held session; it starts only through `hold(_:)`.
    enum Purpose: Equatable {
        case check, sync, live, send([Data]), notification(Data), hold
        case watchFace(WatchFaceInstall)
        case inventory(BandInventory.Request)
        /// Asks the band how it would pair (docs/BIND.md step 1) and stops there.
        case bindProbe
        /// An explicit pairing, local or Xiaomi-authorized.
        case pair

        var canUseHold: Bool {
            switch self {
            case .sync, .send, .notification: true
            default: false
            }
        }

        var face: WatchFaceInstall? {
            if case .watchFace(let face) = self { return face }
            return nil
        }

        var catalog: BandCatalog? {
            if case .inventory = self { return .nativeApps }
            if face?.isSetup == true { return .nativeApps }
            return face == nil ? nil : .watchFaces
        }

        var label: String {
            switch self {
            case .check: return "check"
            case .sync: return "sync"
            case .live: return "live"
            case .send: return "send"
            case .notification: return "message"
            case .watchFace(let package): return package.isSetup ? package.title : "watch face"
            case .inventory: return "app inventory"
            case .hold: return "hold"
            case .bindProbe: return "bind probe"
            case .pair: return "pair"
            }
        }
    }

    /// The held session: off, on but not open at the moment, or open.
    enum HoldState: Equatable { case off, connecting, connected }

    /// How a session ended. A sync is complete only when every listed file arrived; anything
    /// less is partial (what arrived is kept) and does not count as a successful sync.
    enum Outcome: Equatable {
        case complete
        case partial(String)
        case failed(LinkError)

        var isSuccess: Bool { self == .complete }

        var label: String {
            switch self {
            case .complete: return "complete"
            case .partial(let reason): return "partial: \(reason)"
            case .failed(let error): return "failed: \(error.code)"
            }
        }
    }

    /// Why a session failed. `message` is one localized sentence for the UI.
    enum LinkError: Error, Equatable {
        /// The band answered but refused the session: Mi Fitness holds the channel.
        case bandHeldByMiFitness
        case bluetoothOff
        case unauthorized
        case bluetoothUnsupported
        case bluetoothNotReady
        /// The key did not match the band's HMAC (every candidate tried).
        case wrongKey
        /// Not connected to iOS and not advertising.
        case notFound
        /// No answer before authentication completed.
        case timeout
        case watchFace(String)
        case appInventory(String)
        case disconnected
        case connectFailed(bluetoothCode: Int?)
        case transferNotFound
        case transferMismatch
        /// The band exposes neither FE95/005E/005F (V2) nor FE95/0051/0052/0053 (V1).
        case channelUnavailable
        /// Turning on notifications (005E, or the V1 characteristics) failed.
        case channelRefused
        /// The session ended (stopped) before the band was read.
        case notRead

        // Mac sessions (docs/BIND.md section 11). Their sentences are not in the iOS string catalog.
        /// The peripheral did not connect in time. Why is not known: a timeout is not a refusal.
        case connectTimeout
        /// A session that logs in was started without a 16-byte key.
        case noKey
        /// The band answered the login with NO_BOUND: it does not recognize this Mac. A band that
        /// stayed paired with its phone gave this answer (docs/BIND.md section 6), so it says neither
        /// that the band has no pairing nor that the key is wrong.
        case notBound
        /// The band refused the login: its account error code, or nil for `confirm_result` false.
        case loginRejected(code: UInt64?)
        /// A local bind that the band refused or that stopped before the band had the proof.
        case pairingFailed
        /// A probe or a local bind that ended without the band's answer: what the band kept is not known.
        case pairingInconclusive

        var code: String {
            switch self {
            case .bandHeldByMiFitness: return "band_held_by_mi_fitness"
            case .bluetoothOff: return "bluetooth_off"
            case .unauthorized: return "unauthorized"
            case .bluetoothUnsupported: return "bluetooth_unsupported"
            case .bluetoothNotReady: return "bluetooth_not_ready"
            case .wrongKey: return "wrong_key"
            case .notFound: return "not_found"
            case .timeout: return "timeout"
            case .watchFace: return "watch_face"
            case .appInventory: return "app_inventory"
            case .disconnected: return "disconnected"
            case .connectFailed(let number): return number.map { "connect_failed_cb_\($0)" } ?? "connect_failed"
            case .transferNotFound: return "transfer_not_found"
            case .transferMismatch: return "transfer_mismatch"
            case .channelUnavailable: return "channel_unavailable"
            case .channelRefused: return "channel_refused"
            case .notRead: return "not_read"
            case .connectTimeout: return "connect_timeout"
            case .noKey: return "no_key"
            case .notBound: return "not_bound"
            case .loginRejected: return "login_rejected"
            case .pairingFailed: return "pairing_failed"
            case .pairingInconclusive: return "pairing_inconclusive"
            }
        }

        var message: String {
            switch self {
            case .bandHeldByMiFitness: return String(localized: "The band refused the connection. Close Mi Fitness and try again.")
            case .bluetoothOff: return BandLink.message(for: .poweredOff)
            case .unauthorized: return BandLink.message(for: .unauthorized)
            case .bluetoothUnsupported: return BandLink.message(for: .unsupported)
            case .bluetoothNotReady: return BandLink.message(for: .unknown)
            case .wrongKey: return String(localized: "The key doesn't match this band. Sync the band in Mi Fitness, then read the key again.")
            case .notFound: return String(localized: "Band not found. Make sure it's on your wrist, nearby and charged.")
            case .timeout: return String(localized: "The band didn't answer. Close Mi Fitness and try again.")
            case .watchFace(let reason), .appInventory(let reason): return reason
            case .disconnected: return String(localized: "The connection dropped. Bring the band closer and try again.")
            case .transferNotFound:
                return String(localized: "The selected band is no longer visible. Disconnect the Mac and reopen Connect new phone on the band.")
            case .transferMismatch:
                return String(localized: "The Bluetooth identity changed. Stop and scan the band again.")
            case .connectFailed(let number):
                let advice: String
                switch number.flatMap(CBError.Code.init(rawValue:)) {
                case .peerRemovedPairingInformation:
                    #if os(iOS)
                    advice = String(localized: "The band removed its old Bluetooth pairing. In iPhone Settings → Bluetooth, tap ⓘ beside this band and Forget This Device. Then scan again. Do not reset the band.")
                    #else
                    advice = "The band removed its Bluetooth pairing. Forget its old entry in System Settings → Bluetooth, then scan again."
                    #endif
                case .connectionLimitReached:
                    advice = String(localized: "Bluetooth connection limit reached. Disconnect other devices and try again.")
                case .unknownDevice:
                    advice = String(localized: "The system no longer recognizes this Bluetooth device. Stop and scan the band again.")
                case .encryptionTimedOut:
                    advice = String(localized: "Bluetooth encryption timed out. Keep the band awake and approve any system pairing prompt.")
                case .tooManyLEPairedDevices:
                    advice = String(localized: "The system has reached its Bluetooth pairing limit. Check paired devices in Bluetooth settings.")
                default:
                    advice = String(localized: "Bluetooth could not open the connection. Disconnect other devices from the band and keep it awake.")
                }
                return number.map { "CBError \($0) · \(advice)" } ?? advice
            case .channelUnavailable: return String(localized: "This band doesn't offer the Bluetooth channel Monoband uses.")
            case .channelRefused: return String(localized: "The band didn't open its data channel. Try again.")
            case .notRead: return String(localized: "Couldn't read the band.")
            case .connectTimeout: return "The connection to the band did not open in time. This does not say why. Keep the band close and awake, then try again."
            case .noKey: return "No 16-byte key was given for this band. Import the key of its pairing, or pair the band with this Mac."
            case .notBound: return "The band does not recognize this device (NO_BOUND). It may still be paired with another device."
            case .loginRejected(let code):
                return "The band refused the login\(code.map { " (account error \($0))" } ?? ""). The key may be from an earlier pairing: read the key again."
            case .pairingFailed: return "The pairing was not made."
            case .pairingInconclusive: return "The band did not answer. What it kept is not known."
            }
        }

        static func connectionFailure(_ error: Error?, disconnected: Bool = false) -> LinkError {
            let system = error as NSError?
            let code = system?.domain == CBErrorDomain ? system?.code : nil
            if disconnected, code != CBError.Code.peerRemovedPairingInformation.rawValue,
               code != CBError.Code.encryptionTimedOut.rawValue { return .disconnected }
            return .connectFailed(bluetoothCode: code)
        }

        static func bluetooth(_ state: CBManagerState) -> LinkError {
            switch state {
            case .poweredOff: return .bluetoothOff
            case .unauthorized: return .unauthorized
            case .unsupported: return .bluetoothUnsupported
            default: return .bluetoothNotReady
            }
        }
    }

    enum Phase: Equatable {
        case idle, searching, connecting, authenticating, reading, live, done
        /// The session ended with part of the data (see Outcome.partial).
        case partial(String)
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .searching, .connecting, .authenticating, .reading, .live: return true
            default: return false
            }
        }

        var label: String {
            switch self {
            case .idle: return ""
            case .searching: return String(localized: "Searching…")
            case .connecting: return String(localized: "Connecting…")
            case .authenticating: return String(localized: "Verifying…")
            case .reading: return String(localized: "Reading…")
            case .live: return String(localized: "Live")
            case .done: return String(localized: "Synced")
            case .partial(let reason): return reason
            case .failed(let message): return message
            }
        }
    }

    static let fe95 = CBUUID(string: "FE95")
    static let rxUUID = CBUUID(string: "005E")
    static let txUUID = CBUUID(string: "005F")
    /// The older BLE V1 channel (Mi Band 8, Xiaomi Watch S1 Active; docs/BLE-V1.md): the watch's
    /// commands arrive on 0051, the phone writes commands to 0052, activity files arrive on 0053.
    static let v1CommandRead = CBUUID(string: "0051")
    static let v1CommandWrite = CBUUID(string: "0052")
    static let v1Activity = CBUUID(string: "0053")
    static let v1UUIDs = [v1CommandRead, v1CommandWrite, v1Activity]
    /// Data upload (watch faces, firmware): not used, but subscribed when present, as Gadgetbridge does.
    static let v1Upload = CBUUID(string: "0055")
    /// The order Gadgetbridge turns notifications on in (docs/BLE-V1.md section 4).
    static let v1SubscribeOrder = [v1CommandWrite, v1CommandRead, v1Activity, v1Upload]
    static let liveLimit: TimeInterval = 120
    static let syncWindow: TimeInterval = 12
    /// Upper bound for a sync that also fetches activity files.
    static let fileSyncLimit: TimeInterval = 120
    /// iOS relaunches the app for the held session's Bluetooth events under this name.
    static let restoreIdentifier = "freeband.central"
    /// Diagnostics keeps this many log lines across sessions.
    static let logLimit = 600
    /// Waits before the held session opens again after a failure; the last one repeats.
    static let holdRetryDelays: [TimeInterval] = [10, 30, 60, 120, 300]

    /// The state of the session the user started; a held session leaves it alone.
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var holdState = HoldState.off
    @Published private(set) var bandID: UUID?
    @Published private(set) var stats: MiAuth.LiveStats?
    @Published private(set) var battery: Int?
    /// Not a published property of the link: as one, every line redrew every screen that
    /// watches the link, and Today recomputes its insights and tiles when it redraws.
    let log = BandLog()
    /// Bands iOS holds a connection to right now (no session needed to know this).
    @Published private(set) var nearby: Set<UUID> = []
    @Published private(set) var bluetooth: CBManagerState = .unknown

    /// Every observation, on the main queue.
    var onSample: ((UUID, SampleDraft) -> Void)?
    /// Once per session, on the main queue.
    var onFinish: ((UUID, Outcome) -> Void)?
    /// How the last session ended.
    @Published private(set) var lastOutcome: Outcome?
    /// After authentication: which candidate key worked and the band's own Bluetooth name.
    var onIdentified: ((UUID, Int, String?) -> Void)?
    /// When the copy of a file on the phone was fetched; nil when there is none.
    var storedActivityFile: ((UUID, String) -> Date?)?
    /// A complete, CRC-checked activity file.
    var onActivityFile: ((UUID, ActivityFileID, Data) -> Void)?

    /// Firmware, serial and model, read after authentication.
    var onDeviceInfo: ((UUID, MiAuth.DeviceInfo) -> Void)?
    /// Worn / charging / asleep, read after authentication and pushed by the band when it changes.
    @Published private(set) var deviceState: MiAuth.DeviceState?
    /// The band's Find Phone (Command{2,17}): true to start ringing, false to stop.
    var onFindPhone: ((UUID, Bool) -> Void)?
    /// The phone's last known location, when the user lets the band have it; nil otherwise.
    var phoneLocation: (() -> (at: Date, latitude: Double, longitude: Double, altitude: Double?)?)?
    /// Whether a file on the band's past list may be acknowledged, which makes the band delete
    /// it: the user turned that on, and the file is stored here and fully parsed.
    var canAcknowledge: ((UUID, String) -> Bool)?
    /// A health monitoring setting as the band returned it (MiMonitoring).
    var onMonitoring: ((UUID, MiMonitoring.Setting, Data) -> Void)?
    /// A Mac's probe or pairing in words for the user: what the band offers, what to do on the
    /// band, why it stopped, and whether the end is a success, a refusal or inconclusive.
    @Published private(set) var macPairingStatus: String = ""
    /// A local bind the band confirmed (docs/BIND.md step 8), and nothing less. The app stores the
    /// key and the app device id; a later `startMac` logs in with them.
    var onMacBound: ((UUID, MiBind.Bound) -> Void)?

    /// Activity files fetched / requested in this sync.
    @Published private(set) var fileProgress: (done: Int, total: Int)?
    @Published private(set) var faceProgress: (status: String, percent: Int)?
    private var faceSession: WatchFaceSession?
    private var inventorySession: BandInventorySession?
    private(set) var inventory: BandInventory?
    private(set) var setupReturn: BandInventory.SetupReturn?
    private var faceDeadline: DispatchSourceTimer?

    private var central: CBCentralManager!
    private var target: BandTarget?
    private(set) var purpose = Purpose.sync
    /// Where the running session is; `phase` follows it except on a held session.
    private var stage = Phase.idle {
        didSet { if purpose != .hold { phase = stage } }
    }
    /// The band to hold a session with (Stay connected), nil when the setting is off.
    private var holdTarget: BandTarget?
    /// Held-session failures since it was last open, for the retry delay.
    private var holdFailures = 0
    private var peripheral: CBPeripheral?
    private var rx: CBCharacteristic?
    private var tx: CBCharacteristic?
    private var buffer: [UInt8] = []
    /// Values waiting for the peripheral to accept writes without response, each with its characteristic.
    private var writeQueue: [(value: Data, characteristic: CBCharacteristic)] = []
    private var seq: UInt8 = 0

    /// The channel this connection speaks: V2 (005E/005F) or the older V1 (0051/0052/0053).
    private enum Transport { case v2, v1 }
    private var transport = Transport.v2
    /// V1: the three characteristics, and one MiV1Channel each, by UUID.
    private var v1Characteristics: [CBUUID: CBCharacteristic] = [:]
    private var v1Channels: [CBUUID: MiV1Channel] = [:]
    /// V1: the latest missing-slice timer per characteristic; `sliceTimerSerial` never resets, so a
    /// timer from before a reconnect never matches.
    private var sliceTimers: [CBUUID: Int] = [:]
    private var sliceTimerSerial = 0
    /// Data frames by sequence number, kept so a NACK can resend them; the UInt8 key bounds it to 256.
    private var sentFrames: [UInt8: Data] = [:]
    private var phoneNonce = Data()
    private var keys: MiAuth.SessionKeys?
    private var active = false
    private var authed = false
    private var finishing = false
    private var realtimeOn = false
    private var pulse = SyncPulse()
    private var receipt = MessageReceipt()

    // activity-file sync (docs/ACTIVITY.md): list today, list past, then one file at a time
    private enum FileStage { case idle, listingToday, listingPast, fetching, done }
    private var fileStage = FileStage.idle
    private var todayIDs: [ActivityFileID] = []
    private var fileQueue: [ActivityFileID] = []
    private var currentFile: ActivityFileID?
    private var currentRetried = false
    private var assembler = ActivityAssembler()
    private var fileToken = 0
    private var run = 0
    var sessionToken: Int { run }
    private(set) var lastCompletedToken: Int?
    private var restored: CBPeripheral?
    #if os(iOS)
    private var authenticatedDevices: [UUID: UUID] = [:]
    #endif
    private var keyIndex = 0
    private var pendingStart: (() -> Void)?
    /// Files that arrived complete (CRC-checked) in this sync, by the id each one carries.
    private var receivedFiles: Set<ActivityFileID> = []
    /// The files this sync asked for; only these count toward a complete sync.
    private var requestedFiles: Set<ActivityFileID> = []
    /// The file list did not arrive in time; the sync went on without files.
    private var fileListMissing = false
    /// Factory file dumps (13/2) already logged in this session, by name.
    private var factoryDumps: Set<String> = []
    /// The command being handled, so a reply nobody handles can be logged with its bytes.
    private var lastCommandBody = Data()

    /// What a session started through `startMac` or `pairMac` carries; nil on every other session.
    private struct MacSession {
        let appDeviceID: String?
        /// The probe or the pairing; nil for a session that logs in.
        var bind: MacBind?
        var server: ServerChannel?
    }
    private var mac: MacSession?
    /// This connection completed a login. `authed` outlives a sync's reconnect; this does not.
    private var loggedIn = false
    private var connectedOnce = false
    /// The current connection is up (`didConnect` came); false again for every new connection.
    private var linkUp = false
    private var macBindTimer = 0

    /// `restoresState`: let iOS relaunch the app for the held session's Bluetooth events. Needs the
    /// `bluetooth-central` background mode, and one such manager per process.
    init(restoresState: Bool = false) {
        super.init()
        let options: [String: Any]? = restoresState ? [CBCentralManagerOptionRestoreIdentifierKey: Self.restoreIdentifier] : nil
        central = CBCentralManager(delegate: self, queue: .main, options: options)
    }

    // MARK: control

    private func canKeepSession(for destination: BandTarget?, work: Purpose) -> Bool {
        guard let destination, let target, mac == nil, target.hasSamePairing(as: destination),
              let peripheral, peripheral.state == .connected else { return false }
        if let paired = destination.pairedPeripheral, paired != peripheral.identifier { return false }
        let ready = active && loggedIn && keys != nil &&
            rx?.isNotifying == true && tx != nil && writeQueue.isEmpty
        return SessionPolicy.canShare(current: target.id, requested: destination.id,
                                      ready: ready, v2: transport == .v2, normal: work.canUseHold)
    }

    /// Starts a session. A held session gives way (it comes back when this one ends).
    func start(_ target: BandTarget, purpose: Purpose) {
        guard !phase.isBusy, purpose != .hold, purpose != .pair else { return }
        var delay: TimeInterval = 0
        if active, self.purpose == .hold {
            if canKeepSession(for: target, work: purpose) {
                begin(target, purpose, reuse: true)
                return
            }
            endHold()
            holdState = .connecting
            // As in reconnect(): give iOS a moment to drop the old connection.
            delay = 1
        }
        begin(target, purpose, delay: delay)
    }

    /// Stay connected (docs/STAY-CONNECTED.md): keeps an authenticated session with this band open
    /// whenever no other session runs, so the band can reach the phone. nil lets go.
    func hold(_ target: BandTarget?) {
        let holding = active && purpose == .hold
        holdTarget = target
        holdFailures = 0
        guard let target else {
            holdState = .off
            if holding { endHold() }
            return
        }
        if holding, self.target?.hasSamePairing(as: target) == true { return }
        holdState = .connecting
        if holding {
            endHold()
            begin(target, .hold, delay: 1)
        } else if !active {
            begin(target, .hold)
        }
        // Another session is running: the hold opens when it ends (resumeHold).
    }

    /// The phone stopped ringing on its own: tells the band, so it can close its Find Phone screen.
    func stopFindPhone() {
        guard active, authed else { return }
        let command = MiAuth.findPhoneStopCommand()
        note("→ find phone: stop \(hex(command))")
        sendCommand(command, encrypted: true)
    }

    private func begin(_ target: BandTarget, _ purpose: Purpose, delay: TimeInterval = 0,
                       mac: MacSession? = nil, reuse: Bool = false) {
        run += 1
        let thisRun = run
        self.target = target
        self.purpose = purpose
        self.mac = mac
        pulse = SyncPulse()
        receipt = MessageReceipt()
        bindProbeAnswered = false
        bandID = target.id
        if purpose != .hold {
            // A held session leaves what the screens show as it was.
            stats = nil
            battery = nil
            if !reuse { deviceState = nil }
        }
        if !reuse {
            peripheral = nil
            resetConnection()
            authed = false
            connectedOnce = false
            keyIndex = 0
        }
        finishing = false
        realtimeOn = false
        macBindTimer += 1
        fileStage = .idle
        todayIDs = []
        fileQueue = []
        currentFile = nil
        fileProgress = nil
        faceProgress = nil
        inventory = nil
        setupReturn = nil
        receivedFiles = []
        requestedFiles = []
        fileListMissing = false
        factoryDumps = []
        active = true
        note("— \(mac == nil ? "" : "mac ")\(purpose.label): \(target.name), \(target.keys.count) key(s)")

        if reuse {
            note("using the open session")
            if purpose == .sync {
                sendCommand(MiAuth.clockCommand(is24Hour: MiAuth.phoneUses24Hour), encrypted: true)
                sendCommand(MiAuth.systemGet(78), encrypted: true)
            }
            runAuthenticatedWork()
            return
        }

        // A held session's time limit starts when it connects: it may wait for the band (locate).
        if purpose != .hold {
            after(25, thisRun) { [weak self] in
                guard let self, self.active, !self.authed, self.mac?.bind?.isUnderway != true,
                      self.mac?.server?.ready != true else { return }
                if self.stage == .searching, self.mac?.server?.transferAddress != nil {
                    return self.fail(.transferNotFound)
                }
                self.fail(self.mac != nil && !self.connectedOnce ? .connectTimeout : .timeout)
            }
        }

        // Busy at once, so callers waiting on `phase` see the session even during the delay.
        stage = .searching
        if delay > 0 {
            after(delay, thisRun) { [weak self] in self?.locateWhenReady(thisRun) }
        } else {
            locateWhenReady(thisRun)
        }
    }

    private func locateWhenReady(_ thisRun: Int) {
        switch central.state {
        case .poweredOn:
            locate(thisRun)
        case .unknown, .resetting:
            pendingStart = { [weak self] in self?.locate(thisRun) }
        default:
            fail(.bluetooth(central.state))
        }
    }

    /// Ends live or sync early; what was read so far is kept. A held session stays.
    func stop() {
        guard active, purpose != .hold else { return }
        note("stopped by user")
        if case .inventory = purpose {
            fail(.appInventory(String(localized: "Stopped. Refresh the list to check the band.")))
        } else if purpose.face != nil {
            fail(.watchFace(String(localized: "Transfer stopped. Check the watch face on the band.")))
        } else if mac?.server != nil {
            fail(.notRead)
        } else if mac?.bind != nil {
            macBind { $0.cancelled() }
        } else {
            finish()
        }
    }

    // MARK: Mac (docs/BIND.md section 11)

    /// A session from a Mac with the peripheral the user picked in the scanner. The link asks its
    /// own central for that CoreBluetooth identifier, again at every reconnect, and reports it as
    /// the band id; it matches no name and no address. `keys` may be empty only for `.bindProbe`,
    /// which writes step 1 of a bind and stops. `appDeviceID` is the one a local bind stored with
    /// the key, nil for a key from the vendor app.
    func startMac(_ peripheralID: UUID, keys: [Data], appDeviceID: String?, purpose: Purpose) {
        guard !phase.isBusy, !active, purpose != .hold, purpose != .pair else { return }
        if purpose == .bindProbe {
            guard let probe = MacBind(mode: .probe, config: MacBind.probeConfig) else { return }
            macPairingStatus = MacBind.connecting
            begin(Self.macTarget(peripheralID, keys: []), purpose, mac: MacSession(appDeviceID: nil, bind: probe))
            return
        }
        guard !keys.isEmpty, keys.allSatisfy({ $0.count == 16 }) else { return refuseMac(peripheralID, .noKey) }
        let appDeviceID = appDeviceID.flatMap { $0.isEmpty ? nil : $0 }
        begin(Self.macTarget(peripheralID, keys: keys), purpose, mac: MacSession(appDeviceID: appDeviceID, bind: nil))
    }

    /// A local bind from a Mac, for when the user asks to pair: goes on only if the band offers
    /// local mode, tells the user through `macPairingStatus` what to do on the band, and calls
    /// `onMacBound` once the band confirms the last step. The session then ends; the user connects
    /// again with the stored key. `stop()` cancels.
    func pairMac(_ peripheralID: UUID, config: MiBind.Config, expectedAddress: String? = nil) {
        guard !phase.isBusy, !active else { return }
        guard var bind = MacBind(mode: .pair, config: config) else {
            macPairingStatus = MacBind.invalidConfig
            return refuseMac(peripheralID, .pairingFailed)
        }
        bind.expectedAddress = expectedAddress
        macPairingStatus = MacBind.connecting
        begin(Self.macTarget(peripheralID, keys: []), .pair, mac: MacSession(appDeviceID: nil, bind: bind))
    }

    /// One request at a time on a V2 account channel. The owner handles Xiaomi, not BandLink.
    final class ServerChannel {
        fileprivate(set) var ready = false
        let transferAddress: String?
        let progress: (String) -> Void
        fileprivate var pending: (id: UInt64, bytes: Data, reply: CheckedContinuation<PBMessage, Error>)?
        fileprivate let interrupted: (LinkError) -> Void

        init(transferAddress: String?, progress: @escaping (String) -> Void, interrupted: @escaping (LinkError) -> Void) {
            self.transferAddress = transferAddress
            self.progress = progress
            self.interrupted = interrupted
        }

        enum Match { case ignore, changed, connect }

        static func match(selected: UUID, expected: String, found: UUID, advertised: String?, connectable: Bool) -> Match {
            guard connectable else { return .ignore }
            guard selected == found else { return advertised == expected ? .changed : .ignore }
            if let advertised, advertised != expected { return .changed }
            return .connect
        }
    }

    @MainActor
    func exchange(_ channel: ServerChannel, band: UUID, command: Data) async throws -> PBMessage {
        try Task.checkCancellation()
        guard let message = PBMessage(command), message.varints[1] == MiBind.commandType,
              let id = message.varints[2], [16, 17, 18, 19, 25].contains(id),
              channel.pending == nil else { throw LinkError.pairingFailed }
        if channel.ready {
            guard active, linkUp, mac?.server === channel, target?.id == band else { throw LinkError.disconnected }
        } else {
            guard !active, !phase.isBusy else { throw LinkError.channelUnavailable }
        }
        return try await withCheckedThrowingContinuation { continuation in
            channel.pending = (id, command, continuation)
            if channel.ready {
                sendServerRequest()
            } else {
                begin(Self.macTarget(band, keys: []), .pair,
                      mac: MacSession(appDeviceID: nil, server: channel))
            }
        }
    }

    private func sendServerRequest() {
        guard let request = mac?.server?.pending else { return }
        macBindTimer += 1
        let token = macBindTimer
        sendCommand(request.bytes, encrypted: false)
        after(request.id == 19 || request.id == 16 ? MacBind.userWait : MacBind.verifyWait, run) { [weak self] in
            guard let self, self.macBindTimer == token, self.mac?.server?.pending != nil else { return }
            self.fail(.timeout)
        }
    }

    func close(_ channel: ServerChannel) {
        guard mac?.server === channel else { return }
        mac?.server = nil
        channel.pending?.reply.resume(throwing: CancellationError())
        channel.pending = nil
        release()
        resetConnection()
        stage = .idle
    }

    /// The name is a fixed word: the band's own name ends with part of its address.
    private static func macTarget(_ peripheralID: UUID, keys: [Data]) -> BandTarget {
        BandTarget(id: peripheralID, name: "band", mac: nil, macSuffix: nil, keys: keys)
    }

    /// A Mac request that cannot start: reported like a failed session, with nothing sent.
    private func refuseMac(_ peripheralID: UUID, _ error: LinkError) {
        bandID = peripheralID
        note("mac: not started, \(error.code)")
        phase = .failed(error.message)
        lastOutcome = .failed(error)
        onFinish?(peripheralID, .failed(error))
    }

    private func locateMac() {
        guard let id = target?.id, let known = central.retrievePeripherals(withIdentifiers: [id]).first else {
            fail(.notFound)
            return
        }
        note("the system knows the peripheral, connecting")
        connect(known)
    }

    /// Only the peripheral of the current, open connection may deliver events.
    private func isStale(_ p: CBPeripheral) -> Bool {
        p !== peripheral || !linkUp
    }

    /// A reconnect creates new characteristic objects, even on the same peripheral.
    private func isSubscribed(_ characteristic: CBCharacteristic, _ known: CBCharacteristic?) -> Bool {
        characteristic === known
    }

    /// Runs one step of the probe or pairing and does what it says: status, writes, the wait for
    /// the band's next reply, the key, the end.
    private func macBind(_ step: (inout MacBind) -> MacBind.Output?) {
        guard active, var bind = mac?.bind, let out = step(&bind) else { return }
        mac?.bind = bind
        macPairingStatus = out.status
        note("pairing: \(out.status)")
        for command in out.writes { sendCommand(command, encrypted: false) }
        if let bound = out.bound, let id = target?.id { onMacBound?(id, bound) }
        macBindTimer += 1
        guard bind.outcome == nil else { return finish() }
        guard let wait = out.wait else { return }
        let token = macBindTimer
        after(wait, run) { [weak self] in
            guard let self, self.macBindTimer == token else { return }
            self.macBind { $0.timedOut() }
        }
    }

    // MARK: held session (docs/STAY-CONNECTED.md section 4)

    /// Lets go of the held session; its timers die with the run.
    private func endHold() {
        note("hold: letting go")
        release()
        run += 1
    }

    /// After another session, or when Bluetooth comes back: open the held session again.
    private func resumeHold() {
        guard holdTarget != nil, !active else { return }
        holdState = .connecting
        scheduleHold(in: 2)
    }

    private func scheduleHold(in delay: TimeInterval) {
        guard holdTarget != nil else { return }
        after(delay, run) { [weak self] in
            guard let self, !self.active, let target = self.holdTarget else { return }
            self.begin(target, .hold)
        }
    }

    /// A held session failed: open it again after a wait that fits the error, or, with Bluetooth
    /// off, when it comes back on (centralManagerDidUpdateState).
    private func holdFailed(_ error: LinkError) {
        let wasOpen = authed
        release()
        run += 1
        guard holdTarget != nil else { return }
        holdState = .connecting
        let delay: TimeInterval
        switch error {
        case .bluetoothOff, .unauthorized, .bluetoothUnsupported:
            note("hold: waiting for Bluetooth")
            return
        case .disconnected where wasOpen:
            if central.state == .poweredOn, let target = holdTarget, knownPeripheral() != nil {
                begin(target, .hold)
                return
            }
            delay = 1
        case .wrongKey:
            delay = 300
        default:
            delay = Self.holdRetryDelays[min(holdFailures, Self.holdRetryDelays.count - 1)]
            holdFailures += 1
        }
        note("hold: again in \(Int(delay)) s")
        scheduleHold(in: delay)
    }

    #if os(iOS)
    func verifiedAccessory(_ id: UUID) -> UUID? {
        guard central.state == .poweredOn, let identifier = authenticatedDevices[id],
              central.retrieveConnectedPeripherals(withServices: [Self.fe95]).contains(where: { $0.identifier == identifier })
        else { return nil }
        return identifier
    }

    func sharingState(for id: UUID) -> SharingState {
        guard central.state == .poweredOn else { return .offline }
        guard let identifier = authenticatedDevices[id] ?? Self.savedPeripheral(id) else { return .unknown }
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.fe95])
        let accessory = connected.first { $0.identifier == identifier }
        return SharingState(bluetooth: true, authorized: accessory?.ancsAuthorized)
    }
    #endif

    private static func savedPeripheral(_ id: UUID) -> UUID? {
        UserDefaults.standard.string(forKey: "peripheral.\(id.uuidString)").flatMap(UUID.init)
    }

    /// The band this phone connected to before, by its CoreBluetooth identifier, for a pending
    /// connection while iOS has no connection to it.
    private func knownPeripheral() -> CBPeripheral? {
        guard let target, let uuid = target.pairedPeripheral ?? Self.savedPeripheral(target.id) else { return nil }
        return central.retrievePeripherals(withIdentifiers: [uuid]).first
    }

    /// Cheap check, no session: which of these bands is connected to the phone at the moment.
    func refreshNearby(_ bands: [(id: UUID, suffix: String?)]) {
        guard central.state == .poweredOn else {
            if !nearby.isEmpty { nearby = [] }
            return
        }
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.fe95]).compactMap { $0.name?.uppercased() }
        let matches: Set<UUID> = Set(bands.compactMap { band in
            guard let suffix = band.suffix, connected.contains(where: { $0.hasSuffix(suffix) }) else { return nil }
            return band.id
        })
        if nearby != matches { nearby = matches }
    }

    // MARK: finding the band

    private func locate(_ thisRun: Int) {
        guard run == thisRun, active else { return }
        stage = .searching
        if let p = restored {
            restored = nil
            if mac == nil, let target,
               (target.selectedPeripheral ?? target.pairedPeripheral ?? Self.savedPeripheral(target.id)) == p.identifier,
               p.state == .connected || p.state == .connecting {
                peripheral = p
                p.delegate = self
                stage = .connecting
                if p.state == .connected { startDiscovery(p) }
                return
            }
            central.cancelPeripheralConnection(p)
        }
        if let channel = mac?.server, channel.transferAddress != nil, let target {
            if let current = central.retrieveConnectedPeripherals(withServices: [Self.fe95]).first(where: { $0.identifier == target.id }) {
                connect(current)
            } else {
                channel.progress(String(localized: "Looking for the selected band again. Keep Connect new phone open and disconnect the Mac."))
                central.scanForPeripherals(withServices: nil)
            }
            return
        }
        if mac != nil { return locateMac() }
        if let id = target?.selectedPeripheral {
            guard let paired = central.retrievePeripherals(withIdentifiers: [id]).first else { return fail(.notFound) }
            connect(paired)
            return
        }
        if let id = target?.pairedPeripheral, let paired = central.retrievePeripherals(withIdentifiers: [id]).first {
            connect(paired)
            return
        }
        let connected = central.retrieveConnectedPeripherals(withServices: [Self.fe95])
        if let match = connected.first(where: { nameMatches($0.name) }) {
            note("connected in iOS: \(match.name ?? "?")")
            connect(match)
            return
        }
        if purpose == .hold, let known = knownPeripheral() {
            // A pending connection has no time limit: iOS connects when the band is back in range
            // and wakes the app (docs/STAY-CONNECTED.md section 3).
            note("hold: waiting for the band to come back")
            connect(known)
            return
        }
        note("not connected in iOS, scanning for adverts")
        central.scanForPeripherals(withServices: nil, options: nil)
        after(12, thisRun) { [weak self] in
            guard let self, self.stage == .searching else { return }
            self.central.stopScan()
            self.fail(.notFound)
        }
    }

    private func nameMatches(_ name: String?) -> Bool {
        guard let suffix = target?.macSuffix, let name else { return false }
        return name.uppercased().hasSuffix(suffix)
    }

    /// MiBeacon service data under FE95 carries the MAC (reversed) when frame-control bit 4 is set.
    static func beaconMAC(_ data: Data) -> String? {
        let b = [UInt8](data)
        guard b.count >= 11, b[0] & 0x10 != 0 else { return nil }
        return b[5...10].reversed().map { String(format: "%02X", $0) }.joined()
    }

    private func connect(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p
        p.delegate = self
        stage = .connecting
        mac?.server?.progress(String(localized: "Opening the Bluetooth connection…"))
        central.connect(p, options: nil)
    }

    // MARK: session

    private func startSession() {
        stage = .authenticating
        note("→ SessionConfig")
        send(MiFrame.encode(kind: MiFrame.kindSessionConfig, seq: 0, payload: MiFrame.startSessionPayload))
    }

    /// Step 1 of a local bind and nothing more: the band's answer says whether it would pair
    /// without the vendor's server (verify mode 2), wants the server, or is already bound.
    /// Freeband sends no second step, so no key is agreed and nothing is stored.
    private var bindProbe: MiBind.Machine?
    /// The band answered the probe: the session did its job though nothing logged in.
    private var bindProbeAnswered = false

    private func startBindProbe() {
        bindProbeAnswered = false
        guard var machine = MiBind.Machine(config: MiBind.Config(userID: "freeband-probe", appDeviceID: "freeband-probe", deviceName: "")) else { return finish() }
        let first = machine.start()
        bindProbe = machine
        stage = .reading
        note("→ bind probe 1/17 \(Self.hexPrefix(first, limit: 80))")
        sendCommand(first, encrypted: false)
        let thisRun = run
        after(6, thisRun) { [weak self] in
            guard let self, self.purpose == .bindProbe else { return }
            self.note("bind probe: no answer")
            self.finish()
        }
    }

    private func bindProbeReply(_ body: Data) {
        guard var machine = bindProbe else { return }
        // The reply carries the band's address and serial (docs/BIND.md): only what the machine
        // made of it goes to the log, never the bytes.
        switch machine.receive(body) {
        case .send(_, let confirmOnBand):
            note("bind probe: the band offers local pairing\(confirmOnBand ? ", confirmed on the band" : ""); stopping here")
        case .failed(let failure, _):
            note("bind probe: \(failure)")
        case .bound, .ignored:
            note("bind probe: a reply of \(body.count) bytes that the probe doesn't read")
            return
        }
        bindProbe = nil
        bindProbeAnswered = true
        finish()
    }

    private func startAuth() {
        var nonce = Data(count: 16)
        _ = nonce.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        phoneNonce = nonce
        note("→ auth 1/2")
        sendCommand(MiAuth.nonceCommand(phoneNonce: nonce, appDeviceID: mac?.appDeviceID ?? target?.appDeviceID), encrypted: false)
    }

    private func didAuthenticate() {
        authed = true
        loggedIn = true
        if mac == nil, let id = target?.id, let identifier = peripheral?.identifier {
            UserDefaults.standard.set(identifier.uuidString, forKey: "peripheral.\(id.uuidString)")
            #if os(iOS)
            authenticatedDevices[id] = identifier
            #endif
        }
        if let target, let selected = target.selectedPeripheral, selected == peripheral?.identifier {
            UserDefaults.standard.set(selected.uuidString, forKey: "pairedPeripheral.\(target.id.uuidString)")
        }
        if let id = target?.id { onIdentified?(id, keyIndex, peripheral?.name) }
        if purpose.catalog != nil {
            stage = .reading
            if case .inventory(let request) = purpose {
                inventorySession = BandInventorySession(request)
            } else {
                faceSession = WatchFaceSession()
            }
            let deadline = DispatchSource.makeTimerSource(queue: .main)
            deadline.setEventHandler { [weak self] in
                guard let self, !self.finishing else { return }
                if self.inventorySession?.finishWithoutLauncher() == true {
                    return self.sendFaceAction(.done)
                }
                if let session = self.inventorySession {
                    return self.fail(.appInventory(session.timeoutMessage))
                }
                guard let session = self.faceSession else { return }
                self.fail(.watchFace(session.status + " " + String(localized: "The band did not confirm the watch face in time. Check the band.")))
            }
            faceDeadline = deadline
            deadline.activate()
            sendFaceAction(.command(MiAuth.systemGet(2)))
            return
        }
        // Ordinary sessions keep the clock and time zone right and read how the band is worn.
        sendCommand(MiAuth.clockCommand(is24Hour: MiAuth.phoneUses24Hour), encrypted: true)
        sendCommand(MiAuth.systemGet(2), encrypted: true)
        sendCommand(MiAuth.systemGet(78), encrypted: true)
        if purpose == .hold {
            // No battery, live stats or time limit: the session just stays open for the band.
            stage = .reading
            holdState = .connected
            holdFailures = 0
            note("auth ok → holding the session")
            return
        }
        runAuthenticatedWork()
    }

    private func runAuthenticatedWork() {
        if case .notification(let command) = purpose {
            stage = .reading
            if transport == .v2 { receipt.expect(seq) }
            sendCommand(command, encrypted: true)
            purpose = .notification(Data())
            after(transport == .v2 ? 5 : 2, run) { [weak self] in self?.finish() }
            return
        }
        if case .send(let commands) = purpose {
            stage = .reading
            note("auth ok → sending \(commands.count) command(s)")
            for command in commands { sendCommand(command, encrypted: true) }
            let thisRun = run
            after(2.0, thisRun) { [weak self] in self?.finish() }
            return
        }
        stage = purpose == .live ? .live : .reading
        // A sync that reconnected for its next file (reconnectForNextFile) carries on fetching.
        let resuming = purpose == .sync && fileStage == .fetching
        note(resuming ? "auth ok → next file" : "auth ok → battery + live stats")
        sendCommand(MiAuth.batteryCommand(), encrypted: true)
        if resuming {
            _ = pulse.update(filesDone: false, timedOut: true)
            fetchNextFile()
            return  // the first connection's time limit still runs
        }
        sendCommand(MiAuth.realtimeCommand(start: true), encrypted: true)
        realtimeOn = true
        if purpose == .sync {
            after(SyncPulse.budget, run) { [weak self] in self?.finishSyncIfDone(timedOut: true) }
            fileStage = .listingToday
            note("→ today's file list")
            sendCommand(MiAuth.activityListCommand(today: true), encrypted: true)
            let listRun = run
            after(10, listRun) { [weak self] in
                guard let self, self.fileStage == .listingToday || self.fileStage == .listingPast else { return }
                self.note("no file list, continuing without files")
                self.fileListMissing = true
                self.fileStage = .done
                self.finishSyncIfDone()
            }
        }
        let thisRun = run
        let window = purpose == .live ? Self.liveLimit : (purpose == .sync ? Self.fileSyncLimit : Self.syncWindow)
        after(window, thisRun) { [weak self] in
            guard let self, self.active else { return }
            self.note("time limit reached (\(Int(window)) s)")
            self.finish()
        }
    }

    private func handle(_ command: PBMessage) {
        let type = command.varints[1] ?? 0
        let subtype = command.varints[2] ?? 0
        if type == MiAuth.commandTypeAuth {
            switch MacLogin.classify(command, keysDerived: keys != nil, loggedIn: loggedIn) {
            case .challenge:
                break
            case .confirmed(let explicit):
                note(explicit ? "login confirmed by the band" : "login accepted; the band's reply carried no result")
            case .failed(let error):
                return fail(error)
            case .ignored:
                note("← \(type)/\(subtype) not expected now, not read")
                return
            }
        }
        if purpose.catalog != nil, type != MiAuth.commandTypeAuth {
            guard loggedIn, !finishing, type == 2 || type == 4 || type == 20 || type == 22 else { return }
            let action: MiWatchFace.Action?
            if let face = purpose.face {
                action = faceSession?.receive(command, face: face)
            } else {
                action = inventorySession?.receive(command)
            }
            if let action {
                note("← \(purpose.label) \(type)/\(subtype)")
                sendFaceAction(action)
            }
            return
        }
        switch (type, subtype) {
        case (MiAuth.commandTypeAuth, MiAuth.subtypeNonce):
            guard let verify = command.message(3)?.message(31),
                  let watchNonce = verify.blobs[1], let watchHmac = verify.blobs[2] else {
                fail(.bandHeldByMiFitness)
                return
            }
            guard let target, keyIndex < target.keys.count else { return }
            guard let result = MiAuth.confirmCommand(authKey: target.keys[keyIndex], phoneNonce: phoneNonce,
                                                     watchNonce: watchNonce, watchHmac: watchHmac,
                                                     deviceName: "Monoband") else {
                if keyIndex + 1 < target.keys.count {
                    retryWithNextKey()
                } else {
                    fail(.wrongKey)
                }
                return
            }
            keys = result.keys
            // V1 decrypts the watch's messages from here on, but encrypts its own only once the
            // watch accepts step 2 (docs/BLE-V1.md section 6).
            for uuid in Array(v1Channels.keys) { v1Channels[uuid]?.cipher = MiV1Cipher(keys: result.keys) }
            note("→ auth 2/2")
            sendCommand(result.command, encrypted: false)

        case (MiAuth.commandTypeAuth, MiAuth.subtypeAuth):
            // V1: encrypt from now on, counting from 1, on every characteristic (docs/BLE-V1.md section 8).
            for uuid in Array(v1Channels.keys) { v1Channels[uuid]?.authenticated() }
            didAuthenticate()

        case (2, 1):
            note("← 2/1 battery \(hex(lastCommandBody))")
            if let charging = MiAuth.batteryCharging(command) {
                deviceState = MiAuth.DeviceState(charging: charging, worn: deviceState?.worn ?? true, asleep: deviceState?.asleep ?? false)
            }
            guard let level = MiAuth.batteryLevel(command) else { return }
            battery = Int(level)
            emit(.battery(Int(level)))
            if purpose == .check, stats != nil { finish() }

        case (8, 47):
            guard realtimeOn, !finishing, let live = MiAuth.liveStats(command) else { return }
            // The first of a session whole: fields 3 and 5 are read on AstroBox's names only.
            if stats == nil { note("← 8/47 live \(hex(lastCommandBody))") }
            stats = live
            emit(.live(live))
            switch purpose {
            case .check where battery != nil: finish()
            case .sync: finishSyncIfDone()
            default: break
            }

        case (8, 1) where fileStage == .listingToday:
            todayIDs = ActivityFileID.list(MiAuth.activityFileIDBytes(command))
            note("← today \(todayIDs.count) file(s); → past list")
            fileStage = .listingPast
            sendCommand(MiAuth.activityListCommand(today: false), encrypted: true)

        case (8, 2) where fileStage == .listingPast:
            let past = ActivityFileID.list(MiAuth.activityFileIDBytes(command))
            let id = target?.id
            // Which files to ask for and which to let the band delete: ActivitySyncPlan.
            let plan = ActivitySyncPlan.make(
                today: todayIDs, past: past, now: Date(),
                storedAt: { file in id.flatMap { self.storedActivityFile?($0, file.hex) } },
                mayAcknowledge: { file in self.mac == nil && (id.flatMap { self.canAcknowledge?($0, file.hex) } ?? false) })
            for file in plan.acknowledge { sendCommand(MiAuth.activityAckCommand(file.data), encrypted: true) }
            if !plan.acknowledge.isEmpty { note("→ acknowledged \(plan.acknowledge.count) stored file(s); the band deletes them") }
            let listed = Set(todayIDs + past).count
            if plan.fetch.count < listed { note("\(listed - plan.fetch.count) settled file(s) already stored, not fetched again") }
            requestedFiles = Set(plan.fetch)
            fileQueue = requestedFiles.sorted()
            note("← past \(past.count) file(s); \(fileQueue.count) to request")
            fileProgress = (0, fileQueue.count)
            fileStage = .fetching
            fetchNextFile()

        case (8, 3), (8, 5):
            break

        case (2, 2):
            if let info = MiAuth.deviceInfo(command), let id = target?.id {
                note("← device: \(info.model), firmware \(info.firmware)")
                onDeviceInfo?(id, info)
            }

        case (2, 78), (2, 79):
            // Logged whole until the fields are settled: a Band 10 Pro on the wrist read as charging.
            note("← 2/\(subtype) state \(hex(lastCommandBody))")
            if let change = MiAuth.deviceStateChange(command) {
                deviceState = MiAuth.DeviceState(charging: change.charging ?? deviceState?.charging ?? false,
                                                 worn: change.worn ?? deviceState?.worn ?? true,
                                                 asleep: change.asleep ?? deviceState?.asleep ?? false)
            }

        case (2, 3):
            note("← clock set (status \(command.varints[100] ?? 0))")

        case (13, 2):
            // A Xiaomi Watch S1 Active sends these during file fetches. AstroBox calls type 13
            // Factory and subtype 2 DUMP_FILE: Command.factory(15).file(3){name 1, is_append 2,
            // data 3} (AstroBox-NG-Module-Pb wear.proto, wear_factory.proto). Not needed for a
            // sync, so one log line per file name.
            let name = command.message(15)?.message(3)?.blobs[1].map { String(decoding: $0, as: UTF8.self) }
            let label = name.map { "\"\($0)\"" } ?? "fields \(command.fieldNumbers)"
            if factoryDumps.insert(label).inserted { note("← 13/2 factory file dump \(mac == nil ? label : "(name not logged)"), not used") }

        case (8, 8), (8, 10), (8, 14):
            // The bytes are logged whole: the first reads on a new band show what it really sends.
            guard let setting = MiMonitoring.Setting(rawValue: subtype), let body = MiMonitoring.reply(command, setting) else {
                note("← 8/\(subtype) without its setting: \(hex(lastCommandBody))")
                return
            }
            note("← 8/\(subtype) setting \(hex(body, limit: 64))")
            if let id = target?.id { onMonitoring?(id, setting, body) }

        case (8, 9), (8, 11), (8, 15):
            note("← 8/\(subtype) setting written (status \(command.varints[100] ?? 0))")

        case (2, 17):
            // Find Phone from the band (docs/STAY-CONNECTED.md section 1).
            guard let ring = MiAuth.findPhoneRequest(command) else { return }
            note("← find phone: \(ring ? "ring" : "stop") \(hex(lastCommandBody))")
            if let id = target?.id { onFindPhone?(id, ring) }

        case (16, 3) where phoneLocation?() != nil:
            // The band asks where the phone is; answered only when the user turned that on.
            if let l = phoneLocation?() {
                sendCommand(MiAuth.gpsInfoCommand(at: l.at, latitude: l.latitude, longitude: l.longitude, altitude: l.altitude), encrypted: true)
                note("← 16/3 the band asks for the phone's location → sent")
            }

        default:
            // Things the band asks or reports that Freeband leaves unanswered (docs/CAPABILITIES.md 9.7).
            let known: [String: String] = [
                "16/3": "the band asks for the phone's location", "23/0": "the band asks for the phone's status",
                "23/17": "the band registers for phone usage", "4/1": "the band changed its watch face",
                "2/18": "the band acknowledged Find", "7/16": "the band asks for the app's icon",
            ]
            if let what = known["\(type)/\(subtype)"] {
                note("← \(type)/\(subtype) \(what) (not answered)")
            } else {
                note("← \(type)/\(subtype) not handled: \(hex(lastCommandBody, limit: 240))")
            }
        }
    }

    // MARK: watch faces

    private func sendFaceAction(_ action: MiWatchFace.Action) {
        guard active, !finishing, loggedIn, transport == .v2, keys != nil else { return }
        faceSession?.sending(action, sequence: seq)
        switch action {
        case .command(let command):
            sendCommand(command, encrypted: true)
        case .upload(let payload):
            send(MiFrame.encode(kind: MiFrame.kindData, seq: seq, payload: payload))
            seq &+= 1
        case .failed(let reason):
            return fail(inventorySession == nil ? .watchFace(reason) : .appInventory(reason))
        case .done:
            inventory = inventorySession?.result
            setupReturn = inventorySession?.setupReturn ?? faceSession?.setupReturn
            return finish()
        }
        updateFaceProgress()
    }

    private func updateFaceProgress() {
        if let session = inventorySession {
            faceDeadline?.schedule(deadline: .now() + .seconds(session.timeout))
            faceProgress = (session.status, 0)
            return
        }
        guard let session = faceSession else { return }
        faceDeadline?.schedule(deadline: .now() + .seconds(session.timeout))
        let percent = min(100, Int(100 * session.progress))
        let status = session.status
        if faceProgress?.percent != percent || faceProgress?.status != status {
            faceProgress = (status, percent)
        }
    }

    // MARK: activity files

    private func fetchNextFile() {
        guard active, fileStage == .fetching else { return }
        guard !fileQueue.isEmpty else {
            fileStage = .done
            currentFile = nil
            note("files done")
            finishSyncIfDone()
            return
        }
        let file = fileQueue.removeFirst()
        currentFile = file
        currentRetried = false
        requestCurrentFile()
    }

    private func requestCurrentFile() {
        guard let file = currentFile else { return }
        assembler = ActivityAssembler()
        sendCommand(MiAuth.activityFetchCommand(file.data), encrypted: true)
        armFileTimer()
    }

    /// 5 s per chunk; one retry, then the file is skipped for this sync. A Redmi Watch 5 Active can
    /// stop answering file requests on a connection, so the rest of the queue gets a fresh one.
    private func armFileTimer() {
        fileToken += 1
        let token = fileToken
        after(5, run) { [weak self] in
            guard let self, self.fileToken == token, self.fileStage == .fetching, let file = self.currentFile else { return }
            if !self.currentRetried {
                self.currentRetried = true
                self.note("file \(self.logID(file)) did not answer, retrying")
                self.requestCurrentFile()
                return
            }
            self.note("file \(self.logID(file)) skipped")
            self.advanceFileProgress()
            if self.fileQueue.isEmpty {
                self.fetchNextFile()
            } else {
                self.note("reconnecting for the \(self.fileQueue.count) remaining file(s)")
                self.reconnectForNextFile()
            }
        }
    }

    private func receiveActivityChunk(_ packet: Data) {
        guard mac == nil || loggedIn, fileStage == .fetching, let file = currentFile else { return }
        switch assembler.add(packet) {
        case .needMore:
            armFileTimer()
        case .complete(let data):
            fileToken += 1
            // A file opens with its own id. The Redmi Watch 5 Active answers earlier requests late,
            // so file the data under that id (as Gadgetbridge does), not under the one awaited;
            // that one is still owed, so its timer restarts.
            let got = ActivityFileID(data.prefix(7)) ?? file
            note("← file \(logID(got)), \(data.count) bytes")
            let queued = fileQueue.contains(got)
            fileQueue.removeAll { $0 == got }
            if receivedFiles.insert(got).inserted, let id = target?.id {
                onActivityFile?(id, got, data)
            }
            if got == file || queued { advanceFileProgress() }
            if got == file {
                fetchNextFile()
            } else {
                note("← file \(logID(got)) arrived while waiting for \(logID(file))")
                assembler = ActivityAssembler()
                armFileTimer()
            }
        case .failed(let reason):
            fileToken += 1
            note("file \(logID(file)) corrupt: \(reason)")
            advanceFileProgress()
            fetchNextFile()
        }
    }

    private func advanceFileProgress() {
        if let progress = fileProgress { fileProgress = (progress.done + 1, progress.total) }
    }

    /// A sync ends once its files are in and a heart-rate reading has arrived (or the limit hits).
    private func finishSyncIfDone(timedOut: Bool = false) {
        guard purpose == .sync, active, !finishing else { return }
        switch pulse.update(filesDone: fileStage == .done, valid: stats?.validPulse != nil, timedOut: timedOut) {
        case .wait: break
        case .finish: finish()
        case .stopStream: stopRealtime()
        case .armGrace:
            after(SyncPulse.grace, run) { [weak self] in self?.finishSyncIfDone(timedOut: true) }
        }
    }

    private func stopRealtime() {
        guard loggedIn, realtimeOn else { return }
        realtimeOn = false
        sendCommand(MiAuth.realtimeCommand(start: false), encrypted: true)
    }

    private func emit(_ draft: SampleDraft) {
        guard let id = target?.id else { return }
        onSample?(id, draft)
    }

    /// The band rejected this key: drop the session and start again with the next candidate.
    private func retryWithNextKey() {
        keyIndex += 1
        note("key did not match, trying key \(keyIndex + 1)")
        reconnect()
    }

    /// A fresh session for the rest of the file queue: a Redmi Watch 5 Active can stop answering file
    /// requests on a connection. A skipped file stays on the device, unacknowledged (docs/ACTIVITY.md
    /// 2.6), and comes with the next sync.
    private func reconnectForNextFile() {
        fileToken += 1
        let token = fileToken
        currentFile = nil
        realtimeOn = false
        reconnect()
        // The start timeout only covers the first connection; the next file request moves the token.
        after(20, run) { [weak self] in
            guard let self, self.fileToken == token else { return }
            self.fail(.timeout)
        }
    }

    /// Drops the session and opens a new one within the same run; sync state is kept.
    private func reconnect() {
        if let p = peripheral {
            unsubscribe(p)
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        resetConnection()
        let thisRun = run
        after(1.0, thisRun) { [weak self] in self?.locate(thisRun) }
    }

    /// Return a healthy V2 channel to the hold only after reporting the original purpose.
    private func finish() {
        guard active, !finishing else { return }
        finishing = true
        stopRealtime()
        let thisRun = run
        after(0.4, thisRun) { [weak self] in
            guard let self, self.active else { return }
            let outcome: Outcome = self.mac?.bind?.outcome ?? (self.authed || self.bindProbeAnswered ? self.completion() : .failed(.notRead))
            let keep = outcome == .complete && self.canKeepSession(for: self.holdTarget, work: self.purpose)
            if !keep { self.release() }
            self.lastCompletedToken = thisRun
            switch outcome {
            case .complete: self.stage = .done
            case .partial(let reason): self.stage = .partial(reason)
            case .failed(let error): self.stage = .failed(error.message)
            }
            self.note("result: \(outcome.label)")
            self.lastOutcome = outcome
            if let id = self.target?.id { self.onFinish?(id, outcome) }
            guard self.run == thisRun else { return }
            if keep, let hold = self.holdTarget, self.target?.hasSamePairing(as: hold) == true {
                self.run += 1
                self.purpose = .hold
                self.finishing = false
                self.fileStage = .idle
                self.stage = .reading
                self.holdFailures = 0
                if self.holdState != .connected { self.holdState = .connected }
                self.note("returned to held session")
            } else {
                if keep { self.release() }
                self.resumeHold()
            }
        }
    }

    /// An authenticated session: complete unless it was a sync whose file list never came or
    /// whose files did not all arrive (skipped, corrupt, or cut off by the time limit or a stop).
    private func completion() -> Outcome {
        if case .notification = purpose, !receipt.confirmed {
            return .partial(String(localized: "Sent without confirmation. Check the band before retrying."))
        }
        if case .inventory = purpose, inventorySession?.confirmed != true {
            return .failed(.appInventory(String(localized: "No confirmation from the band. Refresh the list.")))
        }
        if purpose.face != nil, faceSession?.confirmed != true {
            return .failed(.watchFace(String(localized: "The band did not confirm the watch face.")))
        }
        guard purpose == .sync else { return .complete }
        if fileListMissing || fileStage == .idle || fileStage == .listingToday || fileStage == .listingPast {
            return .partial(String(localized: "Couldn't get the file list. Records come with the next sync.", comment: "Partial sync"))
        }
        let total = requestedFiles.count
        let received = receivedFiles.intersection(requestedFiles).count
        if received < total {
            return .partial(String(localized: "\(received) of \(total) files received. The rest come with the next sync.", comment: "Partial sync"))
        }
        return .complete
    }

    private func fail(_ error: LinkError) {
        guard active, !finishing else { return }
        var error = error
        if let server = mac?.server {
            mac?.server = nil
            server.pending?.reply.resume(throwing: error)
            server.pending = nil
            resetConnection()
            if server.ready { server.interrupted(error) }
        }
        if var bind = mac?.bind, let out = bind.interrupted(by: error) {
            mac?.bind = bind
            macPairingStatus = out.status
            if case .failed(let ended)? = bind.outcome { error = ended }
        } else if mac != nil, error == .notBound {
            macPairingStatus = error.message
        }
        note("error: \(error.code)")
        if purpose == .hold {
            holdFailed(error)
            return
        }
        if authed, purpose == .sync {
            // Files already stored still need their records sent, so end as a partial sync.
            realtimeOn = false
            finish()
            return
        }
        release()
        lastCompletedToken = run
        stage = .failed(error.message)
        lastOutcome = .failed(error)
        if let id = target?.id { onFinish?(id, .failed(error)) }
        resumeHold()
    }

    /// Hands the channel back to Mi Fitness.
    private func release() {
        if case .notification = purpose { purpose = .notification(Data()) }
        sentFrames.removeAll()
        active = false
        faceDeadline?.cancel()
        faceDeadline = nil
        faceSession = nil
        inventorySession = nil
        pendingStart = nil
        writeQueue = []
        if central.isScanning { central.stopScan() }
        if let p = peripheral {
            unsubscribe(p)
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        note("channel released")
    }

    /// Notifications off on every characteristic this connection turned them on for.
    private func unsubscribe(_ p: CBPeripheral) {
        let subscribed = [rx].compactMap { $0 } + Array(v1Characteristics.values)
        for characteristic in subscribed where characteristic.isNotifying {
            p.setNotifyValue(false, for: characteristic)
        }
    }

    /// Forgets everything tied to one connection: characteristics, framing state, session keys.
    private func resetConnection() {
        rx = nil
        tx = nil
        buffer = []
        writeQueue = []
        seq = 0
        sentFrames = [:]
        keys = nil
        phoneNonce = Data()
        transport = .v2
        v1Characteristics = [:]
        v1Channels = [:]
        sliceTimers = [:]
        loggedIn = false
        linkUp = false
    }

    // MARK: frames

    private func sendCommand(_ protobuf: Data, encrypted: Bool) {
        if transport == .v1 {
            // The V1 channel encrypts once the watch has accepted the login, which is exactly when
            // callers pass `encrypted: true`.
            v1Step(Self.v1CommandWrite) { $0.send(protobuf) }
            return
        }
        var body = protobuf
        if encrypted, let keys { body = MiCrypto.ctr(key: keys.encryptionKey, protobuf) }
        let payload = Data([0x01, encrypted ? 0x02 : 0x01]) + body
        let frame = MiFrame.encode(kind: MiFrame.kindData, seq: seq, payload: payload)
        sentFrames[seq] = frame
        send(frame)
        seq &+= 1
    }

    private func send(_ frame: Data) {
        guard let p = peripheral, let tx else { return }
        let size = max(20, p.maximumWriteValueLength(for: .withoutResponse))
        var offset = 0
        while offset < frame.count {
            writeQueue.append((frame.subdata(in: offset..<min(offset + size, frame.count)), tx))
            offset += size
        }
        pump()
    }

    private func pump() {
        guard let p = peripheral else { return }
        while !writeQueue.isEmpty, p.canSendWriteWithoutResponse {
            let next = writeQueue.removeFirst()
            p.writeValue(next.value, for: next.characteristic, type: .withoutResponse)
        }
    }

    private func receive(_ chunk: Data) {
        guard active else { return }
        buffer.append(contentsOf: chunk)
        for packet in MiFrame.drain(&buffer) {
            guard active else { return }
            switch packet.kind {
            case MiFrame.kindSessionConfig:
                if let server = mac?.server {
                    if !server.ready {
                        server.ready = true
                        server.progress(String(localized: "Waiting for the band. Approve the Bluetooth request if asked."))
                        sendServerRequest()
                    }
                } else if mac?.bind != nil {
                    macBind { $0.start() }
                } else if purpose == .bindProbe {
                    startBindProbe()
                } else if phoneNonce.isEmpty {
                    startAuth()
                }
            case MiFrame.kindData:
                send(MiFrame.encode(kind: MiFrame.kindAck, seq: packet.seq, payload: Data()))
                decode(packet)
            case MiFrame.kindAck:
                if case .notification = purpose, receipt.receive(packet.seq) {
                    sentFrames[packet.seq] = nil
                    finish()
                    continue
                }
                guard !finishing, faceSession?.pendingSequence == packet.seq else { continue }
                if let next = faceSession?.acknowledge(packet.seq) {
                    sendFaceAction(next)
                } else {
                    note("watch face: last part acknowledged, waiting for 4/5")
                    updateFaceProgress()
                }
            case MiFrame.kindNack:
                if inventorySession?.finishWithoutLauncher() == true {
                    return sendFaceAction(.done)
                }
                if inventorySession != nil {
                    return fail(.appInventory(String(localized: "The band rejected the app request.")))
                }
                if faceSession != nil {
                    return fail(.watchFace(String(localized: "The band rejected a Bluetooth frame. Check the watch face on the band.")))
                }
                // The NACK carries the seq the device expects next: resend what was sent from there
                // on, as Gadgetbridge's SPP path does (XiaomiSppProtocolV2.onNack; its BLE path only logs).
                let resend = MiFrame.resendSeqs(next: seq, nack: packet.seq)
                note(resend.isEmpty ? "← NACK \(packet.seq), nothing pending" : "← NACK \(packet.seq), resending \(resend.count)")
                for s in resend {
                    if let frame = sentFrames[s] { send(frame) }
                }
            default:
                break
            }
        }
    }

    private func decode(_ packet: MiFrame.Packet) {
        guard packet.payload.count >= 2 else { return }
        let channel = packet.payload[0] & 0x0F
        let opcode = packet.payload[1]
        var body = Data(packet.payload.dropFirst(2))
        if opcode == 2 {
            guard let keys else { return }
            body = MiCrypto.ctr(key: keys.decryptionKey, body)
        }
        if channel == 5 {
            receiveActivityChunk(body)
            return
        }
        guard channel == 1 else { return }
        handleCommandBytes(body)
    }

    /// One protobuf Command from the band, over either channel.
    private func handleCommandBytes(_ body: Data) {
        guard let command = PBMessage(body) else { return }
        if let server = mac?.server {
            guard server.ready, let request = server.pending, command.varints[1] == MiBind.commandType,
                  command.varints[2] == request.id else { return }
            server.pending = nil
            macBindTimer += 1
            request.reply.resume(returning: command)
            return
        }
        lastCommandBody = body
        if let mac {
            let type = command.varints[1] ?? 0
            if mac.bind != nil {
                // Not logged in: a probe or a pairing reads the band's bind replies and nothing else.
                if type == MiBind.commandType { macBind { $0.receive(body) } }
                return
            }
            guard MacLogin.mayProcess(type: type, loggedIn: loggedIn) else {
                note("← \(type)/\(command.varints[2] ?? 0) before the login, not read")
                return
            }
        }
        if purpose == .bindProbe, command.varints[1] == 1 { return bindProbeReply(body) }
        if purpose == .hold, authed {
            // What the band sends on its own while the session is idle (docs/STAY-CONNECTED.md section 6).
            note("← held \(command.varints[1] ?? 0)/\(command.varints[2] ?? 0), \(body.count) bytes")
        }
        if command.varints[1] == 2, command.varints[2] == 110 {
            // Unknown everywhere (docs/CAPABILITIES.md §16); keep the bytes for decoding later.
            note("← 2/110 \(body.count) bytes" + (mac == nil ? ": \(body.map { String(format: "%02x", $0) }.joined())" : ""))
        }
        handle(command)
    }

    // MARK: V1 (docs/BLE-V1.md)

    /// Runs one step of a V1 channel: writes what it returns to the same characteristic, then acts
    /// on its events. The channel is stored back first, since an event can send more.
    private func v1Step(_ uuid: CBUUID, _ step: (inout MiV1Channel) -> MiV1Channel.Output) {
        guard var channel = v1Channels[uuid], let characteristic = v1Characteristics[uuid] else { return }
        // iOS may settle the MTU after discovery; a chunked message in flight keeps its own slice size.
        if let p = peripheral { channel.maxWrite = p.maximumWriteValueLength(for: .withoutResponse) }
        let out = step(&channel)
        v1Channels[uuid] = channel
        for value in out.writes {
            if !authed { note("→ \(uuid.uuidString) \(hex(value))") }
            writeQueue.append((value, characteristic))
        }
        pump()
        armSliceTimer(uuid)
        for event in out.events where active { v1Handle(event, from: uuid) }
    }

    private func v1Handle(_ event: MiV1Channel.Event, from uuid: CBUUID) {
        switch event {
        case .message(let body):
            switch uuid {
            case Self.v1Activity: receiveActivityChunk(body)
            case Self.v1CommandRead, Self.v1CommandWrite: handleCommandBytes(body)
            default: note("← \(uuid.uuidString) \(body.count) bytes, not used")
            }
        case .acknowledged(let accepted):
            if !accepted {
                note("← \(uuid.uuidString) refused a message")
            } else if purpose == .hold, authed {
                // Whether the band took what the phone sent on the held session (docs/STAY-CONNECTED.md section 7).
                note("← \(uuid.uuidString) acknowledged")
            }
        case .undecryptable(let count):
            note("← \(uuid.uuidString) \(count) bytes didn't decrypt")
        case .unexpected(let what):
            note("← \(uuid.uuidString) \(what)")
        }
    }

    /// A V1 chunked message that stops partway: ask for the missing slices every 5 s until it is
    /// complete (docs/BLE-V1.md section 7).
    private func armSliceTimer(_ uuid: CBUUID) {
        guard v1Channels[uuid]?.isReceiving == true else {
            sliceTimers[uuid] = nil
            return
        }
        sliceTimerSerial += 1
        let serial = sliceTimerSerial
        sliceTimers[uuid] = serial
        after(5, run) { [weak self] in
            guard let self, self.active, self.sliceTimers[uuid] == serial else { return }
            self.note("← \(uuid.uuidString) slices missing, asking again")
            self.v1Step(uuid) { $0.requestMissing() }
        }
    }

    /// Up to `limit` bytes as hex, for the log.
    static func hexPrefix(_ data: Data, limit: Int = 48) -> String {
        let shown = data.prefix(limit).map { String(format: "%02x", $0) }.joined()
        return data.count > limit ? "\(shown)… (\(data.count) bytes)" : shown
    }

    /// Bytes for the log. A Mac session logs how many there are, never which (docs/BIND.md section 11.3).
    private func hex(_ data: Data, limit: Int = 48) -> String {
        mac == nil ? Self.hexPrefix(data, limit: limit) : "(\(data.count) bytes)"
    }

    /// A file's id for the log. It carries the time of the record, so a Mac session leaves it out.
    private func logID(_ file: ActivityFileID) -> String {
        mac == nil ? file.hex : "(id not logged)"
    }

    // MARK: helpers

    private func after(_ seconds: TimeInterval, _ thisRun: Int, _ work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self, self.run == thisRun else { return }
            work()
        }
    }

    /// Adds a line to the log Diagnostics shows. It runs across sessions (a held session's lines
    /// stay after a sync), newest last.
    func note(_ text: String) {
        log.append("\(Date().formatted(date: .omitted, time: .standard))  \(text)", limit: Self.logLimit)
    }

    /// "write-without-response, notify": what a characteristic allows, for the log.
    static func propertyNames(_ properties: CBCharacteristicProperties) -> String {
        let names: [(CBCharacteristicProperties, String)] = [
            (.broadcast, "broadcast"), (.read, "read"), (.writeWithoutResponse, "write-without-response"),
            (.write, "write"), (.notify, "notify"), (.indicate, "indicate"),
            (.authenticatedSignedWrites, "signed-write"), (.extendedProperties, "extended"),
            (.notifyEncryptionRequired, "notify-encrypted"), (.indicateEncryptionRequired, "indicate-encrypted"),
        ]
        let present = names.filter { properties.contains($0.0) }.map(\.1)
        return present.isEmpty ? "none" : present.joined(separator: ", ")
    }

    static func message(for state: CBManagerState) -> String {
        switch state {
        case .poweredOff: return String(localized: "Bluetooth is off. Turn it on in Control Centre.")
        case .unauthorized: return String(localized: "Monoband can't use Bluetooth. Allow it in Settings › Monoband.")
        case .unsupported: return String(localized: "This device doesn't support Bluetooth LE.")
        default: return String(localized: "Bluetooth isn't ready. Try again in a moment.")
        }
    }
}

// MARK: - Mac: login replies and the bind, without I/O (docs/BIND.md section 11)

extension BandLink {
    /// What a Mac session makes of the band's replies to a login (docs/BIND.md sections 6 and 11.3).
    enum MacLogin {
        static let errorNotBound: UInt64 = 4

        enum Reply: Equatable {
            /// Subtype 26 with the band's random and proof: step 3 comes next.
            case challenge
            /// Subtype 27 accepted. `explicit` is false when the reply carried no result at all.
            case confirmed(explicit: Bool)
            case failed(LinkError)
            /// Not a reply this connection waits for.
            case ignored
        }

        static func classify(_ command: PBMessage, keysDerived: Bool, loggedIn: Bool) -> Reply {
            guard command.varints[1] == MiAuth.commandTypeAuth, let subtype = command.varints[2],
                  subtype == MiAuth.subtypeNonce || subtype == MiAuth.subtypeAuth, !loggedIn else { return .ignored }
            let account = command.message(3)
            if let code = account?.varints[3], code != 0 {
                return .failed(code == errorNotBound ? .notBound : .loginRejected(code: code))
            }
            if subtype == MiAuth.subtypeNonce {
                guard let verify = account?.message(31), verify.blobs[1] != nil, verify.blobs[2] != nil else {
                    return .failed(.bandHeldByMiFitness)
                }
                return .challenge
            }
            guard keysDerived else { return .ignored }
            guard let result = account?.message(33)?.varints[1] else { return .confirmed(explicit: false) }
            return result != 0 ? .confirmed(explicit: true) : .failed(.loginRejected(code: nil))
        }

        /// Until a connection's login is confirmed, only account commands are read.
        static func mayProcess(type: UInt64, loggedIn: Bool) -> Bool {
            loggedIn || type == MiAuth.commandTypeAuth
        }
    }

    /// A probe or a local bind from a Mac: `MiBind.Machine` plus what a session needs around it
    /// (docs/BIND.md sections 11.4 and 11.5): the words for the user, how long to wait for the
    /// band, and how the attempt ended. A status never carries the band's address, serial, id or key.
    struct MacBind {
        enum Mode { case probe, pair }

        struct Output {
            /// Plaintext commands to write, in order.
            var writes: [Data] = []
            var status: String
            /// Seconds to wait for the band's next reply.
            var wait: TimeInterval?
            /// Only with the band's confirmation of the last step.
            var bound: MiBind.Bound?
        }

        static let probeConfig = MiBind.Config(userID: "freeband-probe", appDeviceID: "freeband-probe", deviceName: "")
        static let connecting = "Connecting to the band…"
        static let invalidConfig = "The pairing did not start: the user id and the app device id must each be 1 to 64 bytes."
        static let oobCode: UInt64 = 2
        /// The vendor app's waits for steps 2, 6 and 8, and for step 4 (docs/BIND.md section 4).
        static let replyWait: TimeInterval = 15
        static let verifyWait: TimeInterval = 20
        /// For steps 4 and 6 when the band wants its button or a code.
        static let userWait: TimeInterval = 30

        let mode: Mode
        var expectedAddress: String?
        private var machine: MiBind.Machine
        /// Phone commands written: 1 after step 1, 2 after step 3, 3 after step 5, 4 after step 7.
        private(set) var sent = 0
        /// How it ended; nil while it runs.
        private(set) var outcome: Outcome?

        init(mode: Mode, machine: MiBind.Machine) {
            self.mode = mode
            self.machine = machine
        }

        init?(mode: Mode, config: MiBind.Config) {
            guard let machine = MiBind.Machine(config: config) else { return nil }
            self.init(mode: mode, machine: machine)
        }

        /// Step 1 is out and the end is open: the bind's own waits apply.
        var isUnderway: Bool { sent > 0 && outcome == nil }

        private var needsUser: Bool {
            [Self.oobCode, MiBind.oobButton].contains(machine.info?.oobMode ?? 0)
        }

        mutating func start() -> Output? {
            guard sent == 0, outcome == nil else { return nil }
            sent = 1
            return Output(writes: [machine.start()], status: "Asking the band how it pairs…", wait: Self.replyWait)
        }

        /// One plaintext account command from the band. nil: not a reply the bind waits for.
        mutating func receive(_ command: Data) -> Output? {
            guard isUnderway else { return nil }
            switch machine.receive(command) {
            case .ignored:
                return nil
            case .send(let next, let confirmOnBand):
                if sent == 1, let expectedAddress, machine.info.flatMap({ BandKey.address($0.mac) }) != expectedAddress {
                    return end(.failed(.pairingFailed), "The Bluetooth address does not match. Check the band and scan again.")
                }
                let oob = machine.info?.oobMode ?? 0
                guard mode == .pair else {
                    return end(.complete, "Probe: the band offers local pairing (APP_LOCAL), \(Self.confirmation(oob)). The probe sent nothing more.")
                }
                sent += 1
                switch sent {
                case 2:
                    return Output(writes: [next], status: "The band offers local pairing. \(prompt(oob))",
                                  wait: needsUser ? Self.userWait : Self.verifyWait)
                case 3:
                    let status = confirmOnBand ? "Keys exchanged. Confirm the pairing on the band if it still asks."
                        : "Keys exchanged. Waiting for the band to confirm…"
                    return Output(writes: [next], status: status, wait: needsUser ? Self.userWait : Self.replyWait)
                default:
                    return Output(writes: [next], status: "The band confirmed. Finishing…", wait: Self.replyWait)
                }
            case .bound(let bound):
                outcome = .complete
                return Output(status: "Paired with the band. Connect again to log in with the new key.", bound: bound)
            case .failed(let failure, let tellBand):
                let reason = Self.explain(failure)
                guard mode == .pair else {
                    if case .unexpectedReply = failure { return end(.failed(.pairingInconclusive), "Inconclusive: \(reason)") }
                    return end(.complete, "Probe: \(reason)")
                }
                return end(.failed(.pairingFailed), "\(reason) No key was saved.", writes: [tellBand].compactMap { $0 })
            }
        }

        mutating func timedOut() -> Output? {
            guard isUnderway else { return nil }
            return stop("The band did not answer in time.", early: .failed(mode == .probe ? .pairingInconclusive : .pairingFailed))
        }

        /// The user gave up. Nothing is written: the sources have no packet for that (docs/BIND.md section 11.5).
        mutating func cancelled() -> Output? {
            guard outcome == nil else { return nil }
            return stop("Stopped by the user.", early: .failed(.notRead))
        }

        /// The link failed under the bind.
        mutating func interrupted(by error: LinkError) -> Output? {
            guard outcome == nil else { return nil }
            return stop(sent == 0 ? error.message : "The connection ended (\(error.code)).", early: .failed(error))
        }

        mutating func unsupportedChannel() -> Output? {
            guard outcome == nil else { return nil }
            return end(.failed(.channelUnavailable),
                       "This band uses the older channel (V1). Local pairing is written for V2 bands; no pairing command was sent.")
        }

        /// An end without the band's word. Once step 5 is out the band has this Mac's proof, so what
        /// it kept is not known: `early` holds only before that.
        private mutating func stop(_ reason: String, early: Outcome) -> Output {
            switch (mode, sent) {
            case (_, 0):
                return end(early, "\(reason) No pairing command was sent.")
            case (.probe, _):
                return end(early, "Inconclusive: \(reason) The band did not say how it pairs.")
            case (.pair, 1), (.pair, 2):
                return end(early, "\(reason) The band did not get this Mac's proof, so no pairing was made. No key was saved.")
            case (.pair, 3):
                return end(.failed(.pairingInconclusive),
                           "Inconclusive: \(reason) The band has this Mac's proof but did not confirm. No key was saved. Look at the band: if it shows no new pairing, pair again.")
            case (.pair, _):
                return end(.failed(.pairingInconclusive),
                           "Inconclusive: \(reason) The last step was sent and the band's answer did not arrive. The band may have kept a pairing whose key this Mac does not have. No key was saved.")
            }
        }

        private mutating func end(_ outcome: Outcome, _ status: String, writes: [Data] = []) -> Output {
            self.outcome = outcome
            return Output(writes: writes, status: status)
        }

        private func prompt(_ oob: UInt64) -> String {
            switch oob {
            case MiBind.oobButton: return "Confirm the pairing on the band now."
            case Self.oobCode:
                return machine.config.dynamicCode.isEmpty
                    ? "The band uses a code and none was entered: trying without one, as the vendor app does."
                    : "The band uses a code: using the one that was entered."
            default: return "Exchanging keys…"
            }
        }

        private static func confirmation(_ oob: UInt64) -> String {
            switch oob {
            case MiBind.oobButton: return "confirmed with a button on the band (BUTTON_CONFIRM)"
            case oobCode: return "confirmed with a code (DYNAMIC_CODE)"
            default: return "with no confirmation step (NO_OOB)"
            }
        }

        static func explain(_ failure: MiBind.Failure) -> String {
            switch failure {
            case .alreadyBound:
                return "The band is already paired with a phone or an app (HAVE_BOUND). Monoband does not unpair or reset a band: use the key of that pairing."
            case .serverBindRequired:
                return "The band requires Xiaomi’s server (SERVER_PSK). Choose Pair with Xiaomi for first setup, or use an existing pairing key."
            case .unsupportedVerifyMode(let mode):
                return "The band asks for a way to pair that Monoband does not know (verify mode \(mode))."
            case .unsupportedOOB(let mode):
                return mode == 1 ? "The band wants two numbers compared (NUMERIC_COMPARISON), which Monoband cannot do."
                    : "The band asks for a confirmation that Monoband does not know (mode \(mode))."
            case .rejectedOnBand:
                return "The pairing was declined on the band, or the band's prompt ran out."
            case .bandProofMismatch:
                return "The band's proof did not match. If the band shows a code, enter it and pair again."
            case .unexpectedReply(let step):
                return "The band's answer to command \(step) was not understood."
            case .band(let code, let step):
                switch code {
                case 5: return "The band answered command \(step) with SERVER_ERROR (account error 5). That alone does not show that the band needs the vendor's server."
                case MiBind.errorVerify: return "The band did not accept the proof (VERIFY_ERROR). If the band shows a code, enter it and pair again."
                case 8: return "The band was in the middle of another pairing (STATE_NOT_MATCH). Connect again and start over."
                case 10: return "Too many devices are connected to the band (CONNECTION_REACH_LIMIT). Disconnect one and try again."
                default:
                    let names: [UInt64: String] = [0: "NO_ERROR", 2: "INFO_MISSING", 3: "INVALID_PARAM", 4: "NO_BOUND", 9: "USER_CHANGED", 100: "UNKNOWN"]
                    return "The band refused command \(step) (\(names[code] ?? "a code Monoband does not know"), account error \(code))."
                }
            }
        }
    }
}

extension BandLink: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        bluetooth = central.state
        if central.state == .poweredOn, let start = pendingStart {
            pendingStart = nil
            start()
        } else if active, central.state != .poweredOn, central.state != .unknown, central.state != .resetting {
            fail(.bluetooth(central.state))
        } else if central.state == .poweredOn {
            // Bluetooth is back on: a held session waiting for it opens again.
            resumeHold()
        }
    }

    /// iOS relaunched the app in the background for the held session (docs/STAY-CONNECTED.md
    /// section 3). The session keys died with the old process, so the hold starts over when
    /// AppModel sets it again at launch.
    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        let restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral]) ?? []
        note("restored by iOS with \(restored.count) band(s)")
        let saved = holdTarget.flatMap { $0.pairedPeripheral ?? Self.savedPeripheral($0.id) }
        for p in restored {
            if p.identifier == saved {
                self.restored = p
                p.delegate = self
            } else {
                central.cancelPeripheralConnection(p)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard active, stage == .searching, let target else { return }
        let serviceData = advertisementData[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data]
        if let expected = mac?.server?.transferAddress {
            let connectable = (advertisementData[CBAdvertisementDataIsConnectable] as? NSNumber)?.boolValue != false
            let address = serviceData?[Self.fe95].flatMap(Self.beaconMAC)
            switch ServerChannel.match(selected: target.id, expected: expected, found: peripheral.identifier,
                                       advertised: address, connectable: connectable) {
            case .ignore: return
            case .changed: return fail(.transferMismatch)
            case .connect: return connect(peripheral)
            }
        }
        let advertisedName = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        var match = nameMatches(advertisedName)
        if !match, let beacon = serviceData?[Self.fe95], let mac = Self.beaconMAC(beacon),
           let wanted = target.mac?.uppercased().filter(\.isHexDigit) {
            match = mac == wanted
        }
        guard match else { return }
        note("found advertising (\(RSSI) dBm)")
        connect(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard active, peripheral === self.peripheral, stage == .connecting else { return }
        startDiscovery(peripheral)
    }

    private func startDiscovery(_ peripheral: CBPeripheral) {
        stage = .authenticating
        note("connected")
        connectedOnce = true
        linkUp = true
        mac?.server?.progress(String(localized: "Bluetooth connected. Opening the band’s pairing channel…"))
        if purpose == .hold {
            // The held session's time limit, from the connection (begin explains why).
            let thisRun = run
            after(25, thisRun) { [weak self] in
                guard let self, self.active, !self.authed else { return }
                self.fail(.timeout)
            }
        }
        peripheral.discoverServices([Self.fe95])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard active, peripheral === self.peripheral, stage == .connecting else { return }
        fail(.connectionFailure(error))
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        // A failed connect comes through didFailToConnect, so a disconnect before this connection
        // was up belongs to an earlier one.
        guard active, peripheral == self.peripheral, !isStale(peripheral) else { return }
        fail(.connectionFailure(error, disconnected: true))
    }
}

extension BandLink: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard active, !isStale(peripheral) else { return }
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.fe95 }) else {
            fail(.channelUnavailable)
            return
        }
        // Every characteristic, not only 005E/005F, so the log shows which channel a band offers.
        peripheral.discoverCharacteristics(nil, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard active, !isStale(peripheral) else { return }
        let found = service.characteristics ?? []
        if let error { note("FE95 characteristics: \(error.localizedDescription)") }
        if !authed {
            // What the band offers, once per sync (a reconnect for the next file doesn't repeat it).
            note("FE95 has \(found.count) characteristic(s)")
            for characteristic in found {
                note("  \(characteristic.uuid.uuidString): \(Self.propertyNames(characteristic.properties))")
            }
        }
        rx = found.first { $0.uuid == Self.rxUUID }
        tx = found.first { $0.uuid == Self.txUUID }
        if let rx, tx != nil {
            transport = .v2
            if rx.isNotifying { startSession() }
            else { peripheral.setNotifyValue(true, for: rx) }
            return
        }
        if case .inventory = purpose {
            return fail(.appInventory(String(localized: "Package management requires Band 10 Pro Global 3.201.026.")))
        }
        if purpose.face != nil {
            return fail(.watchFace(String(localized: "Watch faces require a Band 10 Pro with Bluetooth V2.")))
        }
        // No V2: the older V1 channel, with notifications on 0051/0052/0053, and 0055 when the band
        // has it (docs/BLE-V1.md section 4).
        guard Self.v1UUIDs.allSatisfy({ uuid in found.contains { $0.uuid == uuid } }) else {
            fail(.channelUnavailable)
            return
        }
        transport = .v1
        if mac?.server != nil { return fail(.channelUnavailable) }
        if mac?.bind != nil {
            macBind { $0.unsupportedChannel() }
            return
        }
        if purpose == .bindProbe {
            note("bind probe: this band uses the older channel (V1); the probe is written for V2 bands")
            finish()
            return
        }
        let maxWrite = peripheral.maximumWriteValueLength(for: .withoutResponse)
        note("BLE V1 channel, \(maxWrite)-byte writes")
        for uuid in Self.v1SubscribeOrder {
            guard let characteristic = found.first(where: { $0.uuid == uuid }) else { continue }
            v1Characteristics[characteristic.uuid] = characteristic
            v1Channels[characteristic.uuid] = MiV1Channel(maxWrite: maxWrite)
            peripheral.setNotifyValue(true, for: characteristic)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard active, !isStale(peripheral) else { return }
        switch transport {
        case .v2:
            guard characteristic.uuid == Self.rxUUID, isSubscribed(characteristic, rx) else { return }
            if error != nil {
                fail(.channelRefused)
            } else if characteristic.isNotifying, keys == nil {
                // keys, not `authed`: a reconnect for the next file keeps `authed` but drops the keys.
                startSession()
            }
        case .v1:
            guard let known = v1Characteristics[characteristic.uuid], isSubscribed(characteristic, known) else { return }
            if let error {
                note("\(characteristic.uuid.uuidString) notifications refused: \(error.localizedDescription)")
                guard characteristic.uuid == Self.v1Upload else {
                    fail(.channelRefused)
                    return
                }
                // 0055 is optional: carry on without it.
                v1Characteristics[Self.v1Upload] = nil
                v1Channels[Self.v1Upload] = nil
            }
            if v1Characteristics.values.allSatisfy(\.isNotifying), keys == nil, phoneNonce.isEmpty {
                // V1 has no SessionConfig: authentication starts once every subscription is on.
                stage = .authenticating
                startAuth()
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard active, !isStale(peripheral), let value = characteristic.value else { return }
        switch transport {
        case .v2:
            if characteristic.uuid == Self.rxUUID, isSubscribed(characteristic, rx) { receive(value) }
        case .v1:
            guard active, let known = v1Characteristics[characteristic.uuid], isSubscribed(characteristic, known) else { return }
            // Every value until the watch accepts the login, to debug the handshake.
            if !authed { note("← \(characteristic.uuid.uuidString) \(hex(value))") }
            v1Step(characteristic.uuid) { $0.receive(value) }
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        guard active, !isStale(peripheral) else { return }
        pump()
    }
}
