import SwiftUI

/// The two ways to read a band: its standard sensors without a key, and a session with its key.
struct MacOverviewPane: View {
    @ObservedObject var model: MacAppModel
    let band: MacAppModel.SavedBand

    var body: some View {
        MacColumns {
            sensors
            session
        }
    }

    // MARK: standard sensors

    private var sensors: some View {
        let scanner = model.scanner
        let active = model.sensorsActive(band.id)
        return MacCard(title: "Standard sensors", systemImage: "heart.text.square",
                       note: "Battery and heart rate through the standard Bluetooth services. No key and no login, and nothing is changed on the band.") {
            SensorFigures(scanner: scanner, active: active)
            Button(active ? "Stop reading" : "Read sensors") {
                if active { model.stopSensors() } else { model.readSensors(band.id) }
            }
            .buttonStyle(active ? .macSecondary : .macPrimary)
            .disabled(!active && model.sessionBusy)
            .help(active ? "Stop reading the standard sensors" :
                model.sessionBusy ? "A band session runs. Stop it first." : "Connects to this band and asks for the two standard values")
            MacText(model.standardBand == band.id ? scanner.status : "Not reading. This Mac holds no connection to the band.",
                    secondary: true)
                .textSelection(.enabled)
            MacBanner(tone: .info, title: "No heart rate?",
                      text: "On the band, open Settings › Workout settings › HR broadcast and turn it on, or start a workout. A band that is paired with a phone can ignore a Mac: the attempt then ends after 20 seconds and says so.")
        }
    }

    private struct SensorFigures: View {
        @ObservedObject var scanner: MacScanner
        let active: Bool

        var body: some View {
            HStack(alignment: .top, spacing: MacSpace.l) {
                MacFigure(title: "Heart rate", value: active ? scanner.heartRate.map { "\($0)" } : nil, unit: "bpm", tint: MacColor.heart)
                MacFigure(title: "Battery", value: active ? scanner.battery.map { "\($0)" } : nil, unit: "%")
            }
        }
    }

    // MARK: session with the key

    private var session: some View {
        let hasKey = model.hasKey(band.id)
        let readout = model.readout(for: band.id)
        let progress = model.progress(for: band.id)
        let ended = model.sessions[band.id]
        let idle = !model.sessionBusy
        return MacCard(title: "Band session", systemImage: "lock.open",
                       note: "With this band's key: battery, live statistics and the files the band stored. A sync never deletes a file on the band.") {
            if !hasKey {
                MacBanner(tone: .info, title: "No key on this Mac",
                          text: "A session needs the key of this band's pairing. Add it, or pair the band, under Key & pairing.") {
                    Button("Key & pairing") { model.pane = .key }
                        .buttonStyle(.macSecondary)
                }
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: MacSpace.s, alignment: .topLeading)],
                      alignment: .leading, spacing: MacSpace.s) {
                MacFigure(title: readout?.charging == true ? "Battery, charging" : "Battery",
                          value: readout?.battery.map { "\($0)" }, unit: "%")
                MacFigure(title: "Heart rate", value: readout?.stats.flatMap { $0.heartRate > 0 ? "\($0.heartRate)" : nil },
                          unit: "bpm", tint: MacColor.heart)
                MacFigure(title: "Steps today", value: readout?.stats.map { Int($0.steps).formatted() }, tint: MacColor.activity)
                MacFigure(title: "Active energy", value: readout?.stats.map { Int($0.calories).formatted() }, unit: "kcal")
                MacFigure(title: "Hours with standing", value: readout?.stats.map { "\($0.standingHours)" })
            }
            if let progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    MacText(progress)
                }
                .accessibilityElement(children: .combine)
                if let files = readout?.files, files.total > 0 {
                    ProgressView(value: Double(min(files.done, files.total)), total: Double(files.total)) {
                        Text("\(files.done) of \(files.total) files")
                            .font(.fb(MacType.caption))
                            .foregroundStyle(MacColor.textSecondary)
                    }
                }
            } else if model.running != nil {
                MacText("A session with another band runs. Stop it to use this band.", secondary: true)
            } else if let ended, !ended.action.isCommand, ended.action != .readSettings {
                MacBanner(ended.verdict)
                MacText(readout == nil ? "Ended \(ended.at.formatted(date: .omitted, time: .shortened))."
                                       : "The values are from the session that ended \(ended.at.formatted(date: .omitted, time: .shortened)). No connection is open now.",
                        secondary: true)
            } else {
                MacText("No session yet in this run. Check logs in and reads once, Live reads for up to two minutes, Sync also brings the band's files to this Mac.",
                        secondary: true)
            }
            HStack(spacing: 8) {
                Button("Check") { model.check(band.id) }
                    .buttonStyle(.macPrimary)
                    .disabled(!hasKey || !idle)
                Button("Live") { model.live(band.id) }
                    .buttonStyle(.macSecondary)
                    .disabled(!hasKey || !idle)
                Button("Sync") { model.sync(band.id) }
                    .buttonStyle(.macSecondary)
                    .disabled(!hasKey || !idle || model.history == nil)
                    .help(model.history == nil ? "The history store did not open" : "Fetches the band's files and stores them on this Mac")
                if model.running?.band == band.id {
                    Button("Stop") { model.stop() }
                        .buttonStyle(.macDestructive)
                }
            }
        }
    }
}
