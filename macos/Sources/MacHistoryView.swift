import Charts
import SwiftUI
import UniformTypeIdentifiers

/// The history of one band: its days on the left, the chosen day on the right, and the export.
struct MacHistoryView: View {
    @ObservedObject private var history: MacHistory
    private let bandID: UUID
    @State private var selectedDay: Int?
    @State private var document: MacHistoryDocument?
    @State private var isExporting = false
    @State private var exportNote: ExportNote?

    private struct ExportNote: Equatable {
        var text: String
        var failed: Bool
    }

    init(history: MacHistory, bandID: UUID) {
        self.history = history
        self.bandID = bandID
    }

    var body: some View {
        let snapshot = history.snapshot(bandID)
        VStack(spacing: 0) {
            header(snapshot)
            Divider()
            notices(snapshot)
            content(snapshot)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 560, minHeight: 360)
        .fileExporter(isPresented: $isExporting, document: document, contentType: .json,
                      defaultFilename: "freeband-history-\(DayKey.current().string)") { result in
            document = nil
            switch result {
            case .success(let url):
                exportNote = ExportNote(text: "Saved \(url.lastPathComponent).", failed: false)
            case .failure(let error):
                exportNote = ExportNote(text: "The export was not saved: \(MacHistory.describe(error))", failed: true)
            }
        }
        .onChange(of: bandID) {
            selectedDay = nil
            exportNote = nil
        }
    }

    // MARK: header

    private func header(_ snapshot: MacHistorySnapshot) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("History").font(.title2.weight(.semibold))
                Text(MacHistoryFormat.status(snapshot))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if history.isProcessing {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel("Reading the band's files")
            }
            Button {
                export()
            } label: {
                Label("Export…", systemImage: "square.and.arrow.up")
            }
            .disabled(snapshot.days.isEmpty || snapshot.loadError != nil)
            .help("Save this band's history as a JSON file on this Mac")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func export() {
        do {
            document = MacHistoryDocument(data: try history.exportJSON(bandID))
            exportNote = nil
            isExporting = true
        } catch {
            exportNote = ExportNote(text: "The export could not be made: \(MacHistory.describe(error))", failed: true)
        }
    }

    // MARK: notices

