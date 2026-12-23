import SwiftData
import SwiftUI

/// How often the band measures (docs/CAPABILITIES.md §9.1-9.3). Opening the screen reads the
/// settings from the band; a change is written and read back, so a row always shows the band's
/// own answer. A setting the band didn't return has no row.
struct MonitoringView: View {
    let bandID: UUID

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var link: BandLink
    @Query private var matches: [Band]

    init(bandID: UUID) {
        self.bandID = bandID
        _matches = Query(filter: #Predicate<Band> { $0.id == bandID })
    }

    private var band: Band? { matches.first }
    private var busy: Bool { link.phase.isBusy }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.l) {
                if let band {
                    settings(band)
                }
            }
            .padding(.horizontal, FBSpace.gutter)
            .padding(.vertical, FBSpace.m)
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .fbScreen()
        .disabled(busy)
        .pixelNavigationBar(String(localized: "Health monitoring"))
        .onAppear { if let band, !busy { model.readMonitoring(band) } }
    }

    @ViewBuilder private func settings(_ band: Band) -> some View {
        let heartRate = model.monitoring(band, .heartRate)
        let spo2 = model.monitoring(band, .spo2)
        let stress = model.monitoring(band, .stress)
        if heartRate == nil, spo2 == nil, stress == nil {
            Card {
                VStack(alignment: .leading, spacing: FBSpace.s) {
                    HStack(alignment: .firstTextBaseline, spacing: FBSpace.s) {
                        if busy { PixelSpinner() }
                        Text(busy ? String(localized: "Reading from the band…")
                                  : String(localized: "Couldn't read the settings. Close Mi Fitness, keep the band close and try again."))
                            .textStyle(.body)
                            .foregroundStyle(.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !busy {
                        Button(String(localized: "Try again")) { model.readMonitoring(band) }
                            .buttonStyle(.fbSecondary(fullWidth: true))
                    }
                }
            }
        }
        if let heartRate, let mode = MiMonitoring.heartRateMode(heartRate) {
            VStack(alignment: .leading, spacing: FBSpace.xs) {
                Card {
                    VStack(alignment: .leading, spacing: FBSpace.xs) {
                        PixelSelect(title: String(localized: "Heart rate"), selection: Binding(get: { mode }, set: {
                            model.writeMonitoring(band, .heartRate, MiMonitoring.heartRate(heartRate, mode: $0))
                        }), options: [.off, .smart] + Self.intervals(mode).map(MiMonitoring.HeartRateMode.every),
                                    label: Self.label)
                        if let sleep = MiMonitoring.sleepHeartRate(heartRate) {
                            PixelDivider()
                            toggle(String(localized: "Heart rate during sleep"), isOn: Binding(get: { sleep }, set: {
                                model.writeMonitoring(band, .heartRate, MiMonitoring.heartRate(heartRate, sleep: $0))
                            }))
                        }
                    }
                }
                Footnote(String(localized: "Every minute gives Strain and resting heart rate the most to work with, and uses the most battery."))
            }
        }
        if let spo2, let mode = MiMonitoring.spo2Mode(spo2) {
            Card {
                // shortcut: "during sleep" (1) is only listed when the band reports it; a Band 10
                // accepts it but shows it as off. List it for all once a band is seen to honour it.
                PixelSelect(title: String(localized: "Blood oxygen"), selection: Binding(get: { mode }, set: {
                    model.writeMonitoring(band, .spo2, MiMonitoring.spo2(spo2, mode: $0))
                }), options: mode == 1 ? [0, 1, 2] : [0, 2]) {
                    switch $0 {
                    case 0: String(localized: "Off")
                    case 1: String(localized: "During sleep")
                    default: String(localized: "All day")
                    }
                }
            }
        }
        if let stress, let allDay = MiMonitoring.stressAllDay(stress) {
            Card {
                toggle(String(localized: "Stress, all day"), isOn: Binding(get: { allDay }, set: {
                    model.writeMonitoring(band, .stress, MiMonitoring.stress(stress, allDay: $0))
                }))
            }
        }
    }

    private func toggle(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .textStyle(.body)
                .foregroundStyle(.textPrimary)
        }
        .toggleStyle(.pixel)
    }

    private static func label(_ mode: MiMonitoring.HeartRateMode) -> String {
        switch mode {
        case .off: String(localized: "Off")
        case .smart: String(localized: "Smart")
        case .every(let minutes): FBFormat.duration(minutes: Double(minutes))
        }
    }

    /// 1, 10 and 30 minutes, plus the band's own interval when it is another one.
    private static func intervals(_ mode: MiMonitoring.HeartRateMode) -> [Int] {
        var all = [1, 10, 30]
        if case .every(let minutes) = mode, !all.contains(minutes) { all.append(minutes) }
        return all.sorted()
    }
}
