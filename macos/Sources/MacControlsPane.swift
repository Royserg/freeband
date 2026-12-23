import SwiftUI

/// Commands for a band with a key: clock, find, a notification and the health monitoring settings.
/// Each one is a short session of its own: log in, send, let go. None deletes or resets anything.
struct MacControlsPane: View {
    @ObservedObject var model: MacAppModel
    let band: MacAppModel.SavedBand

    @State private var title = ""
    @State private var message = ""

    var body: some View {
        if !model.hasKey(band.id) {
            MacBanner(tone: .info, title: "No key on this Mac",
                      text: "Controls log in to the band, so they need the key of its pairing. Add it, or pair the band, under Key & pairing.") {
                Button("Key & pairing") { model.pane = .key }
                    .buttonStyle(.macSecondary)
            }
        }
        result
        catalog(.watchFaces)
        catalog(.nativeApps)
        MacColumns {
            VStack(spacing: MacSpace.s) {
                clock
                find
            }
            notification
        }
        monitoring
    }

    private var ready: Bool { model.hasKey(band.id) && !model.sessionBusy }

    @ViewBuilder private var result: some View {
        if let current = model.running, current.band == band.id, current.action.isCommand || current.action == .readSettings,
           let progress = model.progress(for: band.id) {
            HStack(spacing: MacSpace.s) {
                MacProgressLine(text: progress)
                Button("Stop") { model.stop() }
                    .buttonStyle(.macDestructive)
            }
        } else if let ended = model.sessions[band.id], ended.action.isCommand || ended.action == .readSettings {
            MacBanner(ended.verdict)
        }
    }

    private func catalog(_ catalog: BandCatalog) -> some View {
        let apps = catalog == .nativeApps
        let current = model.running
        let action = current?.band == band.id ? current?.action : nil
        let applying = action?.catalog == catalog ? action?.face : nil
        let result = model.sessions[band.id]
        let previous = result?.action.catalog == catalog ? result?.verdict.detail : nil
        return MacCard(title: apps ? "Native apps" : "Watch faces",
                       icon: apps ? .layoutGrid : .watch,
                       note: "Band 10 Pro · 336 × 480") {
            if apps {
                MacText("Use Monoband on iPhone for experimental Minutape setup. This check only reads the separate Xiaomi Quick App list.",
                        secondary: true)
                if action == .checkQuickApps {
                    if let progress = model.progress(for: band.id) { MacProgressLine(text: progress) }
                    Button("Stop", action: model.stop).buttonStyle(.macDestructive)
                } else {
                    if let previous { MacText(previous) }
                    Button("Check Quick Apps") { model.checkQuickApps(band.id) }
                        .buttonStyle(.macPrimary)
                        .disabled(!ready)
                }
            } else {
                FaceGallery(canApply: ready, applying: applying,
                            status: applying == nil ? previous : model.progress(for: band.id),
                            percent: current?.releasing == true ? nil : model.link?.faceProgress?.percent,
                            apply: { model.apply($0, to: band.id) }, stop: model.stop)
                    .id(band.id)
            }
        }
    }

    private var clock: some View {
        MacCard(title: "Clock", icon: .clock,
                note: "Sets the band’s date, time and time zone to this Mac’s.") {
            Button("Set the clock now") { model.setClock(band.id) }
                .buttonStyle(.macSecondary)
                .disabled(!ready)
        }
    }

    private var find: some View {
        MacCard(title: "Find the band", icon: .vibrate,
                note: "Makes the band vibrate so you can find it. Some watches accept the command and do nothing.") {
            HStack(spacing: 8) {
                Button("Vibrate") { model.findBand(band.id, start: true) }
                    .buttonStyle(.macSecondary)
                Button("Stop vibrating") { model.findBand(band.id, start: false) }
                    .buttonStyle(.macSecondary)
            }
            .disabled(!ready)
        }
    }

    private var notification: some View {
        MacCard(title: "Notification", icon: .bell,
                note: "Shows a message on the band. The text goes to the band only.") {
            TextField("Title", text: $title, prompt: .placeholder("Title"))
                .pixelField()
            TextField("Message", text: $message, prompt: .placeholder("Message"), axis: .vertical)
                .pixelField()
                .lineLimit(2...4)
            Button("Send to the band") { model.notify(band.id, title: title, body: message) }
                .buttonStyle(.macSecondary)
                .disabled(!ready || (title.isEmpty && message.isEmpty))
        }
    }

