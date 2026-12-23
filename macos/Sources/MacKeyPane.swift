import SwiftUI
import UniformTypeIdentifiers

/// The selected band's key and pairing options.
struct MacKeyPane: View {
    @ObservedObject var model: MacAppModel
    let band: MacAppModel.SavedBand

    @State private var typedKey = ""
    @State private var keyError: String?
    @State private var choosing = false
    @State private var reading = false
    @State private var groups: [[BandKey]] = []
    @State private var chosenGroup: Int?
    @State private var forgetting = false
    @State private var pairingCode = ""
    @State private var understood = false
    @State private var confirmingPair = false

    var body: some View {
        MacColumns {
            key
            pairing
        }
        .sheet(item: Binding(get: { model.setup }, set: { if $0 == nil { model.closeSetup() } })) { setup in
            XiaomiSetupSheet(setup: setup, start: {
                guard case .pair(let id, _) = setup.operation, model.setup === setup else { return }
                setup.start(prepare: { try await model.setupLink(for: setup) }) { key, _, confirmed in
                    guard model.setup === setup else { throw CancellationError() }
                    return model.receiveXiaomiKey(key, for: id, confirmed: confirmed)
                }
            }, close: model.closeSetup)
        }
        .onChange(of: band.id) {
            typedKey = ""
            keyError = nil
            groups = []
            chosenGroup = nil
            pairingCode = ""
            understood = false
        }
    }

    private var idle: Bool { !model.sessionBusy }

    // MARK: the key

