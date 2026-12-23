import SwiftUI

/// The day in one picture, midnight to midnight: heart rate as a stepped line, steps as grey
/// bars under it and sleep as a band along the bottom, filled by stage. Today's focal object after the
/// scores: the scores say how the day stands, this shows what it was made of.
/// Drawn flat on the canvas, without a card, so it reads as the page's own figure.
struct DayTrace: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The day's minutes; nil when the band has no minute file for it.
    let minutes: MinuteSeries?
    /// Sleep stages that fall anywhere in the day (last night's end, tonight's start, naps).
    let sleep: [StageSegment]
    /// Local midnight.
    let dayStart: Date
    /// For today: where the day has got to. Nothing is drawn after it.
    var now: Date?
    /// Heart rate from the sleep files. While asleep the band writes it there and not into the
    /// minute file, so without these the line has a hole every night.
    var nightHeart: [(at: Date, bpm: Int)] = []
    /// Workouts recorded on the band that day: each is shaded behind the heart rate and steps.
    var workouts: [ClosedRange<Date>] = []

    private static let height: CGFloat = 148
    /// Heart rate on top, steps under it, sleep along the bottom; y from the top.
    private static let heartBottom: CGFloat = 86
    private static let stepsTop: CGFloat = 96
    private static let stepsBottom: CGFloat = 128
    private static let sleepTop: CGFloat = 136
    /// Readings further apart than this are not joined: the band wasn't measuring in between.
    private static let maxGapMinutes = 45
    private static let binMinutes = 15

    private struct Reading { var minute: Double; var value: Double }

    /// Minutes since `dayStart`, so a file whose day starts in another time zone still lines up.
    private func minute(_ date: Date) -> Double { date.timeIntervalSince(dayStart) / 60 }

    private var heart: [Reading] {
        var byMinute: [Int: Double] = [:]
        for night in nightHeart where ValidRange.hr(night.bpm) != nil {
            let at = minute(night.at)
            if (0 ..< 1440).contains(at) { byMinute[Int(at)] = Double(night.bpm) }
        }
        if let minutes {
            for i in 0 ..< MinuteSeries.slots {
                guard let bpm = ValidRange.hr(minutes.heartRate[i]) else { continue }
                let at = minute(minutes.time(ofMinute: i))
                if (0 ..< 1440).contains(at) { byMinute[Int(at)] = Double(bpm) }  // the minute file wins
            }
        }
        return byMinute.keys.sorted().map { Reading(minute: Double($0), value: byMinute[$0] ?? 0) }
    }

    private var stepBins: [Double] {
        var bins = [Double](repeating: 0, count: 1440 / Self.binMinutes)
        guard let minutes else { return bins }
        for i in 0 ..< MinuteSeries.slots {
            guard let steps = minutes.steps[i], steps > 0 else { continue }
            let at = minute(minutes.time(ofMinute: i))
            if (0 ..< 1440).contains(at) { bins[Int(at) / Self.binMinutes] += Double(steps) }
        }
        return bins
    }

    private var hasData: Bool { !heart.isEmpty || stepBins.contains { $0 > 0 } || !sleep.isEmpty }

    var body: some View {
        if hasData {
            let heart = heart
            let low = heart.map(\.value).min()
            let high = heart.map(\.value).max()
            VStack(alignment: .leading, spacing: FBSpace.xs) {
                SectionHeader(title: String(localized: "Day timeline"), trailing: String(localized: "24 hours"))
                Canvas { context, size in
                    draw(&context, size, heart: heart)
                }
                .frame(height: Self.height)
                HStack(spacing: 0) {
                    ForEach([0, 6, 12, 18], id: \.self) { hour in
                        Text(verbatim: String(format: "%02d", hour))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .textStyle(.caption)
                .foregroundStyle(.textSecondary)
                let legend = typeSize >= .xLarge
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: FBSpace.xs))
                    : AnyLayout(HStackLayout(spacing: FBSpace.s))
                legend {
                    if let low, let high {
                        key(.heart, String(localized: "\(Int(low))–\(Int(high)) bpm", comment: "Heart rate range in the day trace's key"))
                    }
                    key(.steps, String(localized: "Steps"))
                    if !sleep.isEmpty { key(.sleep, String(localized: "Sleep")) }
                    if !workouts.isEmpty { key(.workout, String(localized: "Workout")) }
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("The day, hour by hour"))
        }
    }

    /// The key's marks repeat each series' shape, so none of them depends on its grey.
    private enum Mark { case heart, steps, sleep, workout }

    private static let stepsFill = PixelFill(color: .textSecondary)
    private static let workoutFill = PixelFill(color: .hairlineStrong, dither: .quarter)

    private func key(_ mark: Mark, _ text: String) -> some View {
        HStack(spacing: FBSpace.xxs) {
            Canvas { context, size in
                switch mark {
                case .heart:
                    var line = Path()
                    PixelMarks.addStairs(&line, through: [CGPoint(x: 0, y: 8), CGPoint(x: 4, y: 2), CGPoint(x: 10, y: 6)])
                    context.fill(line, with: .color(.heart))
                case .steps:
                    for (i, height) in [CGFloat(6), 12, 8].enumerated() {
                        context.fill(CGRect(x: CGFloat(i) * 4, y: size.height - height, width: 2, height: height),
                                     with: Self.stepsFill)
                    }
                case .sleep:
                    context.fill(CGRect(x: 0, y: 4, width: 6, height: 6), with: HypnogramStage.deep.fill)
                    context.fill(CGRect(x: 6, y: 4, width: 6, height: 6), with: HypnogramStage.rem.fill)
                case .workout:
                    context.fill(CGRect(origin: .zero, size: size), with: Self.workoutFill)
                }
            }
            .frame(width: 12, height: 12)
            Text(text)
        }
        .textStyle(.caption)
        .foregroundStyle(.textSecondary)
    }

    private func draw(_ context: inout GraphicsContext, _ size: CGSize, heart: [Reading]) {
        let width = size.width
        let cell = PixelMarks.cell
        func x(_ minute: Double) -> CGFloat { PixelMarks.snap(CGFloat(minute / 1440) * width) }
        let end = now.map { min(max(minute($0), 0), 1440) } ?? 1440

        // Six-hour dotted lines, and the floor the steps stand on.
        for hour in stride(from: 0, through: 24, by: 6) {
            let lineX = min(x(Double(hour) * 60), PixelMarks.snap(width - cell))
            for dotY in stride(from: 0, to: Self.stepsBottom, by: cell * 3) {
                context.fill(Path(CGRect(x: lineX, y: dotY, width: cell, height: cell)), with: .color(.hairline))
            }
        }
        context.fill(Path(CGRect(x: 0, y: Self.stepsBottom, width: width, height: cell)), with: .color(.hairlineStrong))

        // Workouts: a checkered stretch, so the peaks under it explain themselves.
        for workout in workouts {
            let from = max(minute(workout.lowerBound), 0)
            let to = min(minute(workout.upperBound), end)
            guard to > from else { continue }
            context.fill(CGRect(x: x(from), y: 0, width: max(x(to) - x(from), cell), height: Self.stepsBottom),
                         with: Self.workoutFill)
        }

        // Steps: a bar per quarter hour, scaled to the day's busiest one.
        let bins = stepBins
        if let top = bins.max(), top > 0 {
            let barWidth = width / CGFloat(bins.count)
            for (i, steps) in bins.enumerated() where steps > 0 {
                let h = max(cell, PixelMarks.snap(CGFloat(steps / top) * (Self.stepsBottom - Self.stepsTop)))
                let rect = CGRect(x: CGFloat(i) * barWidth + 0.5, y: Self.stepsBottom - h, width: max(barWidth - 1, 1), height: h)
                context.fill(rect, with: Self.stepsFill)
            }
        }

        // Sleep: one band, each stretch in its stage's fill.
        for segment in sleep {
            guard let stage = Self.stage(segment.stage) else { continue }
            let from = max(minute(segment.start), 0)
            let to = min(minute(segment.end), end)
            guard to > from else { continue }
            context.fill(CGRect(x: x(from), y: Self.sleepTop, width: max(x(to) - x(from), cell),
                                height: Self.height - Self.sleepTop),
                         with: stage.fill)
        }

        // Heart rate: a stair where the band kept measuring, a block where a reading stands alone.
        if let low = heart.map(\.value).min(), let high = heart.map(\.value).max() {
            let span = max(high - low, 30)
            func y(_ value: Double) -> CGFloat { 4 + CGFloat(1 - (value - low) / span) * (Self.heartBottom - 4) }
            var line = Path()
            var run: [CGPoint] = []
            var last = -Double.infinity
            for reading in heart {
                if reading.minute - last > Double(Self.maxGapMinutes) {
                    PixelMarks.addStairs(&line, through: run)
                    run = []
                }
                run.append(CGPoint(x: x(reading.minute), y: y(reading.value)))
                last = reading.minute
            }
            PixelMarks.addStairs(&line, through: run)
            context.fill(line, with: .color(.heart))
        }

        // Now: the day so far ends at a dashed rule.
        if now != nil, end < 1440 {
            for dashY in stride(from: 0, to: Self.height, by: cell * 4) {
                context.fill(Path(CGRect(x: x(end), y: dashY, width: cell, height: cell * 2)), with: .color(.textPrimary))
            }
        }
    }

    private static func stage(_ kind: StageKind) -> HypnogramStage? {
        switch kind {
        case .deep: .deep
        case .light: .light
        case .rem: .rem
        case .awake: .awake
        case .notSleep, .unknown: nil
        }
    }
}
