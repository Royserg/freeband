import Charts
import SwiftUI

enum TrendRange: Int, CaseIterable, Identifiable, Sendable {
    case week = 7
    case month = 30
    case quarter = 90

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .week: String(localized: "7 days")
        case .month: String(localized: "30 days")
        case .quarter: String(localized: "90 days")
        }
    }

    var shortTitle: String {
        switch self {
        case .week: String(localized: "7d", comment: "7 days, short")
        case .month: String(localized: "30d", comment: "30 days, short")
        case .quarter: String(localized: "90d", comment: "90 days, short")
        }
    }
}

enum TrendMark: Sendable { case line, bars }

/// The metrics Trends shows: lines for scores, resting HR, HRV, SpO₂ and stress;
/// bars for steps, sleep hours, strain and active minutes.
enum TrendMetric: String, CaseIterable, Identifiable, Sendable {
    case recovery, sleepScore, strain, sleepHours, restingHeartRate, hrv, steps, bloodOxygen, stress, activeMinutes

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recovery: String(localized: "Recovery")
        case .sleepScore: String(localized: "Sleep score")
        case .strain: String(localized: "Strain")
        case .sleepHours: String(localized: "Sleep")
        case .restingHeartRate: String(localized: "Resting heart rate")
        case .hrv: String(localized: "HRV")
        case .steps: String(localized: "Steps")
        case .bloodOxygen: String(localized: "Blood oxygen")
        case .stress: String(localized: "Stress")
        case .activeMinutes: String(localized: "Active minutes")
        }
    }

    var unit: String? {
        switch self {
        case .sleepHours: String(localized: "hours")
        case .restingHeartRate: String(localized: "bpm")
        case .hrv: "ms"
        case .bloodOxygen: "%"
        case .activeMinutes: String(localized: "min")
        default: nil
        }
    }

    var mark: TrendMark {
        switch self {
        case .steps, .sleepHours, .strain, .activeMinutes: .bars
        default: .line
        }
    }

    /// Colour is earned: domain hues where the metric has one, primary ink otherwise.
    var tint: Color {
        switch self {
        case .sleepScore, .sleepHours: .sleep
        case .strain, .steps, .activeMinutes: .activity
        case .restingHeartRate, .hrv: .heart
        case .recovery, .bloodOxygen, .stress: .textPrimary
        }
    }

    /// Band hairlines on score charts.
    var thresholds: [Double] {
        switch self {
        case .recovery: ScoreKind.recovery.thresholds
        case .sleepScore: ScoreKind.sleep.thresholds
        case .strain: ScoreKind.strain.thresholds
        default: []
        }
    }

    var yDomain: ClosedRange<Double>? {
        switch self {
        case .recovery, .sleepScore: 0...100
        case .strain: 0...21
        default: nil
        }
    }

    func format(_ value: Double, locale: Locale = .current) -> String {
        switch self {
        case .strain, .sleepHours: value.formatted(.number.precision(.fractionLength(1)).locale(locale))
        default: value.formatted(.number.precision(.fractionLength(0)).locale(locale))
        }
    }
}

/// A metric over 7, 30 or 90 days (90 shows weekly means). Header: title with unit, then the
/// value line, the average until you drag across the chart, then the selected day (no floating
/// tooltip). Square bars, or a stepped line with square points, over a dithered baseline. A dashed
/// rule marks the average; on score charts the band thresholds are the y ticks and their
/// gridlines. The y axis sits on the trailing edge with three ticks.
struct TrendChart: View {
    enum Style {
        /// Header, value line, range control, axes and scrubbing.
        case full
        /// A static Trends list card: title, average and a small chart without axes.
        case compact
    }

    let title: String
    var unit: String?
    var mark: TrendMark = .line
    var tint: Color = .textPrimary
    var thresholds: [Double] = []
    var yDomain: ClosedRange<Double>?
    var format: (Double, Locale) -> String
    let points: [TrendPoint]
    @Binding var range: TrendRange
    var showsRangePicker = true
    var style: Style = .full

