import Foundation

extension DayKey {
    func startOfDay(in calendar: Calendar) -> Date {
        // The offset at UTC midnight can differ from the one at local midnight.
        let utc = start(offsetMinutes: 0)
        let nearNoon = utc.addingTimeInterval(43_200 - Double(calendar.timeZone.secondsFromGMT(for: utc)))
        return calendar.startOfDay(for: nearNoon)
    }
}

struct TrendPoint: Identifiable, Hashable, Sendable {
    let date: Date
    let value: Double?
    /// The day list can show a running total, but it isn't a finished day's measurement.
    var isUnfinished = false
    var id: Date { date }
}

struct PlotPeriod {
    struct Bucket: Identifiable {
        /// Chart position. A weekly mark spans a calendar week even at a clipped edge.
        let date: Date
        let start: Date
        let end: Date
        let value: Double?
        let run: Int
        let previous: Double?
        let previousRun: Int
        let previousStart: Date
        let previousEnd: Date
        let reference: VitalRange?
        var id: Date { date }
    }

    let buckets: [Bucket]
    let current: TrendWindow
    let prior: TrendWindow
    let domain: ClosedRange<Date>?

    /// Align on local days, not elapsed seconds. Each partial week compares with the
    /// same slice of the prior period, even when the period isn't a multiple of seven.
    init(points: [TrendPoint], days: Int, weekly: Bool, hrv: Bool, calendar: Calendar = .current) {
        guard days > 0, let newest = points.lazy.map(\.date).max() else {
            buckets = []
            current = TrendWindow([], length: 0)
            prior = current
            domain = nil
            return
        }
        let zone = calendar.timeZone
        let history = hrv ? max(days, Baseline.lookbackDays) : days
        let firstDay = DayKey.current(newest, timeZone: zone).adding(days: 1 - history - days)
        var series = [Double?](repeating: nil, count: history + days)
        for point in points where !point.isUnfinished {
            guard let value = point.value, value.isFinite else { continue }
            let index = DayKey.current(point.date, timeZone: zone).index - firstDay.index
            if series.indices.contains(index) { series[index] = value }
        }
        prior = TrendWindow(series[history - days ..< history])
        current = TrendWindow(series[history...], previous: prior)

        func date(_ index: Int) -> Date { firstDay.adding(days: index).startOfDay(in: calendar) }
        var output: [Bucket] = []
        var run = 0, previousRun = 0
        var first = history
        var axisEnd: Date?
        while first < series.count {
            let start = date(first)
            let interval = calendar.dateInterval(of: weekly ? .weekOfYear : .day, for: start)
            axisEnd = interval?.end
            let next = interval.map { DayKey.current($0.end, timeZone: zone).index - firstDay.index } ?? first + 1
            let end = min(series.count, next) - 1
            let value = TrendWindow(series[first...end]).average
            let previous = TrendWindow(series[first - days ... end - days]).average
            if value != nil && output.last?.value == nil { run += 1 }
            if previous != nil && output.last?.previous == nil { previousRun += 1 }
            var reference: VitalRange?
            if hrv {
                let earlier = series[first - Baseline.lookbackDays ..< first].reversed().lazy.compactMap { $0 }
                reference = Analysis.range(value, previous: Array(earlier.prefix(Baseline.window)),
                                           floor: .hrv, bounds: 0...Double.greatestFiniteMagnitude)
            }
            output.append(Bucket(date: interval?.start ?? start, start: start, end: first == end ? start : date(end),
                                 value: value, run: run, previous: previous, previousRun: previousRun,
                                 previousStart: date(first - days), previousEnd: date(end - days), reference: reference))
            first = end + 1
        }
        buckets = output
        domain = axisEnd.map { output[0].date ... $0 }
    }

    func bucket(at date: Date, calendar: Calendar = .current) -> Bucket? {
        let local = calendar.startOfDay(for: date)
        return buckets.first { $0.start <= local && local <= $0.end }
    }

    /// A tap on either half of a clipped weekly mark selects that week.
    func plottedBucket(at date: Date) -> Bucket? {
        guard let domain, domain.contains(date) else { return nil }
        return buckets.last { $0.date <= date }
    }

    static func zoom(days: Int, scale: Double) -> Int {
        if scale > 1.18 { return days > 30 ? 30 : 7 }
        if scale < 0.85 { return days < 30 ? 30 : 90 }
        return days
    }
}
