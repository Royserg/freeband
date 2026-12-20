import Foundation

/// What the user asked a band session to do.
enum MacAction: Equatable {
    /// Asks the band how it would pair, without a key.
    case probe
    case pair
    case check, live, sync
    /// A check with a key that is not stored yet.
    case verifyKey
    case setClock
    case findBand(start: Bool)
    case notify
    case readSettings, writeSetting
    case watchFace(PixelFace)
    case checkQuickApps

    var catalog: BandCatalog? {
        switch self {
        case .watchFace: return .watchFaces
        case .checkQuickApps: return .nativeApps
        default: return nil
        }
    }

    var face: PixelFace? {
        if case .watchFace(let face) = self { return face }
        return nil
    }

    var isPairing: Bool { self == .probe || self == .pair }

    /// Sends a command and ends: the band gives no answer that says it acted.
    var isCommand: Bool {
        switch self {
        case .setClock, .findBand, .notify, .writeSetting: return true
        case .probe, .pair, .check, .live, .sync, .verifyKey, .readSettings, .watchFace, .checkQuickApps: return false
        }
    }

    /// For the diagnostics text.
    var label: String {
        switch self {
        case .probe: return "probe"
        case .pair: return "pair"
        case .check: return "check"
        case .live: return "live"
        case .sync: return "sync"
        case .verifyKey: return "verify key"
        case .setClock: return "set clock"
        case .findBand(let start): return start ? "find band" : "stop find band"
        case .notify: return "notification"
        case .readSettings: return "read settings"
        case .writeSetting: return "write setting"
        case .watchFace: return "watch face"
        case .checkQuickApps: return "check Quick Apps"
        }
    }
}

/// What a session did, counted by the app while it ran. The link's outcome alone does not say
/// it: a check or a live session ends as complete at its time limit with nothing read, and a
/// complete sync says that the band sent the files, not that this Mac stored them.
struct MacSessionFacts: Equatable {
    /// The user ended the session.
    var stopped = false
    /// A battery level arrived.
    var battery = false
    /// Live statistics arrived.
    var stats = false
    var readingsStored = 0
    var filesStored = 0
    /// Files, readings or the final save that the history did not take.
    var storeFailures = 0
    /// False when the history store did not open, so nothing can be stored.
    var historyOpen = true
    /// Health monitoring settings the band returned.
    var settingsReturned = 0
    /// `BandLink.macPairingStatus` at the end of a probe or a pairing.
    var status = ""
    var quickAppSummary: String?
}

/// How a session ended, in words for the user.
struct MacVerdict: Equatable {
    enum Tone: Equatable { case good, info, warning, error }

    let tone: Tone
    let title: String
    let detail: String
}

/// Decisions of the Mac app that need no Bluetooth, no Keychain and no view (tests: macos/tests/app).
enum MacAppLogic {
    /// The record to keep after the band confirmed a login with `record.keys[keyIndex]`: that key first.
    static func confirmed(_ record: MacCredentials.Record, keyIndex: Int) -> MacCredentials.Record {
        guard keyIndex > 0, record.keys.indices.contains(keyIndex) else { return record }
        var keys = record.keys
        keys.insert(keys.remove(at: keyIndex), at: 0)
        return MacCredentials.Record(keys: keys, appDeviceID: record.appDeviceID)
    }

    /// The record after the band confirmed a local pairing: the new key first, with its app device
    /// id. The keys stored before stay behind it, because it is not known that a band drops its
    /// earlier pairing (docs/BIND.md section 7), and a key from the vendor app cannot be made again.
    static func bound(_ result: MiBind.Bound, replacing old: MacCredentials.Record?) -> MacCredentials.Record {
        let earlier = (old?.keys ?? []).filter { $0 != result.authKey }
        return MacCredentials.Record(keys: [result.authKey] + earlier, appDeviceID: result.appDeviceID)
    }

