import SwiftUI

/// The window: the user's bands and the search on the left, the selected band on the right.
struct MacRootView: View {
    @ObservedObject var model: MacAppModel

    var body: some View {
        NavigationSplitView {
            MacSidebar(model: model)
                .navigationSplitViewColumnWidth(min: 230, ideal: 270, max: 340)
        } detail: {
            Group {
                if let band = model.selectedBand {
                    MacBandView(model: model, band: band)
                } else {
                    MacWelcome(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(MacColor.canvas)
        }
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
        .confirmationDialog("Remove \(removing?.label ?? "this band") from this Mac?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { band in
            Button("Remove Band and Its Key", role: .destructive) { model.removeBand(band.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The band leaves this list and its key is removed from this Mac's Keychain. Nothing is sent to the band: it is not unpaired or reset. The history already stored stays on this Mac.")
        }
    }

    private var list: some View {
        let scanner = model.scanner
        return List(selection: Binding(get: { model.selection }, set: { model.select($0) })) {
            Section("On this Mac") {
                if model.bands.isEmpty {
                    Text("No band yet. Search, then pick yours.")
                        .font(.fb(MacType.caption))
                        .foregroundStyle(.secondary)
                }
                ForEach(model.bands) { band in
                    MacDeviceRow(name: band.label, detail: detail(of: band),
                                 rssi: scanner.devices.first { $0.id == band.id }?.rssi, heard: heard(band.id))
                        .tag(band.id)
                        .contextMenu {
                            Button("Remove from This Mac…", role: .destructive) { removing = band }
                                .disabled(model.running?.band == band.id)
                        }
                }
            }
            if scanner.scanning || !model.nearby.isEmpty {
                Section("Found nearby") {
                    if model.nearby.isEmpty {
                        Text("Nothing new yet. Keep the band close and awake.")
                            .font(.fb(MacType.caption))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(model.nearby) { device in
                        MacDeviceRow(name: device.name, detail: "Select to add", rssi: device.rssi, heard: true)
                            .tag(device.id)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private var footer: some View {
        let scanner = model.scanner
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(scanner.status)
                .font(.fb(MacType.caption))
                .foregroundStyle(.secondary)
                .lineLimit(3, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .help(scanner.status)
                .accessibilityLabel("Bluetooth status: \(scanner.status)")
            Button {
                if scanner.scanning { model.stopSearch() } else { model.search() }
            } label: {
                HStack(spacing: 6) {
                    if scanner.scanning { ProgressView().controlSize(.small) }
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
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
    }

    private func heard(_ id: UUID) -> Bool {
        model.scanner.devices.contains { $0.id == id }
    }

    private func detail(of band: MacAppModel.SavedBand) -> String {
        if model.running?.band == band.id { return "Session running" }
        if model.sensorsActive(band.id) { return "Standard sensors" }
        if model.scanner.scanning { return heard(band.id) ? "In range" : "Not heard yet" }
        return band.model ?? "Saved"
    }
}

private struct MacDeviceRow: View {
    let name: String
    let detail: String
    let rssi: Int?
    let heard: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "applewatch.side.right")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(name)
                    .font(.fb(MacType.subhead))
                    .lineLimit(1)
                Text(detail)
                    .font(.fb(MacType.caption))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if let rssi {
                Image(systemName: "cellularbars", variableValue: Self.strength(rssi))
                    .foregroundStyle(.secondary)
                    .help("\(rssi) dBm")
                    .accessibilityLabel("Signal \(rssi) dBm")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    /// -90 dBm and weaker is nothing, -50 dBm and stronger is full.
    private static func strength(_ rssi: Int) -> Double {
        min(1, max(0, Double(rssi + 90) / 40))
    }
}

// MARK: - No selection

private struct MacWelcome: View {
    @ObservedObject var model: MacAppModel

    var body: some View {
        VStack(spacing: MacSpace.s) {
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(MacColor.textSecondary)
                .accessibilityHidden(true)
            Text(model.bands.isEmpty ? "Find your band" : "Choose a band")
                .font(.fb(MacType.title))
                .foregroundStyle(MacColor.textPrimary)
            Text(model.bands.isEmpty
                ? "Search lists nearby Xiaomi bands and heart rate sensors. Pick yours to save it here. Only the optional Pair with Xiaomi setup uses the Internet."
                : "Pick a band on the left. Nothing connects until you ask.")
                .font(.fb(MacType.body))
                .foregroundStyle(MacColor.textSecondary)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 460)
            if model.bands.isEmpty, !model.scanner.scanning {
                Button("Search for bands") { model.search() }
                    .buttonStyle(.macPrimary)
                    .disabled(model.sessionBusy || model.scanner.monitoring)
            }
            if model.scanner.scanning {
                MacChip(text: "Searching…", busy: true)
            }
        }
        .padding(MacSpace.xl)
    }
}

// MARK: - A band

private struct MacBandView: View {
    @ObservedObject var model: MacAppModel
    let band: MacAppModel.SavedBand
    @State private var renaming = false
    @State private var newLabel = ""
    @State private var removing = false

    var body: some View {
        VStack(spacing: 0) {
            header
            Picker("View", selection: $model.pane) {
                ForEach(MacAppModel.Pane.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("View")
            .fixedSize()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, MacSpace.m)
            .padding(.bottom, MacSpace.s)
            notices
            pane
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if model.sessionBusy {
                    Button("Stop", systemImage: "stop.fill") { model.stop() }
                        .help("Stop the running band session")
                }
            }
        }
        .alert("Rename the band", isPresented: $renaming) {
            TextField("Name", text: $newLabel)
            Button("Rename") { model.rename(band.id, to: newLabel) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The name is kept on this Mac only.")
        }
        .confirmationDialog("Remove \(band.label) from this Mac?", isPresented: $removing) {
            Button("Remove Band and Its Key", role: .destructive) { model.removeBand(band.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The band leaves this list and its key is removed from this Mac's Keychain. Nothing is sent to the band: it is not unpaired or reset. The history already stored stays on this Mac.")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: MacSpace.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(band.label)
                    .font(.fb(MacType.figureM))
                    .foregroundStyle(MacColor.textPrimary)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.fb(MacType.subhead))
                    .foregroundStyle(MacColor.textSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: MacSpace.s)
            state
            Menu {
                Button("Rename…") {
                    newLabel = band.label
                    renaming = true
                }
                Button("Remove from This Mac…", role: .destructive) { removing = true }
                    .disabled(model.running?.band == band.id)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Band options")
        }
        .padding(.horizontal, MacSpace.m)
        .padding(.top, MacSpace.s)
        .padding(.bottom, 12)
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
                    .background(MacColor.surface)
            } else {
                ContentUnavailableView {
                    Label("The history store did not open", systemImage: "externaldrive.badge.exclamationmark")
                } description: {
                    Text(model.historyFailure ?? "")
                }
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
