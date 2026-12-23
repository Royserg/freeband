import SwiftUI

/// Sleep stages as drawn: top to bottom Awake, REM, Light, Deep. Raw values match the band
/// parser's `SleepStage` so screens can map with `HypnogramStage(rawValue: stage.rawValue)`.
enum HypnogramStage: String, CaseIterable, Identifiable, Sendable {
    case awake, rem, light, deep

    var id: String { rawValue }

    var name: String {
        switch self {
        case .awake: String(localized: "Awake", comment: "Sleep stage")
        case .rem: String(localized: "REM", comment: "Sleep stage")
        case .light: String(localized: "Light", comment: "Sleep stage")
        case .deep: String(localized: "Deep", comment: "Sleep stage")
        }
    }

    var color: Color {
        switch self {
        case .awake, .rem: .textPrimary
        case .light: .stageLight
        case .deep: .stageDeep
        }
    }

    /// Deep and Light are solid; REM and Awake are checkered.
    var dither: PixelDither? {
        switch self {
        case .awake: .quarter
        case .rem: .half
        case .light, .deep: nil
        }
    }

    var fill: PixelFill { PixelFill(color: color, dither: dither) }

    /// Height for Audio Graphs: awake highest, deep lowest.
    var level: Double {
        switch self {
        case .awake: 3
        case .rem: 2
        case .light: 1
        case .deep: 0
        }
    }
}

struct HypnogramSegment: Identifiable, Hashable, Sendable {
    let stage: HypnogramStage
    let start: Date
    let end: Date

    var id: Date { start }
    var duration: TimeInterval { max(0, end.timeIntervalSince(start)) }
}

/// One night: four rows of 12pt blocks, an x axis with only bed and wake times, and a stage
/// table below that is both the legend and the data table. VoiceOver gets the chart as an
/// Audio Graph.
struct Hypnogram: View {
    let segments: [HypnogramSegment]
    var showsTable = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var rowPitch: CGFloat = 22

    private var sorted: [HypnogramSegment] { segments.sorted { $0.start < $1.start } }
    private var bed: Date? { sorted.first?.start }
    private var wake: Date? { sorted.map(\.end).max() }

    var body: some View {
        VStack(alignment: .leading, spacing: FBSpace.s) {
            if let bed, let wake, wake > bed {
                chart(bed: bed, wake: wake)
                if showsTable { StageTable(segments: sorted) }
            } else {
                Text("No stages for this night.")
                    .textStyle(.body)
                    .foregroundStyle(.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: rowPitch * 4, alignment: .leading)
            }
        }
    }

    /// Stage names sit in their own column, one per row, so they never collide with the marks;
    /// the plot has a fixed height so the rows line up with the names.
    private func chart(bed: Date, wake: Date) -> some View {
        HStack(alignment: .top, spacing: FBSpace.xs) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(HypnogramStage.allCases) { stage in
                    Text(stage.name)
                        .font(.fb(.caption))
                        .foregroundStyle(.textSecondary)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(height: rowPitch, alignment: .leading)
                }
            }
            .accessibilityHidden(true)
            VStack(spacing: FBSpace.xxs) {
                Canvas { context, size in
                    draw(&context, size, bed: bed, wake: wake)
                }
                .frame(height: rowPitch * 4)
                .accessibilityElement()
                .accessibilityLabel(String(localized: "Hypnogram"))
                .accessibilityChartDescriptor(self)
                HStack {
                    Text(bed, format: .dateTime.hour().minute())
                    Spacer(minLength: FBSpace.xs)
                    Text(wake, format: .dateTime.hour().minute())
                }
                .font(.fb(.caption))
                .foregroundStyle(.textSecondary)
            }
        }
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, bed: Date, wake: Date) {
        let span = wake.timeIntervalSince(bed)
        func x(_ date: Date) -> CGFloat { PixelMarks.snap(CGFloat(date.timeIntervalSince(bed) / span) * size.width) }
        for segment in sorted {
            guard let row = HypnogramStage.allCases.firstIndex(of: segment.stage) else { continue }
            let from = x(segment.start)
            let y = PixelMarks.snap(CGFloat(row) * rowPitch + (rowPitch - FBSize.hypnogramRow) / 2)
            context.fill(CGRect(x: from, y: y, width: max(x(segment.end) - from, PixelMarks.cell),
                                height: FBSize.hypnogramRow),
                         with: segment.stage.fill)
        }
        context.fill(Path(CGRect(x: 0, y: size.height - FBStroke.hairline, width: size.width, height: FBStroke.hairline)),
                     with: .color(.hairline))
    }
}

