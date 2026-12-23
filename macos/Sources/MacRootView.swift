import SwiftUI

/// The window: the user's bands and the search on the left, the selected band on the right.
struct MacRootView: View {
    @ObservedObject var model: MacAppModel

    var body: some View {
        HStack(spacing: 0) {
            MacSidebar(model: model)
                .frame(width: 270)
            Rectangle()
                .fill(PixelColor.faint)
                .frame(width: 2)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            Group {
                if let band = model.selectedBand {
                    MacBandView(model: model, band: band)
                } else {
                    MacWelcome(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .font(.pixel(MacType.body))
        .foregroundStyle(PixelColor.ink)
        .tint(PixelColor.ink)
        .background(PixelColor.paper)
        .background(MacWindowGuard(closable: !model.hasUnsavedKeys))
    }
}

// MARK: - Sidebar

private struct MacSidebar: View {
    @ObservedObject var model: MacAppModel
    @State private var removing: MacAppModel.SavedBand?

    var body: some View {
        VStack(spacing: 0) {
            list
            footer
        }
        .pixelDialog("Remove \(removing?.label ?? "this band") from this Mac?",
                     isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                     message: MacRemoveBand.message,
                     actions: [PixelDialogAction(MacRemoveBand.action, role: .destructive) { [removing] in
                         if let removing { model.removeBand(removing.id) }
                     }])
    }

    private var list: some View {
        let scanner = model.scanner
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                heading("On this Mac")
                if model.bands.isEmpty {
                    hint("No band yet. Search, then pick yours.")
                }
                ForEach(model.bands) { band in
                    MacDeviceRow(name: band.label, detail: detail(of: band),
                                 rssi: scanner.devices.first { $0.id == band.id }?.rssi,
                                 selected: model.selection == band.id) { model.select(band.id) }
                        .contextMenu {
                            Button("Remove from This Mac…", role: .destructive) { removing = band }
                                .disabled(model.running?.band == band.id)
                        }
                }
                if scanner.scanning || !model.nearby.isEmpty {
                    heading("Found nearby")
                        .padding(.top, MacSpace.s)
                    if model.nearby.isEmpty {
                        hint("Nothing new yet. Keep the band close and awake.")
                    }
                    ForEach(model.nearby) { device in
                        MacDeviceRow(name: device.name, detail: "Select to add", rssi: device.rssi,
                                     selected: model.selection == device.id) { model.select(device.id) }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .macArrowSelection(model.bands.map(\.id) + model.nearby.map(\.id), selected: model.selection) { model.select($0) }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.pixel(MacType.caption))
            .foregroundStyle(PixelColor.dim)
            .padding(.horizontal, 10)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func hint(_ text: String) -> some View {
        MacText(text, secondary: true)
            .padding(.horizontal, 10)
    }

    private var footer: some View {
        let scanner = model.scanner
        return VStack(alignment: .leading, spacing: 12) {
            PixelDivider()
            Text(scanner.status)
                .font(.pixel(MacType.caption))
                .foregroundStyle(PixelColor.dim)
                .lineLimit(3, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(scanner.status)
                .accessibilityLabel("Bluetooth status: \(scanner.status)")
            Button {
                if scanner.scanning { model.stopSearch() } else { model.search() }
            } label: {
                HStack(spacing: 8) {
                    if scanner.scanning {
                        PixelSpinner(size: 12)
                    } else {
                        PixelIcon(.search)
                    }
                    Text(scanner.scanning ? "Stop search" : "Search for bands")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(scanner.scanning ? .macSecondary : .macPrimary)
            .disabled(model.sessionBusy || scanner.monitoring)
            .help(model.sessionBusy || scanner.monitoring
                ? "Stop the band session or the sensor reading first"
                : "Bluetooth starts only when you search or connect")
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 16)
    }

    private func detail(of band: MacAppModel.SavedBand) -> String {
        if model.running?.band == band.id { return "Session running" }
        if model.sensorsActive(band.id) { return "Standard sensors" }
        if model.scanner.scanning { return model.scanner.devices.contains { $0.id == band.id } ? "In range" : "Not heard yet" }
        return band.model ?? "Saved"
    }
}

private struct MacDeviceRow: View {
    let name: String
    let detail: String
    let rssi: Int?
    let selected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 10) {
                PixelIcon(.watch, size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.pixel(MacType.subhead))
                        .lineLimit(1)
                    Text(detail)
                        .font(.pixel(MacType.caption))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let rssi {
                    MacSignal(rssi: rssi)
                }
            }
        }
        .buttonStyle(MacRowStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Four square bars: -90 dBm and weaker lights none, -50 dBm and stronger all of them.
private struct MacSignal: View {
    let rssi: Int

    var body: some View {
        let lit = Int((min(1, max(0, Double(rssi + 90) / 40)) * 4).rounded())
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<4, id: \.self) { bar in
                Rectangle()
                    .frame(width: 3, height: CGFloat(4 + bar * 3))
                    .opacity(bar < lit ? 1 : 0.25)
            }
        }
        .help("\(rssi) dBm")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Signal \(rssi) dBm")
    }
}

// MARK: - No selection

private struct MacWelcome: View {
    @ObservedObject var model: MacAppModel

    var body: some View {
        MacEmpty(icon: .radioTower,
                 title: model.bands.isEmpty ? "Find your band" : "Choose a band",
                 text: model.bands.isEmpty
                     ? "Search lists nearby Xiaomi bands and heart rate sensors. Pick yours to save it here. Only the optional Pair with Xiaomi setup uses the Internet."
                     : "Pick a band on the left. Nothing connects until you ask.") {
            if model.bands.isEmpty, !model.scanner.scanning {
                Button("Search for bands") { model.search() }
                    .buttonStyle(.macPrimary)
                    .disabled(model.sessionBusy || model.scanner.monitoring)
            }
            if model.scanner.scanning {
                MacChip(text: "Searching…", busy: true)
            }
        }
    }
}

// MARK: - A band

private enum MacRemoveBand {
    static let action = "Remove Band and Its Key"
    static let message = "The band leaves this list and its key is removed from this Mac's Keychain. Nothing is sent to the band: it is not unpaired or reset. The history already stored stays on this Mac."
}

private struct MacBandView: View {
    @ObservedObject var model: MacAppModel
    let band: MacAppModel.SavedBand
    @State private var renaming = false
    @State private var removing = false

    var body: some View {
        VStack(spacing: 0) {
            header
            PixelSegmented(title: "View", selection: $model.pane, options: MacAppModel.Pane.allCases,
                           fillsWidth: false) { $0.title }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, MacSpace.m)
                .padding(.bottom, MacSpace.s)
            notices
            pane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(band.label)
                    .font(.pixel(MacType.figureM))
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.pixel(MacType.subhead))
                    .foregroundStyle(PixelColor.dim)
                    .lineLimit(1)
            }
            Spacer(minLength: MacSpace.s)
            state
            if model.sessionBusy {
                Button { model.stop() } label: {
                    HStack(spacing: 8) {
                        PixelIcon(.square, size: 12)
                        Text("Stop")
                    }
                }
                .buttonStyle(.macSecondary)
                .help("Stop the running band session")
            }
            Button { renaming = true } label: { PixelIcon(.pencil) }
                .buttonStyle(.macSecondary)
                .help("Rename…")
                .accessibilityLabel("Rename…")
                .sheet(isPresented: $renaming) {
                    MacRenameSheet(label: band.label) { model.rename(band.id, to: $0) }
                }
            Button { removing = true } label: { PixelIcon(.trash2) }
                .buttonStyle(.macDestructive)
                .disabled(model.running?.band == band.id)
                .help("Remove from This Mac…")
                .accessibilityLabel("Remove from This Mac…")
                .pixelDialog("Remove \(band.label) from this Mac?", isPresented: $removing, message: MacRemoveBand.message,
                             actions: [PixelDialogAction(MacRemoveBand.action, role: .destructive) { model.removeBand(band.id) }])
        }
        .padding(.horizontal, MacSpace.m)
        .padding(.top, MacSpace.s)
        .padding(.bottom, MacSpace.s)
    }

    private var subtitle: String {
        var parts: [String] = []
        if let model = band.model { parts.append(model) }
        if let firmware = band.firmware { parts.append("firmware \(firmware)") }
        return parts.isEmpty ? "Model and firmware show after the first login" : parts.joined(separator: " · ")
    }

    /// What is true at this moment. "Logged in" shows only after the band confirmed a login on a session that still runs.
    @ViewBuilder private var state: some View {
        if let current = model.running {
            if current.band != band.id {
                MacChip(text: "Busy with another band", busy: true)
            } else if current.loggedIn {
                MacChip(text: "Logged in", tone: .good)
            } else {
                MacChip(text: current.releasing ? "Releasing…" : current.action.isPairing ? "Pairing channel…" : "Connecting…", busy: true)
            }
        } else if model.sensorsActive(band.id) {
            if model.scanner.heartRate != nil || model.scanner.battery != nil {
                MacChip(text: "Receiving standard sensors", tone: .good)
            } else {
                MacChip(text: "Contacting standard sensors…", busy: true)
            }
        } else {
            MacChip(text: "Not connected")
        }
    }

    @ViewBuilder private var notices: some View {
        let shown = model.notices.filter { $0.band == nil || $0.band == band.id }
        if !shown.isEmpty {
            VStack(spacing: 8) {
                ForEach(shown) { notice in
                    MacBanner(tone: .error, text: notice.text) {
                        Button("Dismiss") { model.dismiss(notice) }
                            .buttonStyle(.macSecondary)
                    }
                }
            }
            .padding(.horizontal, MacSpace.m)
            .padding(.bottom, 12)
        }
    }

    @ViewBuilder private var pane: some View {
        switch model.pane {
        case .overview: MacScrollPane { MacOverviewPane(model: model, band: band) }
        case .key: MacScrollPane { MacKeyPane(model: model, band: band) }
        case .controls: MacScrollPane { MacControlsPane(model: model, band: band) }
        case .diagnostics: MacScrollPane { MacDiagnosticsPane(model: model, band: band) }
        case .history:
            if let history = model.history {
                MacHistoryView(history: history, bandID: band.id)
            } else {
                MacEmpty(icon: .hardDrive, title: "The history store did not open", text: model.historyFailure ?? "")
            }
        }
    }
}

private struct MacRenameSheet: View {
    let rename: (String) -> Void
    @State private var label: String
    @Environment(\.dismiss) private var dismiss

    init(label: String, rename: @escaping (String) -> Void) {
        self.rename = rename
        _label = State(initialValue: label)
    }

    var body: some View {
        MacDialog(title: "Rename the band", message: "The name is kept on this Mac only.") {
            TextField("Name", text: $label)
                .pixelField()
            HStack(spacing: 12) {
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(.macSecondary)
                    .keyboardShortcut(.cancelAction)
                Button("Rename") {
                    rename(label)
                    dismiss()
                }
                .buttonStyle(.macPrimary)
                .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct MacScrollPane<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: MacSpace.s) { content }
                .frame(maxWidth: 1040, alignment: .topLeading)
                .padding(.horizontal, MacSpace.m)
                .padding(.bottom, MacSpace.m)
                .frame(maxWidth: .infinity)
        }
    }
}