    static func verdict(_ action: MacAction, _ outcome: BandLink.Outcome, _ facts: MacSessionFacts) -> MacVerdict {
        if action.isPairing { return pairingVerdict(action, outcome, facts) }
        let reads = action == .check || action == .live || action == .sync || action == .verifyKey
        let storage = reads ? stored(action, facts) : ""
        switch outcome {
        case .failed(.notRead) where facts.stopped:
            return MacVerdict(tone: .info, title: "Stopped", detail: "The session ended before the band was read.")
        case .failed(let error):
            return MacVerdict(tone: .error, title: failureTitle(error), detail: join(message(for: error), storage))
        case .partial(let reason):
            return MacVerdict(tone: .warning, title: facts.stopped ? "Stopped" : "Partly done", detail: join(reason, storage))
        case .complete:
            let ended = complete(action, facts)
            guard reads else { return ended }
            if facts.storeFailures > 0 {
                return MacVerdict(tone: .warning, title: "Not everything was stored", detail: join(ended.detail, storage))
            }
            if facts.stopped, action != .verifyKey {
                return MacVerdict(tone: ended.tone == .good ? .info : ended.tone, title: "Stopped", detail: join(ended.detail, storage))
            }
            return MacVerdict(tone: ended.tone, title: ended.title, detail: join(ended.detail, storage))
        }
    }

    /// A session that logged in and ended on its own terms, by what it really got from the band.
    private static func complete(_ action: MacAction, _ facts: MacSessionFacts) -> MacVerdict {
        let login = "The band accepted the login."
        switch action {
        case .check:
            switch (facts.battery, facts.stats) {
            case (true, true):
                return MacVerdict(tone: .good, title: "Check complete", detail: "\(login) It sent its battery level and live statistics.")
            case (true, false):
                return MacVerdict(tone: .warning, title: "Logged in, readings missing", detail: "\(login) It sent its battery level and no live statistics before the session ended.")
            case (false, true):
                return MacVerdict(tone: .warning, title: "Logged in, readings missing", detail: "\(login) It sent live statistics and no battery level before the session ended.")
            case (false, false):
                return MacVerdict(tone: .warning, title: "Logged in, nothing read", detail: "\(login) It sent no battery level and no live statistics before the session ended.")
            }
        case .live:
            return facts.stats
                ? MacVerdict(tone: .good, title: "Live reading ended", detail: "\(login) It sent live statistics until the session ended.")
                : MacVerdict(tone: .warning, title: "Logged in, no live readings", detail: "\(login) It sent no live statistics before the session ended.")
        case .sync:
            return MacVerdict(tone: .good, title: "Sync complete",
                              detail: "The band sent every file this sync asked for. Nothing was deleted on the band." + (facts.stats ? "" : " No live statistics arrived."))
        case .verifyKey:
            return MacVerdict(tone: .good, title: "Key verified", detail: "The band accepted the login with this key.")
        case .readSettings:
            let all = MiMonitoring.Setting.allCases.count
            if facts.settingsReturned == 0 {
                return MacVerdict(tone: .warning, title: "No setting returned", detail: "\(login) It returned none of the \(all) settings.")
            }
            return MacVerdict(tone: facts.settingsReturned < all ? .info : .good, title: "Settings read",
                              detail: "\(login) It returned \(facts.settingsReturned) of \(all) settings. A setting it did not return has no row.")
        case .writeSetting:
            return facts.settingsReturned > 0
                ? MacVerdict(tone: .good, title: "Written and read back", detail: "\(login) The setting was written, and the row shows what the band returned afterwards.")
                : MacVerdict(tone: .warning, title: "Written, not read back",
                             detail: "\(login) The setting was written, but the band did not return it afterwards. Read the settings again to see what the band has.")
        case .checkQuickApps:
            return MacVerdict(tone: .info, title: "Quick Apps", detail: facts.quickAppSummary ?? "No Quick App list returned.")
        case .watchFace(let face):
            return MacVerdict(tone: .good, title: "Watch face applied", detail: "The band confirmed \(face.title) is active.")
        case .setClock, .findBand, .notify:
            return MacVerdict(tone: .info, title: "Sent", detail: "\(login) The command was written. The band does not confirm that it acted on it.")
        case .probe, .pair:
            return MacVerdict(tone: .info, title: "", detail: "")
        }
    }