    private let period: PlotPeriod
    @State private var selectedDate: Date?
    @State private var comparing = false
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption) private var fullHeight: CGFloat = 168

    /// `selected` pre-selects a day (previews, the gallery, restoring a scrub).
    init(metric: TrendMetric, points: [TrendPoint], range: Binding<TrendRange>,
         showsRangePicker: Bool = true, style: Style = .full, selected: Date? = nil) {
        self.title = metric.title
        self.unit = metric.unit
        self.mark = metric.mark
        self.tint = metric.tint
        self.thresholds = metric.thresholds
        self.yDomain = metric.yDomain
        self.format = { metric.format($0, locale: $1) }
        self.points = points
        let span = range.wrappedValue
        period = PlotPeriod(points: points, days: span.rawValue, weekly: span == .quarter, hrv: metric == .hrv && style == .full)
        _range = range
        self.showsRangePicker = showsRangePicker
        self.style = style
        _selectedDate = State(initialValue: selected)
    }

    init(title: String, unit: String? = nil, mark: TrendMark = .line, tint: Color = .textPrimary,
         thresholds: [Double] = [], yDomain: ClosedRange<Double>? = nil,
         format: @escaping (Double, Locale) -> String = { $0.formatted(.number.precision(.fractionLength(0)).locale($1)) },
         points: [TrendPoint], range: Binding<TrendRange>, showsRangePicker: Bool = true, style: Style = .full,
         selected: Date? = nil) {
        self.title = title
        self.unit = unit
        self.mark = mark
        self.tint = tint
        self.thresholds = thresholds
        self.yDomain = yDomain
        self.format = format
        self.points = points
        let span = range.wrappedValue
        period = PlotPeriod(points: points, days: span.rawValue, weekly: span == .quarter, hrv: false)
        _range = range
        self.showsRangePicker = showsRangePicker
        self.style = style
        _selectedDate = State(initialValue: selected)
    }

    // MARK: data

    typealias Bucket = PlotPeriod.Bucket
    private var buckets: [Bucket] { period.buckets }
    private var window: TrendWindow { period.current }
    private var bucketUnit: Calendar.Component { range == .quarter ? .weekOfYear : .day }

    private var comparingNow: Bool { style == .full && comparing && period.prior.count > 0 }

    private var coverage: String {
        String(localized: "\(window.count) of \(range.rawValue) days recorded")
    }

    private func domain(_ buckets: [Bucket]) -> ClosedRange<Double> {
        if let yDomain { return yDomain }
        var known = buckets.compactMap(\.value)
        if comparingNow { known += buckets.compactMap(\.previous) }
        for bucket in buckets {
            if let ref = bucket.reference, ref.days >= Analysis.minDays, let low = ref.low, let high = ref.high {
                known.append(low)
                known.append(high)
            }
        }
        guard let lo = known.min(), let hi = known.max() else { return 0...1 }
        if mark == .bars { return 0...max(hi * 1.1, 1) }
        let pad = max((hi - lo) * 0.25, 1)
        return (lo - pad).rounded(.down)...(hi + pad).rounded(.up)
    }

    /// Score charts tick at their band thresholds (plus the top when that makes three).
    private func ticks(_ domain: ClosedRange<Double>) -> [Double]? {
        let inside = thresholds.filter { domain.contains($0) }
        guard !inside.isEmpty else { return nil }
        return inside.count >= 3 ? inside : inside + [domain.upperBound]
    }

    // MARK: view

    var body: some View {
        let buckets = buckets
        let average = window.average
        let selected = selectedDate.flatMap { period.bucket(at: $0) }
        let hasRunningTotal = points.contains { $0.isUnfinished && $0.value != nil }
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            switch style {
            case .full:
                Text(heading)
                    .textStyle(.headline)
                    .foregroundStyle(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: FBSpace.s) {
                        valueLine(average: average, selected: selected)
                        Spacer(minLength: 0)
                        rangePicker
                    }
                    VStack(alignment: .leading, spacing: FBSpace.xs) {
                        valueLine(average: average, selected: selected)
                        rangePicker
                    }
                }
                .padding(.bottom, FBSpace.xs)
            case .compact:
                VStack(alignment: .leading, spacing: 0) {
                    Text(heading)
                        .textStyle(.subhead)
                        .foregroundStyle(.textSecondary)
                    HStack(alignment: .firstTextBaseline, spacing: FBSpace.xs) {
                        Text(average.map { format($0, locale) } ?? "–")
                            .textStyle(.figureM)
                            .foregroundStyle(average == nil ? Color.textTertiary : Color.textPrimary)
                        Text("avg")
                            .textStyle(.caption)
                            .foregroundStyle(.textSecondary)
                        Spacer(minLength: FBSpace.xs)
                        if let change = changeOnPreviousPeriod {
                            Text("\(change.symbol.image(size: 12)) \(change.text)")
                                .textStyle(.subhead)
                                .monospacedDigit()
                                .foregroundStyle(.textSecondary)
                                .accessibilityLabel(Text(change.spoken))
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            }
            if average == nil {
                Text(hasRunningTotal ? String(localized: "Only completed days count toward the average.")
                                     : String(localized: "No data for these days."))
                    .textStyle(.body)
                    .foregroundStyle(.textSecondary)
                    .frame(maxWidth: .infinity, minHeight: chartHeight, alignment: .center)
                    .overlay(alignment: .bottom) { baseline }
            } else if let domain = period.domain {
                if style == .full {
                    chart(buckets: buckets, domain: domain, average: average, selected: selected)
                        .simultaneousGesture(MagnifyGesture().onEnded { zoom($0.magnification) })
                    HStack {
                        Text(coverage)
                        Spacer(minLength: FBSpace.xs)
                        if range == .quarter { Text("Weekly points") }
                    }
                    .textStyle(.caption)
                    .foregroundStyle(.textSecondary)
                    if hasRunningTotal {
                        Text("Only completed days count toward the average.")
                            .textStyle(.caption).foregroundStyle(.textSecondary)
                    }
                    if selected == nil {
                        Text("Tap a point to inspect its value.").textStyle(.caption).foregroundStyle(.textSecondary)
                    }
                    if let focus = selected ?? buckets.last, let ref = focus.reference {
                        ReferenceLegend(reference: ref, date: focus.start)
                    }
                    controls(selected)
                    if comparingNow { comparison(selected) }
                } else {
                    chart(buckets: buckets, domain: domain, average: average, selected: nil)
                        .allowsHitTesting(false)
                }
            }
        }
        .onChange(of: range) { selectedDate = nil }
        .onChange(of: period.buckets.last?.end) { selectedDate = nil }
        .accessibilityElement(children: .contain)
    }

    private var chartHeight: CGFloat { style == .full ? fullHeight : 72 }

    private var baseline: some View {
        PixelPatch(fill: PixelFill(color: .hairlineStrong, dither: .half))
            .frame(height: PixelMarks.cell * 2)
    }

    /// The mean of the shown days against the mean of the same number of days before them.
    private var changeOnPreviousPeriod: MetricDelta? {
        guard let difference = window.change else { return nil }
        let text = format(abs(difference), locale)
        if format(0, locale) == text { return MetricDelta(.flat, text) }
        return MetricDelta(difference > 0 ? .up : .down, text)
    }

    private var heading: String { [title, unit].compactMap { $0 }.joined(separator: ", ") }

    @ViewBuilder private var rangePicker: some View {
        if showsRangePicker {
            SegmentedPicker(String(localized: "Range"), selection: $range, options: TrendRange.allCases, fillsWidth: false) {
                $0.shortTitle
            }
            .fixedSize()
        }
    }

    /// "76 avg · 7 days", or while scrubbing "58 Tue 13 Oct".
    @ViewBuilder private func valueLine(average: Double?, selected: Bucket?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: FBSpace.xs) {
            if let selected {
                Text(selected.value.map { format($0, locale) } ?? "–")
                    .textStyle(.figureM)
                    .foregroundStyle(.textPrimary)
                Text(selectedLabel(selected))
                    .textStyle(.subhead)
                    .foregroundStyle(.textSecondary)
            } else if let average {
                Text(format(average, locale))
                    .textStyle(.figureM)
                    .foregroundStyle(.textPrimary)
                Text(String(localized: "avg · \(range.title)"))
                    .textStyle(.subhead)
                    .foregroundStyle(.textSecondary)
            } else {
                Text("–")
                    .textStyle(.figureM)
                    .foregroundStyle(.textTertiary)
            }
        }
        .lineLimit(1)
        .accessibilityElement(children: .combine)
    }

    private func selectedLabel(_ bucket: Bucket) -> String {
        if bucket.start < bucket.end {
            return (bucket.start ..< bucket.end).formatted(.interval.day().month(.abbreviated).locale(locale))
        }
        return bucket.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).locale(locale))
    }

    private func axisNumber(_ value: Double) -> String {
        if value >= 1000 { return value.formatted(.number.notation(.compactName).locale(locale)) }
        return value.formatted(.number.precision(.fractionLength(0...1)).locale(locale))
    }

    private func chart(buckets: [Bucket], domain: ClosedRange<Date>, average: Double?, selected: Bucket?) -> some View {
        let yDomain = self.domain(buckets)
        let bandTicks = ticks(yDomain)
        let lastKnown = buckets.last { $0.value != nil }
        let runs = Dictionary(grouping: buckets.filter { $0.value != nil }, by: \.run)
        return Chart {
            referenceMarks(buckets)
            switch mark {
            case .bars:
                ForEach(buckets.filter { $0.value != nil }) { bucket in
                    BarMark(x: .value("Day", bucket.date, unit: bucketUnit),
                            y: .value(title, bucket.value ?? 0),
                            width: .ratio(0.5))
                    .cornerRadius(0)
                    .foregroundStyle(tint.opacity(selected == nil || selected?.date == bucket.date ? 1 : 0.35))
                }
            case .line:
                ForEach(buckets.filter { $0.value != nil }) { bucket in
                    LineMark(x: .value("Day", bucket.date, unit: bucketUnit),
                             y: .value(title, bucket.value ?? 0),
                             series: .value("Run", bucket.run))
                    .foregroundStyle(tint)
                    .lineStyle(StrokeStyle(lineWidth: FBStroke.chartLine, lineCap: .square, lineJoin: .miter))
                    .interpolationMethod(.stepCenter)
                }
                // A run of one day has no line to draw: show it as a point.
                ForEach(runs.values.filter { $0.count == 1 }.compactMap(\.first)) { bucket in
                    PointMark(x: .value("Day", bucket.date, unit: bucketUnit), y: .value(title, bucket.value ?? 0))
                        .foregroundStyle(tint)
                        .symbol(.square)
                        .symbolSize(36)
                }
                if selected == nil, let lastKnown, let value = lastKnown.value {
                    PointMark(x: .value("Day", lastKnown.date, unit: bucketUnit), y: .value(title, value))
                        .foregroundStyle(.surface)
                        .symbol(.square)
                        .symbolSize(144)
                    PointMark(x: .value("Day", lastKnown.date, unit: bucketUnit), y: .value(title, value))
                        .foregroundStyle(tint)
                        .symbol(.square)
                        .symbolSize(64)
                }
            }
            if comparingNow { earlierMarks(buckets) }
            if let average, !comparingNow {
                RuleMark(y: .value("Average", average))
                    .lineStyle(StrokeStyle(lineWidth: FBStroke.hairline, dash: [4, 4]))
                    .foregroundStyle(.textSecondary)
            }
            if let selected {
                RuleMark(x: .value("Selected", selected.date, unit: bucketUnit))
                    .lineStyle(StrokeStyle(lineWidth: FBStroke.hairline))
                    .foregroundStyle(.textSecondary)
                if mark == .line, let value = selected.value {
                    PointMark(x: .value("Day", selected.date, unit: bucketUnit), y: .value(title, value))
                        .foregroundStyle(.surface)
                        .symbol(.square)
                        .symbolSize(144)
                    PointMark(x: .value("Day", selected.date, unit: bucketUnit), y: .value(title, value))
                        .foregroundStyle(tint)
                        .symbol(.square)
                        .symbolSize(64)
                }
            }
        }
        .chartXScale(domain: domain)
        .chartYScale(domain: yDomain)
        .inspectDates(style == .full) { date in
            selectedDate = period.plottedBucket(at: date)?.start
        }
        .chartXAxis {
            if style == .full {
                switch range {
                case .week:
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated).locale(locale), centered: true, collisionResolution: .greedy)
                            .font(.fb(.caption))
                            .foregroundStyle(.textSecondary)
                    }
                case .month:
                    AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(locale), collisionResolution: .greedy)
                            .font(.fb(.caption))
                            .foregroundStyle(.textSecondary)
                    }
                case .quarter:
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.abbreviated).locale(locale), collisionResolution: .greedy)
                            .font(.fb(.caption))
                            .foregroundStyle(.textSecondary)
                    }
                }
            }
        }
        .chartYAxis {
            if style == .full {
                if let bandTicks {
                    AxisMarks(position: .trailing, values: bandTicks) { value in
                        yMark(value, color: .hairlineStrong)
                    }
                } else {
                    AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                        yMark(value, color: .hairline)
                    }
                }
            }
        }
        .chartXAxis(style == .full ? .visible : .hidden)
        .chartYAxis(style == .full ? .visible : .hidden)
        .chartPlotStyle { plot in
            plot.overlay(alignment: .bottom) { baseline }
        }
        .frame(height: chartHeight)
        .accessibilityIdentifier("freeband.trend.chart")
        .accessibilityLabel(heading)
        .accessibilityChartDescriptor(self)
    }

    @AxisMarkBuilder private func yMark(_ value: AxisValue, color: Color) -> some AxisMark {
        AxisGridLine(stroke: StrokeStyle(lineWidth: FBStroke.hairline, dash: [2, 4]))
            .foregroundStyle(color)
        AxisValueLabel {
            if let number = value.as(Double.self) {
                Text(axisNumber(number))
                    .font(.fb(.caption))
                    .foregroundStyle(.textSecondary)
            }
        }
    }
}