    @ViewBuilder
    private func notices(_ snapshot: MacHistorySnapshot) -> some View {
        if let error = history.lastError {
            MacHistoryNotice(systemImage: "exclamationmark.triangle.fill", tint: .orange,
                             text: "The history store reported an error: \(error)") {
                Button("Dismiss") { history.clearError() }
            }
        }
        if let note = exportNote {
            MacHistoryNotice(systemImage: note.failed ? "exclamationmark.triangle.fill" : "checkmark.circle.fill",
                             tint: note.failed ? .orange : .green, text: note.text) {
                Button("Dismiss") { exportNote = nil }
            }
        }
        if !snapshot.problems.isEmpty {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(snapshot.problems) { problem in
                        Text("\(problem.kind) · \(MacHistoryFormat.problem(problem.status))\(problem.note.isEmpty ? "" : " · \(problem.note)")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
            } label: {
                Label("\(snapshot.problems.count) of the band's files could not be read in full. They are kept as received.",
                      systemImage: "doc.badge.ellipsis")
                    .font(.callout)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
    }

    // MARK: content

    @ViewBuilder
    private func content(_ snapshot: MacHistorySnapshot) -> some View {
        if let error = snapshot.loadError {
            ContentUnavailableView {
                Label("The history could not be read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(error)
            }
        } else if snapshot.days.isEmpty {
            ContentUnavailableView {
                Label("No history yet", systemImage: "calendar")
            } description: {
                Text(snapshot.fileCount == 0
                    ? "Sync this band to bring its steps, sleep and measurements to this Mac."
                    : "The band's files are stored, and none of them holds a day that can be shown yet.")
            }
        } else {
            let chosen = snapshot.days.first { $0.id == selectedDay } ?? snapshot.days[0]
            HStack(spacing: 0) {
                List(snapshot.days, selection: Binding<Int?>(get: { chosen.id }, set: { selectedDay = $0 })) { day in
                    MacHistoryDayRow(day: day)
                }
                .listStyle(.inset)
                .frame(width: 230)
                Divider()
                ScrollView {
                    MacHistoryDayDetail(day: chosen)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

/// The JSON a user saves with Export.
struct MacHistoryDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.json]

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private struct MacHistoryNotice<Actions: View>: View {
    let systemImage: String
    let tint: Color
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: systemImage).foregroundStyle(tint)
                Text(text)
                    .font(.callout)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                actions
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
    }
}

// MARK: the day list

private struct MacHistoryDayRow: View {
    let day: MacHistoryDay

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(MacHistoryFormat.day(day.day))
                .font(.body.weight(.medium))
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.vertical, 2)
    }

    private var summary: String {
        var parts: [String] = []
        if let steps = day.steps { parts.append("\(steps.formatted()) steps") }
        if let night = day.night { parts.append("\(MacHistoryFormat.duration(minutes: night.metrics.totalSleepMinutes)) sleep") }
        if parts.isEmpty, let resting = day.hrResting ?? day.hrAvg { parts.append("\(resting) bpm") }
        if parts.isEmpty, !day.readings.isEmpty { parts.append(day.readings.count == 1 ? "1 measurement" : "\(day.readings.count) measurements") }
        if parts.isEmpty, !day.workouts.isEmpty { parts.append(day.workouts.count == 1 ? "1 workout" : "\(day.workouts.count) workouts") }
        return parts.joined(separator: " · ")
    }
}

// MARK: one day

/// Everything stored for one day. Only what the band sent is shown: a value that is missing
/// has no tile, and a section without values is left out.
struct MacHistoryDayDetail: View {
    let day: MacHistoryDay

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(MacHistoryFormat.longDay(day.day)).font(.title3.weight(.semibold))
            if day.hasActivity { activity }
            ForEach(day.sleeps) { sleep in
                MacHistorySleepSection(sleep: sleep, score: sleep.id == day.night?.id ? day.sleepScore : nil)
            }
            if day.hasVitals { vitals }
            if !day.readings.isEmpty { readings }
            if !day.workouts.isEmpty { workouts }
            if day.sleepScore != nil || day.recoveryScore != nil || day.strain != nil {
                Text("Sleep score, recovery and strain are Freeband's own estimates from the band's data.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var activity: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                MacHistoryTiles {
                    if let steps = day.steps { MacHistoryTile(title: "Steps", value: steps.formatted()) }
                    if let metres = day.distanceMeters { MacHistoryTile(title: "Distance", value: MacHistoryFormat.distance(metres)) }
                    if let kcal = day.activeCalories { MacHistoryTile(title: "Active energy", value: "\(kcal.formatted()) kcal") }
                    if let kcal = day.totalCalories { MacHistoryTile(title: "Total energy", value: "\(kcal.formatted()) kcal") }
                    if let hours = day.standingHours { MacHistoryTile(title: "Hours with standing", value: "\(hours)") }
                    if let strain = day.strain { MacHistoryTile(title: "Strain", value: strain.formatted(.number.precision(.fractionLength(1)))) }
                }
                if day.hourlySteps.contains(where: { $0 > 0 }) {
                    Chart(Array(day.hourlySteps.enumerated()), id: \.offset) { hour, steps in
                        RectangleMark(xStart: .value("Hour", Double(hour) + 0.1), xEnd: .value("Hour", Double(hour) + 0.9),
                                      yStart: .value("Steps", 0), yEnd: .value("Steps", steps))
                            .foregroundStyle(Color.green)
                    }
                    .chartXScale(domain: 0 ... 24)
                    .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 24]) }
                    .frame(height: 120)
                    .accessibilityLabel("Steps per hour")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Label("Activity", systemImage: "figure.walk")
        }
    }

    private var vitals: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                MacHistoryTiles {
                    if let resting = day.hrResting { MacHistoryTile(title: "Resting heart rate", value: "\(resting) bpm") }
                    if let low = day.hrMin, let high = day.hrMax { MacHistoryTile(title: "Heart rate range", value: "\(low)–\(high) bpm") }
                    if let average = day.hrAvg { MacHistoryTile(title: "Average heart rate", value: "\(average) bpm") }
                    if let hrv = day.hrv { MacHistoryTile(title: "HRV (RMSSD, night)", value: "\(Int(hrv.rounded())) ms") }
                    if let oxygen = day.spo2Avg { MacHistoryTile(title: "Blood oxygen", value: "\(oxygen) %") }
                    if let lowest = day.spo2Min { MacHistoryTile(title: "Lowest blood oxygen", value: "\(lowest) %") }
                    if let stress = day.stressAvg {
                        MacHistoryTile(title: "Stress", value: MacHistoryFormat.stress(average: stress, low: day.stressMin, high: day.stressMax))
                    }
                    if let recovery = day.recoveryScore { MacHistoryTile(title: "Recovery", value: "\(recovery)") }
                }
                if day.heartRate.count > 1 {
                    Chart(MacHistoryFormat.runs(day.heartRate), id: \.point.minute) { item in
                        LineMark(x: .value("Hour", Double(item.point.minute) / 60), y: .value("bpm", item.point.bpm),
                                 series: .value("Run", item.run))
                            .foregroundStyle(Color.red)
                    }
                    .chartXScale(domain: 0 ... 24)
                    .chartXAxis { AxisMarks(values: [0, 6, 12, 18, 24]) }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .frame(height: 120)
                    .accessibilityLabel("Heart rate through the day")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Label("Heart and vitals", systemImage: "heart")
        }
    }