    /// What reached the history on this Mac, in sentences.
    private static func stored(_ action: MacAction, _ facts: MacSessionFacts) -> String {
        guard facts.historyOpen else {
            return facts.battery || facts.stats ? "Nothing was stored: the history store did not open." : ""
        }
        var parts: [String] = []
        if action == .sync {
            parts.append(facts.filesStored == 0 ? "No file was stored on this Mac."
                : "\(facts.filesStored) \(facts.filesStored == 1 ? "file is" : "files are") stored on this Mac.")
        }
        if facts.readingsStored > 0 {
            parts.append("\(facts.readingsStored) \(facts.readingsStored == 1 ? "reading is" : "readings are") stored in the history.")
        }
        if facts.storeFailures > 0 {
            parts.append("\(facts.storeFailures) \(facts.storeFailures == 1 ? "item" : "items") could not be stored (see the message above). A file that was not stored stays on the band and comes with the next sync.")
        }
        return parts.joined(separator: " ")
    }

    private static func join(_ first: String, _ second: String) -> String {
        second.isEmpty ? first : "\(first) \(second)"
    }

    /// A probe that got an answer ends as `complete` also when the answer is a refusal
    /// (docs/BIND.md section 11.4), so its text is the band's answer and never a success.
    private static func pairingVerdict(_ action: MacAction, _ outcome: BandLink.Outcome, _ facts: MacSessionFacts) -> MacVerdict {
        func detail(_ fallback: String) -> String { facts.status.isEmpty ? fallback : facts.status }
        switch outcome {
        case .complete where action == .probe:
            return MacVerdict(tone: .info, title: "The band answered", detail: detail("The band answered the question."))
        case .complete:
            return MacVerdict(tone: .good, title: "Paired", detail: detail("The band confirmed the pairing."))
        case .partial(let reason):
            return MacVerdict(tone: .warning, title: "Inconclusive", detail: detail(reason))
        case .failed(.pairingInconclusive):
            return MacVerdict(tone: .warning, title: "Inconclusive", detail: detail(message(for: .pairingInconclusive)))
        case .failed(.notRead) where facts.stopped:
            return MacVerdict(tone: .info, title: "Stopped", detail: detail("Stopped by the user."))
        case .failed(.pairingFailed) where action == .pair:
            return MacVerdict(tone: .error, title: "Not paired", detail: detail(message(for: .pairingFailed)))
        case .failed(let error):
            return MacVerdict(tone: .error, title: action == .probe ? "The band was not asked" : "Not paired",
                              detail: detail(message(for: error)))
        }
    }

    private static func failureTitle(_ error: BandLink.LinkError) -> String {
        switch error {
        case .wrongKey: return "The key does not match"
        case .notBound: return "The band does not recognize this Mac"
        case .loginRejected: return "The band refused the login"
        case .noKey: return "No key"
        case .bluetoothOff, .unauthorized, .bluetoothUnsupported, .bluetoothNotReady: return "Bluetooth is not available"
        case .notFound, .connectTimeout, .connectFailed: return "No connection"
        case .watchFace: return "Watch face not confirmed"
        case .appInventory: return "App check failed"
        default: return "The session failed"
        }
    }

    /// `LinkError.message` is written for the iPhone; these are the sentences that differ on a Mac.
    static func message(for error: BandLink.LinkError) -> String {
        switch error {
        case .bluetoothOff: return "Bluetooth is off. Turn it on in System Settings, then try again."
        case .unauthorized:
            return "Freeband is not allowed to use Bluetooth. Allow it in System Settings › Privacy & Security › Bluetooth."
        case .bluetoothUnsupported: return "This Mac has no Bluetooth Low Energy."
        case .notFound:
            return "This Mac's Bluetooth does not know this band at the moment. Search until the band is in the list, then try again."
        case .wrongKey:
            return "No key on this Mac matched the band's proof. The stored key was not changed. The band may have a newer pairing: get the key of that pairing."
        case .bandHeldByMiFitness:
            return "The band answered the login without its proof. Another app may hold its channel: close Mi Fitness on the phone, then try again."
        case .timeout: return "The band connected but did not answer the login in time. Close Mi Fitness on the phone, then try again."
        case .notRead: return "The session ended before the band was read."
        default: return error.message
        }
    }
}