private extension TrendChart {
    func zoom(_ scale: CGFloat) {
        let days = PlotPeriod.zoom(days: range.rawValue, scale: Double(scale))
        if let next = TrendRange(rawValue: days), range != next { range = next }
    }

    func controls(_ selected: Bucket?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FBSpace.xs) {
                compareButton.fixedSize()
                Spacer(minLength: 0)
                selectionButtons(selected)
            }
            VStack(alignment: .leading, spacing: FBSpace.xs) {
                compareButton
                selectionButtons(selected)
            }
        }
    }

    @ViewBuilder var compareButton: some View {
        if period.prior.count > 0 {
            Button { comparing.toggle() } label: {
                HStack(spacing: FBSpace.xxs) {
                    PixelIcon(comparing ? .check : .layers, size: 16).accessibilityHidden(true)
                    Text("Compare").textStyle(.subhead)
                }
            }
            .buttonStyle(.pixel(comparing ? .primary : .secondary, minHeight: 44))
            .fbStateAnimation(comparing)
            .accessibilityIdentifier("freeband.trend.compare")
            .accessibilityAddTraits(comparing ? .isSelected : [])
        }
    }

    func selectionButtons(_ selected: Bucket?) -> some View {
        HStack(spacing: 0) {
            if selected != nil {
                Button { selectedDate = nil } label: { PixelIcon(.x, size: 24).frame(width: 44, height: 44) }
                    .accessibilityIdentifier("freeband.trend.clear")
                    .accessibilityLabel(Text("Clear selection"))
            }
            Button { zoom(0.5) } label: { PixelIcon(.minus, size: 24).frame(width: 44, height: 44) }
                .accessibilityIdentifier("freeband.trend.out")
                .accessibilityLabel(Text("Zoom out"))
                .disabled(range == .quarter)
            Button { zoom(2) } label: { PixelIcon(.plus, size: 24).frame(width: 44, height: 44) }
                .accessibilityIdentifier("freeband.trend.in")
                .accessibilityLabel(Text("Zoom in"))
                .disabled(range == .week)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.textPrimary)
    }

    func comparison(_ selected: Bucket?) -> some View {
        let earlier = selected == nil ? period.prior.average : selected?.previous
        let begin = selected?.previousStart ?? buckets.first?.previousStart
        let end = selected?.previousEnd ?? buckets.last?.previousEnd
        return HStack(spacing: FBSpace.xs) {
            Path { path in
                path.move(to: .init(x: 0, y: 2))
                path.addLine(to: .init(x: 22, y: 2))
            }
            .stroke(.textSecondary, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            .frame(width: 22, height: 4)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Previous period").textStyle(.subhead).foregroundStyle(.textBody)
                if let begin, let end {
                    Text((begin ..< end).formatted(.interval.day().month(.abbreviated).year().locale(locale)))
                        .textStyle(.caption).foregroundStyle(.textSecondary)
                }
                if selected == nil {
                    Text("\(period.prior.count) of \(range.rawValue) days recorded")
                        .textStyle(.caption).foregroundStyle(.textSecondary)
                }
            }
            Spacer(minLength: 0)
            Text(earlier.map { format($0, locale) } ?? "–").textStyle(.figureS).foregroundStyle(.textPrimary)
        }
        .accessibilityElement(children: .combine)
    }

    @ChartContentBuilder func referenceMarks(_ buckets: [Bucket]) -> some ChartContent {
        ForEach(buckets) { bucket in
            if let ref = bucket.reference, ref.days >= Analysis.minDays, let low = ref.low, let high = ref.high {
                RectangleMark(x: .value("Day", bucket.date, unit: bucketUnit),
                              yStart: .value("Low", low), yEnd: .value("High", high), width: .ratio(1))
                    .foregroundStyle(PixelDither.quarter.paint())
            }
        }
    }

    @ChartContentBuilder func earlierMarks(_ buckets: [Bucket]) -> some ChartContent {
        ForEach(buckets) { bucket in
            if let value = bucket.previous {
                LineMark(x: .value("Day", bucket.date, unit: bucketUnit), y: .value("Prior", value),
                         series: .value("Run", -bucket.previousRun))
                    .foregroundStyle(Color.textSecondary)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineJoin: .miter, dash: [4, 4]))
                    .interpolationMethod(.stepCenter)
                PointMark(x: .value("Day", bucket.date, unit: bucketUnit), y: .value("Prior", value))
                    .foregroundStyle(Color.textSecondary)
                    .symbol(.square)
                    .symbolSize(16)
            }
        }
    }
}

