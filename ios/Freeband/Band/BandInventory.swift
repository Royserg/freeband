import Foundation

/// Watch-face storage and the launcher's ordered list are separate on the Band 10 Pro.
/// Wire layouts and the removal contract: docs/WATCH-FACES.md §4.1.1.
struct BandInventory {
    struct Package: Identifiable, Equatable {
        let id: String
        let name: String
        let version: UInt64?
        let active: Bool
        let removable: Bool
        let installer: Bool

        fileprivate init?(id: String, name: String, version: UInt64?, active: Bool, removable: Bool) {
            switch (id, name) {
            case ("733648018", "Probe Installer"), ("733648016", "ByteBlock Installer"),
                 (TimerSetup.minutapeClang.rawValue, TimerSetup.minutapeClang.title),
                 (TimerSetup.minutape.rawValue, TimerSetup.minutape.title),
                 ("733648027", "Minutape Installer"), ("733648028", "Minutape Installer"),
                 ("733648025", "Minutape Installer"), ("733648026", "Minutape Installer"),
                 ("733648023", "Minutape Installer"), ("733648024", "Minutape Installer"),
                 ("733648021", "Minutape Installer"), ("733648022", "Minutape Installer"),
                 ("733648019", "Minutape Installer"), ("733648020", "Minutape Installer"),
                 ("733648017", "Minutape Installer"),
                 ("733648015", "Minutape Installer"),
                 ("733648014", "Minutape Installer"),
                 ("733648012", "Minutape Installer"), ("733648013", "Minutape Installer"),
                 ("733648008", "ByteBlock Installer"), ("733648010", "ByteBlock Installer"):
                installer = true
            case ("733648011", "Minutape"),
                 ("733648006", "ByteBlock"), ("733648007", "ByteBlock"), ("733648009", "ByteBlock"):
                installer = false
            default: return nil
            }
            self.id = id
            self.name = name
            self.version = version
            self.active = active
            self.removable = removable && !active
        }
    }

    struct Clock: Identifiable, Equatable {
        let id: String
        let name: String
        let version: UInt64?
    }

    struct SetupReturn: Equatable {
        let clock: Clock
        let installer: Package
    }

    struct App: Identifiable {
        let id: String
        let name: String
        let hidden: Bool
    }

    enum Request: Equatable {
        case refresh, checkQuickApps
        case remove(Package)
        case restore(Clock)
        case reopenSetup(SetupReturn)
        case finishSetup(SetupReturn)
    }

    let packages: [Package]
    let clocks: [Clock]
    var activeClock: Clock?
    var installerActive: Bool { packages.contains { $0.active && $0.installer } }
    var launcher: [App]?
    var quickAppCount: Int?

    func savedSetup(for setup: TimerSetup) -> SetupReturn? {
        guard let activeClock,
              let installer = packages.first(where: { $0.id == setup.rawValue && $0.installer && !$0.active }) else {
            return nil
        }
        return SetupReturn(clock: activeClock, installer: installer)
    }

    var quickAppSummary: String? {
        guard let quickAppCount else { return nil }
        return String(localized: "Quick Apps reported: \(quickAppCount). This confirms listing only, not installation.")
    }
}

struct BandInventorySession {
    private enum Stage { case model, quickApps, listing, removing, switching, checkingClock, verifying, launcher, done, failed }
    private let request: BandInventory.Request
    private var stage = Stage.model
    private var expectedIDs = Set<String>()
    private var expectedActive: String?
    private(set) var result: BandInventory?
    private(set) var setupReturn: BandInventory.SetupReturn?
    var confirmed: Bool { stage == .done }

    init(_ request: BandInventory.Request) { self.request = request }

    var timeout: Int { stage == .quickApps || stage == .launcher ? 10 : 30 }
    var timeoutMessage: String {
        stage == .quickApps
            ? String(localized: "No reply from Quick Apps (20/0). Installation support is unknown.")
            : String(localized: "No confirmation from the band. Refresh the list.")
    }

    var status: String {
        if case .reopenSetup = request, stage == .switching || stage == .checkingClock {
            return String(localized: "Opening the saved installer…")
        }
        switch stage {
        case .model: return String(localized: "Checking the band model…")
        case .quickApps: return String(localized: "Checking Quick Apps…")
        case .listing: return String(localized: "Reading installed packages…")
        case .removing: return String(localized: "Removing the package…")
        case .switching: return String(localized: "Switching the watch face…")
        case .checkingClock: return String(localized: "Checking the active watch face…")
        case .verifying: return String(localized: "Checking removal…")
        case .launcher, .done, .failed: return String(localized: "Reading the app list…")
        }
    }