    private var readings: some View {
        GroupBox {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(day.readings) { reading in
                    GridRow {
                        Text(MacHistoryFormat.time(reading.ts, offsetMinutes: day.tzOffsetMinutes))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                        Text(MacHistoryFormat.readingKind(reading.kind))
                        Text(MacHistoryFormat.readingValue(reading)).monospacedDigit()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Label("Measured on the band", systemImage: "waveform.path.ecg")
        }
    }

    private var workouts: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(day.workouts) { workout in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(MacHistoryFormat.sport(workout.sport)) · \(MacHistoryFormat.time(workout.start, offsetMinutes: day.tzOffsetMinutes))")
                            .font(.headline)
                        MacHistoryTiles {
                            MacHistoryTile(title: "Duration", value: MacHistoryFormat.duration(minutes: Double(workout.activeSeconds) / 60))
                            if let metres = workout.distanceMeters { MacHistoryTile(title: "Distance", value: MacHistoryFormat.distance(metres)) }
                            if let kcal = workout.calories { MacHistoryTile(title: "Active energy", value: "\(kcal.formatted()) kcal") }
                            if let average = workout.hrAvg { MacHistoryTile(title: "Average heart rate", value: "\(average) bpm") }
                            if let high = workout.hrMax { MacHistoryTile(title: "Highest heart rate", value: "\(high) bpm") }
                            if let steps = workout.steps { MacHistoryTile(title: "Steps", value: steps.formatted()) }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Label("Workouts", systemImage: "figure.run")
        }
    }
}

private struct MacHistorySleepSection: View {
    let sleep: MacHistorySleep
    let score: Int?

    /// Bottom row first.
    private static let stages: [(kind: StageKind, name: String, color: Color)] = [
        (.deep, "Deep", .indigo), (.light, "Light", .blue), (.rem, "REM", .cyan), (.awake, "Awake", .orange),
    ]

    var body: some View {
        let m = sleep.metrics
        GroupBox {
            VStack(alignment: .leading, spacing: 12) {
                Text("\(MacHistoryFormat.time(m.bedTime, offsetMinutes: sleep.tzOffsetMinutes)) – \(MacHistoryFormat.time(m.wakeTime, offsetMinutes: sleep.tzOffsetMinutes))")
                    .font(.headline)
                    .monospacedDigit()
                MacHistoryTiles {
                    MacHistoryTile(title: "Asleep", value: MacHistoryFormat.duration(minutes: m.totalSleepMinutes))
                    MacHistoryTile(title: "In bed", value: MacHistoryFormat.duration(minutes: m.inBedMinutes))
                    if let score { MacHistoryTile(title: "Sleep score", value: "\(score)") }
                    if m.stagesAvailable {
                        if let deep = m.deepMinutes { MacHistoryTile(title: "Deep", value: MacHistoryFormat.duration(minutes: deep)) }
                        if let light = m.lightMinutes { MacHistoryTile(title: "Light", value: MacHistoryFormat.duration(minutes: light)) }
                        if let rem = m.remMinutes { MacHistoryTile(title: "REM", value: MacHistoryFormat.duration(minutes: rem)) }
                    }
                    if let awake = m.awakeMinutes { MacHistoryTile(title: "Awake", value: MacHistoryFormat.duration(minutes: awake)) }
                    if let wakings = m.wakeCount { MacHistoryTile(title: "Times awake", value: "\(wakings)") }
                    if let average = m.hrAverage { MacHistoryTile(title: "Sleeping heart rate", value: "\(Int(average.rounded())) bpm") }
                    if let lowest = m.hrMinimum { MacHistoryTile(title: "Lowest heart rate", value: "\(Int(lowest.rounded())) bpm") }
                    if let oxygen = m.spo2Average { MacHistoryTile(title: "Blood oxygen", value: "\(Int(oxygen.rounded())) %") }
                }
                let shown = sleep.segments.compactMap { segment in
                    Self.stages.firstIndex { $0.kind == segment.stage }.map { (segment: segment, row: $0) }
                }
                if m.stagesAvailable, !shown.isEmpty {
                    Chart(Array(shown.enumerated()), id: \.offset) { _, item in
                        RectangleMark(xStart: .value("From", item.segment.start), xEnd: .value("To", item.segment.end),
                                      yStart: .value("Stage", Double(item.row) + 0.15), yEnd: .value("Stage", Double(item.row) + 0.85))
                            .foregroundStyle(Self.stages[item.row].color)
                    }
                    .chartYScale(domain: 0 ... Double(Self.stages.count))
                    .chartYAxis {
                        AxisMarks(position: .leading, values: Self.stages.indices.map { Double($0) + 0.5 }) { value in
                            AxisValueLabel {
                                if let middle = value.as(Double.self) { Text(Self.stages[Int(middle)].name) }
                            }
                        }
                    }
                    .chartXAxis {
                        AxisMarks { _ in
                            AxisGridLine()
                            AxisValueLabel(format: MacHistoryFormat.timeStyle(offsetMinutes: sleep.tzOffsetMinutes))
                        }
                    }
                    .frame(height: 110)
                    .accessibilityLabel("Sleep stages through the night")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
        } label: {
            Label(sleep.isNap ? "Nap" : "Sleep", systemImage: sleep.isNap ? "powersleep" : "bed.double")
        }
    }
}

// MARK: parts

private struct MacHistoryTiles<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 12, alignment: .topLeading)], alignment: .leading, spacing: 10) {
            content
        }
    }
}