struct ReferenceLegend: View {
    let reference: VitalRange
    let date: Date

    var body: some View {
        HStack(alignment: .top, spacing: FBSpace.xs) {
            Rectangle().fill(PixelDither.quarter.paint())
                .frame(width: 16, height: 12).padding(.top, 4)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: FBSpace.xxs) {
                if reference.days >= Analysis.minDays, let low = reference.low, let high = reference.high {
                    let limits = FBFormat.number(low) + "–" + FBFormat.number(high) + " ms"
                    Text("Personal range · \(limits)").textStyle(.subhead).foregroundStyle(.textPrimary)
                    let label = date.formatted(.dateTime.day().month(.abbreviated))
                    Text("\(reference.days) recorded nights before \(label)")
                        .textStyle(.caption).foregroundStyle(.textSecondary)
                } else {
                    Text("Building your range · \(reference.days)/\(Analysis.minDays) nights")
                        .textStyle(.subhead).foregroundStyle(.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }
}

extension TrendChart: AXChartDescriptorRepresentable {
    func makeChartDescriptor() -> AXChartDescriptor {
        let buckets = buckets
        let labels = buckets.map(selectedLabel)
        let x = AXCategoricalDataAxisDescriptor(title: range == .quarter ? String(localized: "Week") : String(localized: "Day"),
                                                categoryOrder: labels)
        let yRange = domain(buckets)
        let y = AXNumericDataAxisDescriptor(title: heading, range: yRange, gridlinePositions: thresholds) { format($0, .current) }
        let points = zip(labels, buckets).map { label, bucket in AXDataPoint(x: label, y: bucket.value) }
        var series = [AXDataSeriesDescriptor(name: title, isContinuous: mark == .line, dataPoints: points)]
        if comparingNow {
            let prior = zip(labels, buckets).map { label, bucket in AXDataPoint(x: label, y: bucket.previous) }
            series.append(AXDataSeriesDescriptor(name: String(localized: "Previous period"), isContinuous: true, dataPoints: prior))
        }
        let summary = window.average.map { String(localized: "Average \(format($0, .current))") + ", " + coverage }
        return AXChartDescriptor(title: heading, summary: summary, xAxis: x, yAxis: y, additionalAxes: [], series: series)
    }
}

#Preview("TrendChart") {
    FBPreviewMatrix {
        Card { TrendChart(metric: .recovery, points: DesignSamples.days(DesignSamples.recovery), range: .constant(.week)) }
        Card { TrendChart(metric: .steps, points: DesignSamples.days(DesignSamples.steps), range: .constant(.month)) }
        Card { TrendChart(metric: .stress, points: [], range: .constant(.week)) }
    }
}