    private var monitoring: some View {
        let read = model.settings[band.id] ?? [:]
        return MacCard(title: "Health monitoring", icon: .activity,
                       note: "How often the band measures. Read the settings first. A change is written only when you press Apply, and the row then shows what the band answers.") {
            Button(read.isEmpty ? "Read from the band" : "Read again") { model.readSettings(band.id) }
                .buttonStyle(.macSecondary)
                .disabled(!ready)
            if read.isEmpty {
                MacText("No setting to show. Monoband shows a setting only as the band returned it at the last read.", secondary: true)
            }
            if let body = read[.heartRate], let mode = MiMonitoring.heartRateMode(body) {
                MacSettingRow(title: "Heart rate", current: mode, options: Self.heartRateOptions(mode), enabled: ready) {
                    model.write(.heartRate, MiMonitoring.heartRate(body, mode: $0), on: band.id)
                }
                if let sleep = MiMonitoring.sleepHeartRate(body) {
                    MacSettingRow(title: "Heart rate during sleep", current: sleep, options: Self.onOff, enabled: ready) {
                        model.write(.heartRate, MiMonitoring.heartRate(body, sleep: $0), on: band.id)
                    }
                }
            }
            if let body = read[.spo2], let mode = MiMonitoring.spo2Mode(body) {
                MacSettingRow(title: "Blood oxygen", current: mode, options: Self.spo2Options(mode), enabled: ready) {
                    model.write(.spo2, MiMonitoring.spo2(body, mode: $0), on: band.id)
                }
            }
            if let body = read[.stress], let allDay = MiMonitoring.stressAllDay(body) {
                MacSettingRow(title: "Stress, all day", current: allDay, options: Self.onOff, enabled: ready) {
                    model.write(.stress, MiMonitoring.stress(body, allDay: $0), on: band.id)
                }
            }
            if !read.isEmpty {
                MacText("Writing the heart rate interval was tried on a Band 10 Pro. The other writes are not tried on a band yet.", secondary: true)
            }
        }
    }

    private static let onOff: [(value: Bool, name: String)] = [(false, "Off"), (true, "On")]

    /// Off, smart, 1, 10 and 30 minutes, plus the band's own interval when it is another one.
    private static func heartRateOptions(_ mode: MiMonitoring.HeartRateMode) -> [(value: MiMonitoring.HeartRateMode, name: String)] {
        var minutes = [1, 10, 30]
        if case .every(let own) = mode, !minutes.contains(own) { minutes.append(own) }
        return [(.off, "Off"), (.smart, "Smart")] + minutes.sorted().map { (.every($0), $0 == 1 ? "Every minute" : "Every \($0) minutes") }
    }

    /// "During sleep" is listed only when the band reports it, as on the phone: a Band 10 accepts it and shows it as off.
    private static func spo2Options(_ mode: Int) -> [(value: Int, name: String)] {
        var options = [(0, "Off"), (2, "All day")]
        if mode == 1 { options.insert((1, "During sleep"), at: 1) }
        if !options.contains(where: { $0.0 == mode }) { options.append((mode, "Mode \(mode)")) }
        return options.map { (value: $0.0, name: $0.1) }
    }
}

/// One setting: what the band has, a choice, and Apply. Nothing is written before Apply.
private struct MacSettingRow<Value: Hashable>: View {
    let title: String
    let current: Value
    let options: [(value: Value, name: String)]
    let enabled: Bool
    let apply: (Value) -> Void

    @State private var choice: Value?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: MacSpace.s) {
                PixelSelect(title: title, selection: Binding(get: { choice ?? current }, set: { choice = $0 }),
                            options: options.map(\.value), label: name)
                    .padding(.horizontal, 12)
                    .pixelFrame(.control)
                    .frame(maxWidth: 420)
                Button("Apply") {
                    if let choice { apply(choice) }
                }
                .buttonStyle(.macSecondary)
                .disabled(!enabled || choice == nil || choice == current)
            }
            Text("On the band: \(name(current))")
                .font(.pixel(MacType.caption))
                .foregroundStyle(PixelColor.dim)
        }
        .onChange(of: current) { choice = nil }
    }

    private func name(_ value: Value) -> String {
        options.first { $0.value == value }?.name ?? "unknown"
    }
}