    mutating func receive(_ reply: PBMessage) -> MiWatchFace.Action? {
        let type = reply.varints[1], subtype = reply.varints[2] ?? 0
        switch (stage, type, subtype) {
        case (.model, 2, 2):
            guard WatchFaceSession.supports(reply, requireGlobalBuild: true) else {
                return fail(String(localized: "Package management requires Band 10 Pro Global 3.201.026."))
            }
            if request == .checkQuickApps {
                stage = .quickApps
                return .command(MiWatchFace.command(20, 0))
            }
            stage = .listing
            return Self.list
        case (.quickApps, 20, 0):
            if let code = reply.varints[100], code != 0 {
                return fail(String(localized: "The band refused the Quick App list (20/0, code \(code))."))
            }
            guard let count = Self.quickAppCount(reply) else {
                return fail(String(localized: "The Quick App reply (20/0) did not contain a valid list."))
            }
            result = BandInventory(packages: [], clocks: [], quickAppCount: count)
            stage = .done
            return .done
        case (.listing, 4, 0), (.checkingClock, 4, 0), (.verifying, 4, 0):
            if let status = reply.varints[100], status != 0 { return fail(MiWatchFace.Failure.refused("4/0", status).message) }
            let previous: BandInventory.Clock?
            switch request {
            case .reopenSetup(let pair), .finishSetup(let pair): previous = pair.clock
            default: previous = nil
            }
            guard let faces = Self.faces(reply, previous: previous) else {
                return fail(MiWatchFace.Failure.unreadable("4/0").message)
            }
            if case .reopenSetup(let pair) = request {
                let installer = pair.installer
                if stage == .listing {
                    guard let setup = TimerSetup(rawValue: installer.id),
                          faces.inventory.savedSetup(for: setup) == pair else {
                        return fail(String(localized: "The active installer or clock changed. Refresh the list."))
                    }
                    expectedIDs = faces.ids
                    return switchTo(installer.id)
                }
                guard faces.ids == expectedIDs, faces.inventory.clocks.contains(pair.clock),
                      let active = faces.inventory.packages.first(where: { $0.active }),
                      active.id == installer.id, active.name == installer.name, active.version == installer.version else {
                    return fail(String(localized: "The active installer or clock changed. Refresh the list."))
                }
                setupReturn = .init(clock: pair.clock, installer: active)
                stage = .done
                return .done
            }
            if case .finishSetup(let pair) = request {
                let clock = pair.clock, installer = pair.installer
                guard faces.inventory.clocks.contains(clock) else {
                    return fail(String(localized: "The active installer or clock changed. Refresh the list."))
                }
                if stage == .listing {
                    guard installer.active, installer.installer, faces.inventory.packages.contains(installer) else {
                        return fail(String(localized: "The active installer or clock changed. Refresh the list."))
                    }
                    expectedIDs = faces.ids
                    return switchTo(clock.id)
                }
                guard faces.ids == expectedIDs, faces.active == clock.id,
                      let saved = faces.inventory.packages.first(where: { $0.id == installer.id }),
                      !saved.active, saved.name == installer.name, saved.version == installer.version else {
                    return fail(String(localized: "The active installer or clock changed. Refresh the list."))
                }
            }
            if case .remove(let target) = request, stage == .listing {
                guard target.removable, faces.inventory.packages.contains(target) else {
                    return fail(String(localized: "Package changed or cannot be removed. Refresh the list."))
                }
                return remove(target, ids: faces.ids, active: faces.active)
            }
            if stage == .verifying {
                guard faces.ids == expectedIDs, faces.active == expectedActive else {
                    return fail(String(localized: "Removal not confirmed. Refresh the list before continuing."))
                }
            } else if case .restore(let clock) = request {
                if stage == .listing {
                    guard faces.inventory.installerActive, faces.inventory.clocks.contains(clock) else {
                        return fail(String(localized: "The active installer or clock changed. Refresh the list."))
                    }
                    return switchTo(clock.id)
                }
                guard faces.active == clock.id, faces.inventory.clocks.contains(clock) else {
                    return fail(MiWatchFace.Failure.notActive.message)
                }
            }
            result = faces.inventory
            stage = .launcher
            return .command(MiAuth.systemGet(29))
        case (.removing, 4, 2), (.switching, 4, 1):
            let targetID: String
            switch request {
            case .remove(let package): targetID = package.id
            case .restore(let clock): targetID = clock.id
            case .reopenSetup(let pair): targetID = pair.installer.id
            case .finishSetup(let pair): targetID = pair.clock.id
            case .refresh, .checkQuickApps: return nil
            }
            if let status = reply.varints[100], status != 0 {
                return fail(MiWatchFace.Failure.refused("4/\(subtype)", status).message)
            }
            if reply.fieldNumbers.contains(6) {
                guard let ack = reply.message(6),
                      !ack.fieldNumbers.contains(2) || ack.blobs[2] == Data(targetID.utf8),
                      !ack.fieldNumbers.contains(4) || ack.varints[4] == 1 else {
                    if stage == .switching { return fail(MiWatchFace.Failure.notSwitched.message) }
                    return fail(String(localized: "Removal not confirmed. Refresh the list before continuing."))
                }
            }
            stage = stage == .switching ? .checkingClock : .verifying
            return Self.list
        case (.launcher, 2, 29):
            if reply.varints[100, default: 0] == 0 { result?.launcher = Self.apps(reply) }
            stage = .done
            return .done
        default: return nil
        }
    }