    private var key: some View {
        MacCard(title: "Key on this Mac", icon: .keyRound,
                note: "The band’s 16-byte login key is kept in this Mac’s Keychain. Monoband never displays it or uploads it.") {
            stored
            candidate
            PixelDivider()
            typed
            imported
            if let keyError {
                MacBanner(tone: .error, text: keyError)
            }
            PixelDivider()
            Button("Forget the key on this Mac…", role: .destructive) { forgetting = true }
                .buttonStyle(.macDestructive)
                .disabled(!canForget || model.running?.band == band.id)
                .pixelDialog("Forget the key of \(band.label)?", isPresented: $forgetting,
                             message: "The key is removed from this Mac's Keychain and from memory. Nothing is sent to the band: its pairing stays as it is, and Monoband does not unpair or reset it. Without the key this Mac cannot log in until you add the key again.",
                             actions: [PixelDialogAction("Forget the Key", role: .destructive) { model.forgetKey(band.id) }])
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder, .data, .item]) { result in
            switch result {
            case .success(let url): read(url)
            case .failure(let error): keyError = MacHistory.describe(error)
            }
        }
    }

    private var canForget: Bool {
        if model.unsaved[band.id] != nil || model.candidates[band.id] != nil { return true }
        switch model.keyStates[band.id] {
        case .stored, .unreadable: return true
        case .missing, nil: return false
        }
    }

    @ViewBuilder private var stored: some View {
        if model.unsaved[band.id] != nil {
            MacBanner(tone: .warning, title: "A confirmed key is not saved",
                      text: "The band accepted this key, but the Keychain did not take it. Monoband uses it from memory until it quits, and this window stays open until the key is saved. Save it again before you quit: this Mac cannot log in to the band without it.") {
                Button("Save again") { model.persist(band.id) }
                    .buttonStyle(.macPrimary)
            }
        }
        switch model.keyStates[band.id] {
        case .stored(let keys, let localPairing):
            MacBanner(tone: .good, title: keys == 1 ? "A key is stored" : "\(keys) candidate keys are stored",
                      text: localPairing
                          ? "From a pairing made with this Mac, with its app device ID. A login tries the newest key first."
                          : "A key you gave. The band says at the next login whether it is the right one.")
        case .unreadable(let reason):
            MacBanner(tone: .error, title: "The stored key cannot be read", text: reason)
        case .missing, nil:
            if model.unsaved[band.id] == nil {
                MacText("No key is stored for this band. Asking the band how it pairs and pairing need no key. The standard sensors need none either, but they give values only if the band offers them to this Mac. Check, Live, Sync and Controls need a key.", secondary: true)
            }
        }
    }

    @ViewBuilder private var candidate: some View {
        if let waiting = model.candidates[band.id] {
            let nothingStored = model.keyStates[band.id] == .missing && model.unsaved[band.id] == nil
            MacBanner(tone: .info, title: "A key waits to be verified",
                      text: "\(waiting.record.keys.count == 1 ? "One key" : "\(waiting.record.keys.count) candidate keys") (\(waiting.source)), in memory only. Monoband stores it when the band accepts a login with it. A login that fails changes nothing that is stored.")
            HStack(spacing: 8) {
                Button("Verify with the band") { model.verifyCandidate(band.id) }
                    .buttonStyle(.macPrimary)
                    .disabled(!idle)
                if nothingStored {
                    Button("Save without verifying") { model.saveCandidateUnverified(band.id) }
                        .buttonStyle(.macSecondary)
                        .help("Possible only while no key is stored, so a key that works is never replaced by one that was not tried")
                }
                Button("Discard") { model.discardCandidate(band.id) }
                    .buttonStyle(.macSecondary)
                    .disabled(model.running?.action == .verifyKey)
            }
        }
        if let ended = model.sessions[band.id], ended.action == .verifyKey {
            MacBanner(ended.verdict)
        } else if model.running?.action == .verifyKey, let progress = model.progress(for: band.id) {
            MacProgressLine(text: progress)
        }
    }

    private var typed: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Type or paste the key")
                .font(.pixel(MacType.button))
            HStack(spacing: 8) {
                SecureField("Band key", text: $typedKey, prompt: .placeholder("32 hex characters"))
                    .pixelField()
                    .onSubmit(useTyped)
                    .accessibilityLabel("Band key, 32 hexadecimal characters")
                Button("Use this key", action: useTyped)
                    .buttonStyle(.macSecondary)
                    .disabled(typedKey.isEmpty)
            }
        }
    }

    private var imported: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Or read it from a Mi Fitness folder")
                .font(.pixel(MacType.button))
            MacText("On an iPhone the key is in the Mi Fitness folder of the Files app. Copy that folder to this Mac yourself, then choose it here, or its VirtualDevice_registerList/manifest.sqlite. Monoband reads only what you choose and searches nowhere else.",
                    secondary: true)
            HStack(spacing: 8) {
                Button("Choose folder or manifest…") { choosing = true }
                    .buttonStyle(.macSecondary)
                    .disabled(reading)
                if reading {
                    PixelSpinner()
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("Reading the folder")
                }
            }
            if !groups.isEmpty {
                choices
                MacText("The folder has the keys of \(groups.count == 1 ? "one band" : "\(groups.count) bands"). Monoband does not choose for you: pick the band this entry stands for.",
                        secondary: true)
                Button("Use the chosen band's keys") {
                    guard let chosenGroup, groups.indices.contains(chosenGroup) else { return }
                    attempt { try model.useImportedKeys(groups[chosenGroup], for: band.id) }
                    groups = []
                    self.chosenGroup = nil
                }
                .buttonStyle(.macSecondary)
                .disabled(chosenGroup == nil)
            }
        }
    }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Which band is this one?")
                .font(.pixel(MacType.subhead))
                .accessibilityAddTraits(.isHeader)
            ForEach(Array(groups.enumerated()), id: \.offset) { index, group in
                let selected = chosenGroup == index
                Button { chosenGroup = index } label: {
                    HStack(spacing: 10) {
                        PixelIcon(selected ? .circleCheck : .circle)
                        Text(Self.describe(group))
                            .font(.pixel(MacType.subhead))
                    }
                }
                .buttonStyle(MacRowStyle(selected: selected))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The name Mi Fitness kept for the band and how many keys it has. Never the keys.
    private static func describe(_ group: [BandKey]) -> String {
        "\(BandKey.bestName(group)) · \(group.count == 1 ? "1 key" : "\(group.count) keys")"
    }

    private func useTyped() {
        attempt {
            try model.useTypedKey(typedKey, for: band.id)
            typedKey = ""
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do {
            try work()
            keyError = nil
        } catch {
            keyError = MacHistory.describe(error)
        }
    }

    private func read(_ url: URL) {
        reading = true
        keyError = nil
        groups = []
        chosenGroup = nil
        let target = band.id
        Task {
            let result = await Task.detached { Result { try MacCredentials.groups(from: url) } }.value
            reading = false
            guard target == band.id else { return }
            switch result {
            case .success(let found): groups = found
            case .failure(let error): keyError = MacHistory.describe(error)
            }
        }
    }

    // MARK: pairing

    private var pairing: some View {
        let current = model.running?.band == band.id && model.running?.action.isPairing == true ? model.running : nil
        return MacCard(title: "Pair without the vendor app", icon: .link,
                       note: "Ask first, then choose the method the band supports. Both pairing methods are experimental.") {
            VStack(alignment: .leading, spacing: 8) {
                Text("1. Ask the band how it pairs")
                    .font(.pixel(MacType.button))
                MacText("The probe needs no key. It sends the first step of a pairing only, reads the answer and stops: local pairing offered, the vendor's server wanted, already paired, or no answer.",
                        secondary: true)
                Button("Ask the band") { model.probe(band.id) }
                    .buttonStyle(.macSecondary)
                    .disabled(!idle)
            }
            if let current, let progress = model.progress(for: band.id) {
                MacProgressLine(text: progress)
                Button(current.action == .pair ? "Stop pairing" : "Stop") { model.stop() }
                    .buttonStyle(.macDestructive)
            } else if let ended = model.pairings[band.id] {
                MacBanner(ended.verdict)
                if ended.action == .pair, ended.outcome == .complete {
                    MacText(model.unsaved[band.id] == nil
                        ? "The new key and its app device ID are in the Keychain. Run Check on Overview to log in with them."
                        : "The new key is in memory only: see Key on this Mac.", secondary: true)
                }
            }
            PixelDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("2. Server pairing (SERVER_PSK)").font(.pixel(MacType.button))
                MacText("Initial setup with a Xiaomi account. Internet is required for pairing only. Review what is shared before signing in.", secondary: true)
                Button("Pair with Xiaomi…") { model.presentSetup(band) }
                    .buttonStyle(.macPrimary)
                    .disabled(!idle)
            }
            PixelDivider()
            VStack(alignment: .leading, spacing: 8) {
                Text("Or pair offline (APP_LOCAL)")
                    .font(.pixel(MacType.button))
                MacBanner(tone: .warning, title: "Before you pair",
                          text: "A band keeps one pairing. A band that is paired with a phone may refuse, and Monoband then stops. If it accepts, expect the phone's app to lose the band, the key from that app to stop working, and the data on the band to be erased: none of this is verified. Monoband cannot undo a pairing, and it never unpairs or resets a band.")
                TextField("Code shown on the band (only if it shows one)", text: $pairingCode,
                          prompt: .placeholder("Code on the band, if shown"))
                    .pixelField()
                    .disabled(!idle)
                Toggle("I understand that a new pairing can replace the band's current pairing and its data.", isOn: $understood)
                    .toggleStyle(.pixel)
                    .font(.pixel(MacType.subhead))
                    .foregroundStyle(PixelColor.body)
                Button("Pair offline…") { confirmingPair = true }
                    .buttonStyle(.macPrimary)
                    .disabled(!understood || !idle)
                    .pixelDialog("Pair \(band.label) with this Mac?", isPresented: $confirmingPair,
                                 message: "Monoband asks the band for a local pairing and goes on only if the band offers one. Keep the band awake and be ready to confirm on it.",
                                 actions: [PixelDialogAction("Pair") {
                                     model.pair(band.id, code: pairingCode)
                                     understood = false
                                 }])
            }
        }
    }
}

struct MacProgressLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PixelSpinner()
            MacText(text)
        }
        .accessibilityElement(children: .combine)
    }
}