private struct MacHistoryTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.title3.weight(.medium))
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

enum MacHistoryFormat {
    static func status(_ snapshot: MacHistorySnapshot) -> String {
        var parts: [String] = []
        if !snapshot.days.isEmpty { parts.append(snapshot.days.count == 1 ? "1 day" : "\(snapshot.days.count) days") }
        if let last = snapshot.lastFetched {
            parts.append("last file received \(last.formatted(date: .abbreviated, time: .shortened))")
        }
        if let battery = snapshot.battery { parts.append("battery \(battery.level) %") }
        return parts.isEmpty ? "Stored on this Mac only" : parts.joined(separator: " · ")
    }

    static func problem(_ status: String) -> String {
        switch status {
        case ParseStatus.crc.rawValue: return "checksum does not match"
        case ParseStatus.partial.rawValue: return "read in part"
        default: return "not understood"
        }
    }

    /// A day key names a calendar day, so it is formatted in UTC whatever the Mac's zone.
    static func day(_ day: DayKey) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).day().month(.abbreviated).year()
        style.timeZone = .gmt
        return day.start(offsetMinutes: 0).formatted(style)
    }

    static func longDay(_ day: DayKey) -> String {
        var style = Date.FormatStyle(date: .complete, time: .omitted)
        style.timeZone = .gmt
        return day.start(offsetMinutes: 0).formatted(style)
    }

    /// Clock times in the band's own offset: a night reads the same after the Mac travels.
    static func timeStyle(offsetMinutes: Int) -> Date.FormatStyle {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(secondsFromGMT: offsetMinutes * 60) ?? .current
        return style
    }

    static func time(_ date: Date, offsetMinutes: Int) -> String {
        date.formatted(timeStyle(offsetMinutes: offsetMinutes))
    }

    static func duration(minutes: Double) -> String {
        let total = Int(minutes.rounded())
        return total >= 60 ? "\(total / 60) h \(total % 60) min" : "\(total) min"
    }

    static func distance(_ metres: Int) -> String {
        Measurement(value: Double(metres), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
    }

    static func stress(average: Int, low: Int?, high: Int?) -> String {
        guard let low, let high else { return "\(average)" }
        return "\(average) (\(low)–\(high))"
    }

    static func readingKind(_ kind: String) -> String {
        switch kind {
        case "heart_rate": return "Heart rate"
        case "spo2": return "Blood oxygen"
        case "stress": return "Stress"
        case "temperature": return "Temperature"
        default: return kind
        }
    }

    static func readingValue(_ reading: MacHistoryReading) -> String {
        switch reading.kind {
        case "heart_rate": return "\(reading.value) bpm"
        case "spo2": return "\(reading.value) %"
        case "temperature":
            guard let celsius = reading.celsius else { return "\(reading.value)" }
            return Measurement(value: celsius, unit: UnitTemperature.celsius)
                .formatted(.measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(1))))
        default: return "\(reading.value)"
        }
    }

    /// "outdoor_walking_v2" as "Outdoor walking".
    static func sport(_ name: String) -> String {
        let words = name.replacingOccurrences(of: "_v[0-9]+$", with: "", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// The points with a run number that changes at every gap, so a line is not drawn across
    /// the hours without readings.
    static func runs(_ points: [MacHistoryPoint]) -> [(point: MacHistoryPoint, run: Int)] {
        var run = 0
        var out: [(point: MacHistoryPoint, run: Int)] = []
        for (i, point) in points.enumerated() {
            if i > 0, point.minute - points[i - 1].minute > 10 { run += 1 }
            out.append((point, run))
        }
        return out
    }
}
