import Combine
import Foundation

@MainActor
final class XiaomiSetup: ObservableObject, Identifiable {
    enum Operation {
        case pair(UUID, expectedAddress: String?)
        case transfer(UUID, expectedAddress: String?)
        case retrieve(String?)

        var peripheral: UUID? {
            switch self {
            case .pair(let id, _), .transfer(let id, _): id
            case .retrieve: nil
            }
        }
    }

    let label: String
    let operation: Operation
    @Published var region = XiaomiRegion.sg
    @Published private(set) var status = ""
    @Published private(set) var approval: URL?
    @Published private(set) var comparison: String?
    @Published private(set) var failure: String?
    @Published private(set) var completion: String?
    @Published private(set) var busy = false
    @Published private(set) var addresses: [String] = []
    private var selection: CheckedContinuation<String?, Never>?
    private var comparisonReply: CheckedContinuation<Bool, Never>?
    private var work: Task<Void, Never>?
    private var disconnect: (() -> Void)?
    private var linkError: BandLink.LinkError?
    private var pendingAddress: String?
    private var confirmed = false
    var lookupOnly: Bool {
        if case .retrieve = operation { return true }
        return pendingAddress != nil
    }
    var transferring: Bool {
        if case .transfer = operation { return !lookupOnly }
        return false
    }

    init(label: String, operation: Operation) {
        self.label = label
        self.operation = operation
        if case .retrieve(let address) = operation { pendingAddress = address }
    }

    func accept() {
        comparison = nil
        comparisonReply?.resume(returning: true)
        comparisonReply = nil
    }

    func choose(_ address: String) {
        guard addresses.contains(address) else { return }
        addresses = []
        selection?.resume(returning: address)
        selection = nil
    }

    func stop() {
        work?.cancel()
        selection?.resume(returning: nil)
        selection = nil
        comparisonReply?.resume(returning: false)
        comparisonReply = nil
        disconnect?()
        disconnect = nil
    }

    private func select(_ choices: [String]) async throws -> String {
        try Task.checkCancellation()
        let choice = await withCheckedContinuation { continuation in
            selection = continuation
            addresses = choices
        }
        guard let choice, choices.contains(choice) else { throw CancellationError() }
        try Task.checkCancellation()
        return choice
    }

    private func bindingTarget(_ service: XiaomiHealth, login: XiaomiHealth.Login) async throws -> (UUID, String?)? {
        guard pendingAddress == nil else { return nil }
        switch operation {
        case .retrieve: return nil
        case .pair(let id, let expected): return (id, expected)
        case .transfer(let id, let expected):
            status = String(localized: "Signed in. Checking this band in the original Xiaomi account…")
            let devices = try await service.accountBands(matching: expected, login: login)
            status = String(localized: "Keep Connect new phone open on the band. Disconnect the Mac. Tap the matching address to start Bluetooth pairing.")
            return (id, try await select(devices.keys.sorted()))
        }
    }

    private func exchange(_ bytes: Data, on link: BandLink, channel: BandLink.ServerChannel, band: UUID) async throws -> PBMessage {
        while true {
            do {
                return try await link.exchange(channel, band: band, command: bytes)
            } catch let error as BandLink.LinkError {
                // Only the unsent first command can wait for a new user decision.
                guard !channel.ready, let address = channel.transferAddress else { throw error }
                switch error {
                case .connectFailed, .connectTimeout, .transferNotFound, .disconnected:
                    status = error.message + " " + String(localized: "No pairing command was sent. Tap Start transfer to scan again, or Stop to leave setup.")
                    _ = try await select([address])
                default: throw error
                }
            }
        }
    }

    func start(transport: XiaomiHealth.Transport? = nil, prepare: @escaping () async throws -> BandLink,
               receive: @escaping (Data, String, Bool) throws -> String) {
        guard !busy, completion == nil else { return }
        busy = true
        linkError = nil
        failure = nil
        status = "Getting a sign-in code from Xiaomi…"
        work = Task { [self] in
            defer {
                disconnect?()
                disconnect = nil
                approval = nil
                comparison = nil
                addresses = []
                busy = false
                work = nil
            }
            do {
                let service = XiaomiHealth(region: region, transport: transport)
                let login = try await service.signIn { url in
                    self.approval = url
                    self.status = "Approve this sign-in with Xiaomi. Keep the band awake."
                }
                try Task.checkCancellation()
                approval = nil
                if let (id, address) = try await bindingTarget(service, login: login) {
                    status = "Preparing Bluetooth…"
                    let link = try await prepare()
                    try Task.checkCancellation()
                    let channel = BandLink.ServerChannel(transferAddress: transferring ? address : nil,
                                                         progress: { [weak self] in self?.status = $0 }) { [weak self] error in
                        self?.linkError = error
                        self?.stop()
                    }
                    disconnect = { link.close(channel) }
                    let pairing = XiaomiBind(exchange: { bytes in
                        try await self.exchange(bytes, on: link, channel: channel, band: id)
                    }, service: { step, input in
                        try await service.call(step, input, login: login)
                    }, progress: { self.status = $0 }, compare: { self.comparison = $0 }, comparisonAccepted: {
                        try Task.checkCancellation()
                        if self.comparison == nil { return true }
                        return await withCheckedContinuation { self.comparisonReply = $0 }
                    }, committing: { self.pendingAddress = $0 })
                    pendingAddress = try await pairing.run(userID: login.userID, deviceID: login.deviceID, expectedAddress: address)
                    confirmed = true
                    disconnect?()
                    disconnect = nil
                }
                status = "Reading this band’s key from Xiaomi…"
                let key: Data
                let address: String
                if let pendingAddress {
                    address = pendingAddress
                    key = try await service.key(for: address, login: login)
                } else {
                    let devices = try await service.accountBands(matching: nil, login: login)
                    status = "Choose the address shown in Settings → About on your band."
                    let choice = try await select(devices.keys.sorted())
                    guard let selected = devices[choice] else { throw XiaomiError.noKey }
                    address = choice
                    key = selected
                }
                try Task.checkCancellation()
                completion = try receive(key, address, confirmed)
            } catch {
                let reason: String
                if let link = linkError ?? (error as? BandLink.LinkError) { reason = link.message }
                else if Task.isCancelled { reason = "Stopped." }
                else if let error = error as? XiaomiError { reason = error.message }
                else if let error = error as? LocalizedError, let text = error.errorDescription { reason = text }
                else { reason = XiaomiError.response.message }
                let result = confirmed ? "The band confirmed pairing." : "Pairing may already have changed."
                var recovery = ""
                if operation.peripheral != nil, lookupOnly {
                    recovery = " \(result) Retrieve the key without pairing again."
                }
                failure = status + " " + reason + recovery
            }
        }
    }
}
