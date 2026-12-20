import Foundation

/// One authenticated V2 session, including the model check and SPP flow control (CAPABILITIES §13.2.1).
struct WatchFaceSession {
    private var transfer: MiWatchFace?
    private var setup = false
    private var previousClock: BandInventory.Clock?
    private(set) var setupReturn: BandInventory.SetupReturn?
    private(set) var pendingSequence: UInt8?
    var confirmed: Bool { transfer?.stage == .done }
    var timeout: Int { transfer?.stage == .installing ? 120 : 30 }
    var status: String {
        if setup, let transfer {
            switch transfer.stage {
            case .checking, .preparing, .opening: return String(localized: "Preparing app setup…")
            case .uploading: return String(localized: "Sending app setup…")
            case .installing, .activating, .verifying, .done, .failed:
                return String(localized: "Checking app setup on the band…")
            case .idle: break
            }
        }
        return clockStatus
    }

    private var clockStatus: String {
        switch transfer?.stage {
        case nil, .idle: return String(localized: "Checking the band model…")
        case .checking: return String(localized: "Checking the band’s watch faces…")
        case .preparing, .opening: return String(localized: "Preparing the transfer…")
        case .uploading: return String(localized: "Sending the watch face…")
        case .installing: return String(localized: "Waiting for the band to install the watch face…")
        case .activating: return String(localized: "Switching the watch face…")
        case .verifying, .done, .failed: return String(localized: "Checking the active watch face…")
        }
    }
    var progress: Double { transfer?.progress ?? 0 }

    static func supports(_ reply: PBMessage, requireGlobalBuild: Bool = false) -> Bool {
        guard reply.varints[1] == 2, reply.varints[2] == 2, reply.varints[100, default: 0] == 0,
              let info = reply.message(4)?.message(3) else { return false }
        func field(_ n: Int) -> String {
            guard let bytes = info.blobs[n] else { return "" }
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let model = field(4), product = field(5)
        if requireGlobalBuild {
            let global = ["p67gl", "miwear.watch.p67gl"]
            let exactModel = model == "m2552b1" || global.contains(model)
            let named = model.isEmpty || model == "xiaomi smart band 10 pro"
            return field(2) == "3.201.026" && (exactModel || named && global.contains(product))
                && (product.isEmpty || global.contains(product))
        }
        let known = ["m2552b1", "xiaomi smart band 10 pro", "p67gl", "miwear.watch.p67gl"]
        return known.contains(model) || (model.isEmpty && known.contains(product))
    }

    mutating func receive(_ reply: PBMessage, face: WatchFaceInstall) -> MiWatchFace.Action? {
        if transfer == nil {
            guard reply.varints[1] == 2, reply.varints[2] == 2 else { return nil }
            setup = face.isSetup
            guard Self.supports(reply, requireGlobalBuild: setup) else {
                if setup { return .failed(String(localized: "App setup requires Band 10 Pro Global 3.201.026.")) }
                return .failed(String(localized: "Could not verify a Band 10 Pro (M2552B1). No watch face was sent."))
            }
            transfer = MiWatchFace(id: face.id, package: face.package)
            return transfer?.start()
        }
        guard setup, reply.varints[1] == 4, reply.varints[2, default: 0] == 0,
              reply.varints[100, default: 0] == 0,
              transfer?.stage == .checking || transfer?.stage == .verifying else {
            return transfer?.receive(reply)
        }
        guard let list = BandInventorySession.faces(reply, previous: previousClock) else {
            return .failed(MiWatchFace.Failure.unreadable("4/0").message)
        }
        let installer = list.inventory.packages.first { $0.id == face.id && $0.installer }
        if transfer?.stage == .checking {
            guard let clock = list.inventory.activeClock, !list.ids.contains(face.id) || installer != nil else {
                return .failed(String(localized: "Choose a regular clock and check the Minutape installer before setup."))
            }
            previousClock = clock
        } else {
            guard let previousClock, list.inventory.clocks.contains(previousClock),
                  let installer, installer.active else {
                return .failed(String(localized: "The active installer or clock changed. Refresh the list."))
            }
            setupReturn = .init(clock: previousClock, installer: installer)
        }
        return transfer?.receive(reply)
    }

    mutating func acknowledge(_ sequence: UInt8) -> MiWatchFace.Action? {
        guard pendingSequence == sequence else { return nil }
        pendingSequence = nil
        return transfer?.acknowledged()
    }

    mutating func sending(_ action: MiWatchFace.Action, sequence: UInt8) {
        if case .upload = action { pendingSequence = sequence }
        else { pendingSequence = nil }
    }
}
