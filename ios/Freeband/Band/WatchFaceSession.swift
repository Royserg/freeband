import Foundation

/// One authenticated V2 session, including the model check and SPP flow control (CAPABILITIES §13.2.1).
struct WatchFaceSession {
    private var transfer: MiWatchFace?
    private(set) var pendingSequence: UInt8?
    var confirmed: Bool { transfer?.stage == .done }
    var timeout: Int { transfer?.stage == .installing ? 120 : 30 }
    var status: String {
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

    static func supports(_ reply: PBMessage) -> Bool {
        guard reply.varints[1] == 2, reply.varints[2] == 2, reply.varints[100, default: 0] == 0,
              let info = reply.message(4)?.message(3) else { return false }
        func field(_ n: Int) -> String {
            guard let bytes = info.blobs[n] else { return "" }
            return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let model = field(4), product = field(5)
        let known = ["m2552b1", "xiaomi smart band 10 pro", "p67gl", "miwear.watch.p67gl"]
        return known.contains(model) || (model.isEmpty && known.contains(product))
    }

    mutating func receive(_ reply: PBMessage, face: WatchFaceInstall) -> MiWatchFace.Action? {
        if transfer == nil {
            guard reply.varints[1] == 2, reply.varints[2] == 2 else { return nil }
            guard Self.supports(reply) else {
                return .failed(String(localized: "Could not verify a Band 10 Pro (M2552B1). No watch face was sent."))
            }
            transfer = MiWatchFace(id: face.id, package: face.package)
            return transfer?.start()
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