    mutating func finishWithoutLauncher() -> Bool {
        guard stage == .launcher else { return false }
        stage = .done
        return true
    }

    private mutating func fail(_ reason: String) -> MiWatchFace.Action {
        stage = .failed
        return .failed(reason)
    }

    private mutating func switchTo(_ id: String) -> MiWatchFace.Action {
        var payload = PBWriter()
        payload.string(2, id)
        stage = .switching
        return .command(MiWatchFace.command(4, 1, 6, payload))
    }

    private mutating func remove(_ package: BandInventory.Package, ids: Set<String>, active: String) -> MiWatchFace.Action {
        expectedIDs = ids
        expectedIDs.remove(package.id)
        expectedActive = active
        var payload = PBWriter()
        payload.string(2, package.id)
        stage = .removing
        return .command(MiWatchFace.command(4, 2, 6, payload))
    }

    private static let list = MiWatchFace.Action.command(MiWatchFace.command(4, 0))

    static func faces(_ reply: PBMessage, previous: BandInventory.Clock? = nil) -> (ids: Set<String>, active: String, inventory: BandInventory)? {
        guard reply.fieldNumbers.filter({ $0 == 6 }).count == 1, let payload = reply.message(6),
              payload.fieldNumbers.filter({ $0 == 1 }).count == 1,
              let bytes = payload.blobs[1], let list = PBFields(bytes) else { return nil }
        var ids = Set<String>(), active: String?, packages: [BandInventory.Package] = []
        var clocks: [BandInventory.Clock] = []
        for field in list.fields where field.number == 1 {
            guard field.wire == 2, let item = PBMessage(field.bytes),
                  let id = string(item, 1), ids.insert(id).inserted,
                  let current = item.varints[3], current <= 1 else { return nil }
            var seen = Set<Int>()
            for key in item.fieldNumbers where key <= 5 {
                guard seen.insert(key).inserted else { return nil }
            }
            if current == 1 {
                guard active == nil else { return nil }
                active = id
            }
            guard let name = string(item, 2) else { continue }
            if let package = BandInventory.Package(id: id, name: name, version: item.varints[5],
                                                   active: current == 1, removable: item.varints[4] == 1) {
                packages.append(package)
            } else {
                let moonrise = id == PixelFace.moonrise.id && name == PixelFace.moonrise.title
                let plus = id == PixelFace.plus.id && name == PixelFace.plus.title
                let protected = item.varints[4] == 0 && !id.hasPrefix("733648")
                let clock = BandInventory.Clock(id: id, name: name, version: item.varints[5])
                let prior = (current == 1 || previous == clock) && !id.hasPrefix("733648")
                if moonrise || plus || ((protected || prior) && !name.localizedCaseInsensitiveContains("installer")) {
                    clocks.append(clock)
                }
            }
        }
        guard let active else { return nil }
        let inventory = BandInventory(packages: packages, clocks: clocks, activeClock: clocks.first { $0.id == active })
        return (ids, active, inventory)
    }

    private static func quickAppCount(_ reply: PBMessage) -> Int? {
        guard reply.fieldNumbers.filter({ $0 == 22 }).count == 1, let payload = reply.message(22),
              payload.fieldNumbers.filter({ $0 == 1 }).count == 1,
              let bytes = payload.blobs[1], let list = PBFields(bytes) else { return nil }
        var packages = Set<String>()
        for field in list.fields {
            guard field.number == 1, field.wire == 2, let item = PBMessage(field.bytes),
                  item.fieldNumbers.filter({ $0 == 1 }).count == 1,
                  let package = string(item, 1), packages.insert(package).inserted else { return nil }
        }
        return packages.count
    }

    private static func apps(_ reply: PBMessage) -> [BandInventory.App]? {
        guard let bytes = reply.message(4)?.blobs[10], let list = PBFields(bytes) else { return nil }
        var ids = Set<String>(), apps: [BandInventory.App] = []
        for field in list.fields where field.number == 1 {
            guard field.wire == 2, let item = PBMessage(field.bytes), let id = string(item, 1),
                  ids.insert(id).inserted, let name = string(item, 2) else { return nil }
            apps.append(.init(id: id, name: name, hidden: item.varints[3, default: 0] != 0))
        }
        return apps
    }

    private static func string(_ item: PBMessage, _ field: Int) -> String? {
        guard let bytes = item.blobs[field], !bytes.isEmpty else { return nil }
        return String(data: bytes, encoding: .utf8)
    }
}