extension Hypnogram: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        let ordered = segments.sorted { $0.start < $1.start }
        let bed = ordered.first?.start ?? .now
        let total = max(1, (ordered.map(\.end).max() ?? bed).timeIntervalSince(bed) / 60)
        let x = AXNumericDataAxisDescriptor(title: String(localized: "Time"), range: 0...total, gridlinePositions: []) { minutes in
            bed.addingTimeInterval(minutes * 60).formatted(date: .omitted, time: .shortened)
        }
        let y = AXNumericDataAxisDescriptor(title: String(localized: "Stage"), range: 0...3, gridlinePositions: [0, 1, 2, 3]) { level in
            HypnogramStage.allCases.first { $0.level == level.rounded() }?.name ?? ""
        }
        let points = ordered.map { segment in
            AXDataPoint(x: segment.start.timeIntervalSince(bed) / 60, y: segment.stage.level,
                        label: "\(segment.stage.name), \(StageTable.format(segment.duration))")
        }
        let series = AXDataSeriesDescriptor(name: String(localized: "Sleep stages"), isContinuous: false, dataPoints: points)
        return AXChartDescriptor(title: String(localized: "Hypnogram"), summary: nil, xAxis: x, yAxis: y,
                                 additionalAxes: [], series: [series])
    }
}

/// Stage totals: swatch, name, time, a proportional bar and the share of the night.
struct StageTable: View {
    let segments: [HypnogramSegment]

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .body) private var nameWidth: CGFloat = 56
    @ScaledMetric(relativeTo: .body) private var timeWidth: CGFloat = 64

    private var total: TimeInterval { segments.reduce(0) { $0 + $1.duration } }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(HypnogramStage.allCases) { stage in
                row(stage)
            }
        }
    }

    private func row(_ stage: HypnogramStage) -> some View {
        let time = segments.filter { $0.stage == stage }.reduce(0) { $0 + $1.duration }
        let share = total > 0 ? time / total : 0
        let percent = share.formatted(.percent.precision(.fractionLength(0)).locale(locale))
        let duration = Self.format(time, locale: locale)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                // Stacked: name on one line, time and share on the next; no bar.
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: FBSpace.xs) {
                        swatch(stage)
                        Text(stage.name)
                            .textStyle(.body)
                            .foregroundStyle(.textPrimary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: FBSpace.xs) {
                        Text(duration)
                            .textStyle(.figureS)
                            .foregroundStyle(.textPrimary)
                        Text(percent)
                            .textStyle(.subhead)
                            .foregroundStyle(.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: FBSpace.xs) {
                    swatch(stage)
                    Text(stage.name)
                        .textStyle(.body)
                        .foregroundStyle(.textPrimary)
                        .frame(minWidth: nameWidth, alignment: .leading)
                    Text(duration)
                        .textStyle(.figureS)
                        .foregroundStyle(.textPrimary)
                        .frame(minWidth: timeWidth, alignment: .leading)
                    GeometryReader { proxy in
                        PixelPatch(fill: stage.fill)
                            .frame(width: max(share > 0 ? PixelMarks.cell : 0, PixelMarks.snap(proxy.size.width * share)),
                                   height: 8)
                            .frame(maxHeight: .infinity, alignment: .center)
                    }
                    .frame(height: 12)
                    .accessibilityHidden(true)
                    Text(percent)
                        .textStyle(.subhead)
                        .monospacedDigit()
                        .foregroundStyle(.textSecondary)
                        .frame(minWidth: 36, alignment: .trailing)
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stage.name)
        .accessibilityValue("\(duration), \(percent)")
    }

    private func swatch(_ stage: HypnogramStage) -> some View {
        PixelPatch(fill: stage.fill)
            .frame(width: 12, height: 12)
            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] }
    }

    /// "1h 32m", "24m".
    static func format(_ interval: TimeInterval, locale: Locale = .current) -> String {
        Duration.seconds(Int(interval / 60) * 60).formatted(.units(allowed: [.hours, .minutes], width: .fb(locale)).locale(locale))
    }
}

#Preview("Hypnogram") {
    FBPreviewMatrix {
        Card { Hypnogram(segments: DesignSamples.night) }
        Card { Hypnogram(segments: []) }
    }
}
