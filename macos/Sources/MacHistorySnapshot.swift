import Foundation
import SwiftData

/// One sleep as the history shows it: the band's session with the metrics computed from it.
struct MacHistorySleep: Identifiable, Equatable, Sendable {
    /// The id of the file it came from.
    var id: String
    var isNap: Bool
    var tzOffsetMinutes: Int
    var metrics: SleepMetrics
    var segments: [StageSegment]
}

/// A measurement the user started on the band.
struct MacHistoryReading: Identifiable, Equatable, Sendable {
    var ts: Date
    /// heart_rate, spo2, stress, temperature.
    var kind: String
    var value: Int
    var celsius: Double?

    var id: String { "\(kind) \(ts.timeIntervalSince1970)" }
}

struct MacHistoryWorkout: Identifiable, Equatable, Sendable {
    var id: String
    var sport: String
    var start: Date
    var end: Date
    var activeSeconds: Int
    var distanceMeters: Int?
    var steps: Int?
    var calories: Int?
    var hrAvg: Int?
    var hrMax: Int?
}

/// Mean heart rate of ten minutes of a day.
struct MacHistoryPoint: Equatable, Sendable {
    /// Middle of the ten minutes, minute of the day.
    var minute: Int
    var bpm: Double
}

/// One local day of one band. A value is nil when the band sent nothing for it.
struct MacHistoryDay: Identifiable, Equatable, Sendable {
    var day: DayKey
    /// The band's UTC offset that day, minutes east (the Mac's when no file says).
    var tzOffsetMinutes: Int
    var steps: Int?
    var distanceMeters: Int?
    var activeCalories: Int?
    var totalCalories: Int?
    var standingHours: Int?
    /// 24 values, or empty when the day has no steps.
    var hourlySteps: [Int] = []
    var hrResting: Int?
    var hrMin: Int?
    var hrAvg: Int?
    var hrMax: Int?
    var heartRate: [MacHistoryPoint] = []
    var spo2Avg: Int?
    var spo2Min: Int?
    var stressAvg: Int?
    var stressMin: Int?
    var stressMax: Int?
    /// Nightly RMSSD, ms.
    var hrv: Double?
    var sleepScore: Int?
    var recoveryScore: Int?
    var strain: Double?
    var sleeps: [MacHistorySleep] = []
    var readings: [MacHistoryReading] = []
    var workouts: [MacHistoryWorkout] = []

    var id: Int { day.index }

    /// The night that ends on this day: the longest sleep that is not a nap.
    var night: MacHistorySleep? {
        sleeps.filter { !$0.isNap }.max { $0.metrics.inBedMinutes < $1.metrics.inBedMinutes }
    }

    var hasActivity: Bool {
        steps != nil || distanceMeters != nil || activeCalories != nil || totalCalories != nil || standingHours != nil || strain != nil
    }

    var hasVitals: Bool {
        hrResting != nil || hrMin != nil || hrAvg != nil || hrMax != nil || !heartRate.isEmpty || spo2Avg != nil
            || spo2Min != nil || stressAvg != nil || hrv != nil || recoveryScore != nil
    }
}

/// A stored file the parser could not read, or read only in part.
struct MacHistoryFileProblem: Identifiable, Equatable, Sendable {
    /// The file id in hex.
    var id: String
    var kind: String
    /// ParseStatus raw value: partial, error or crc.
    var status: String
    var note: String
    var fetchedAt: Date
}

struct MacHistoryBattery: Equatable, Sendable {
    var level: Int
    var at: Date
}

struct MacHistorySnapshot: Equatable, Sendable {
    /// Newest first.
    var days: [MacHistoryDay] = []
    var problems: [MacHistoryFileProblem] = []
    /// Raw files kept for this band.
    var fileCount = 0
    var lastFetched: Date?
    var battery: MacHistoryBattery?
    /// The store could not be read.
    var loadError: String?
}

extension MacHistory {
    func load(_ id: UUID) throws -> MacHistorySnapshot {
        var snapshot = MacHistorySnapshot()

        snapshot.fileCount = try context.fetchCount(FetchDescriptor<ActivityBlob>(predicate: #Predicate { $0.bandID == id }))
        var newest = FetchDescriptor<ActivityBlob>(predicate: #Predicate { $0.bandID == id },
                                                   sortBy: [SortDescriptor(\.fetchedAt, order: .reverse)])
        newest.fetchLimit = 1
        snapshot.lastFetched = try context.fetch(newest).first?.fetchedAt
        let unread = try context.fetch(FetchDescriptor<ActivityBlob>(
            predicate: #Predicate { $0.bandID == id && ($0.parseStatus == "partial" || $0.parseStatus == "error" || $0.parseStatus == "crc") },
            sortBy: [SortDescriptor(\.ts, order: .reverse)]))
        snapshot.problems = unread.map {
            MacHistoryFileProblem(id: $0.fileID, kind: $0.kindLabel, status: $0.parseStatus, note: $0.parseNote ?? "",
                                  fetchedAt: $0.fetchedAt)
        }

        var minutes: [Int: MinuteSeries] = [:]
        for row in try context.fetch(FetchDescriptor<MinuteDay>(predicate: #Predicate { $0.bandID == id }))
        where minutes[row.dayIndex] == nil {
            minutes[row.dayIndex] = row.series
        }
        // Two summaries of one day: the one with more steps is the later one.
        var summaries: [Int: DaySummary] = [:]
        for row in try context.fetch(FetchDescriptor<DaySummary>(predicate: #Predicate { $0.bandID == id }))
        where (row.steps ?? -1) >= (summaries[row.dayIndex]?.steps ?? -1) {
            summaries[row.dayIndex] = row
        }
        let sleeps = Dictionary(grouping: try context.fetch(FetchDescriptor<SleepRecord>(
            predicate: #Predicate { $0.bandID == id && $0.isPrimary }, sortBy: [SortDescriptor(\.bedTime)])), by: \.dayIndex)
        let readings = Dictionary(grouping: try context.fetch(FetchDescriptor<ManualReading>(
            predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.ts)])), by: \.dayIndex)
        let workouts = Dictionary(grouping: try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.start)])), by: \.dayIndex)
        var scores: [Int: DailyScore] = [:]
        for row in try context.fetch(FetchDescriptor<DailyScore>(predicate: #Predicate { $0.bandID == id })) {
            scores[row.dayIndex] = row
        }

        // Live readings fall on the Mac's day: they carry no offset of their own.
        var live: [Int: [Sample]] = [:]
        for row in try context.fetch(FetchDescriptor<Sample>(predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.ts)])) {
            if row.kind == "battery" {
                snapshot.battery = MacHistoryBattery(level: row.level, at: row.ts)
            } else if row.steps > 0 || ValidRange.hr(row.heartRate) != nil || row.standingHours > 0 {
                live[DayKey.current(row.ts).index, default: []].append(row)
            }
        }

        let indexes = Set(minutes.keys).union(summaries.keys).union(sleeps.keys).union(readings.keys)
            .union(workouts.keys).union(scores.keys).union(live.keys)
        snapshot.days = indexes.sorted(by: >).map { index -> MacHistoryDay in
            let key = DayKey(index: index)
            let series = minutes[index]
            let summary = summaries[index]
            let nights = sleeps[index] ?? []
            let samples = live[index] ?? []
            let tz = series?.tzOffsetMinutes ?? summary?.tzOffsetMinutes ?? nights.first?.tzOffsetMinutes
                ?? workouts[index]?.first?.tzOffsetMinutes
                ?? TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: TimeInterval(index) * 86_400 + 43_200)) / 60
            var day = MacHistoryDay(day: key, tzOffsetMinutes: tz)

            // The larger of the band's files and its latest live count, as on the phone (DailyRollup.steps).
            let counted = series.flatMap { s in s.steps.contains { $0 != nil } ? s.stepTotal : nil }
            let liveSteps = samples.last { $0.steps > 0 }?.steps
            day.steps = [counted, summary?.steps, liveSteps].compactMap { $0 }.max()
            day.distanceMeters = series.flatMap { Self.total($0.distance) }
            day.activeCalories = summary?.activeCalories ?? series.flatMap { Self.total($0.kcal) }
            day.totalCalories = summary?.calories
            day.standingHours = summary?.standingMask.map(\.nonzeroBitCount) ?? samples.last { $0.standingHours > 0 }?.standingHours
            if let steps = day.steps, steps > 0 {
                day.hourlySteps = HourlySteps.compute(minuteSteps: series?.steps, dayStart: key.start(offsetMinutes: tz),
                                                      readings: samples.filter { $0.steps > 0 }.map { (ts: $0.ts, steps: $0.steps) })
            }

            // Heart rate through the day: the minute file, the night's own series where the minute
            // file is silent (the band keeps sleeping heart rate in the sleep file), live readings.
            var beats = series?.heartRate.map(ValidRange.hr) ?? [Int?](repeating: nil, count: MinuteSeries.slots)
            for sleep in nights + (sleeps[index + 1] ?? []) {
                guard let start = sleep.hrStart else { continue }
                for (i, raw) in sleep.hrValues.enumerated() {
                    let at = start.addingTimeInterval(TimeInterval(i * sleep.hrIntervalSeconds))
                    guard let minute = key.minute(of: at, offsetMinutes: tz), beats[minute] == nil else { continue }
                    beats[minute] = ValidRange.hr(Int(raw))
                }
            }
            for sample in samples {
                guard let minute = key.minute(of: sample.ts, offsetMinutes: tz), beats[minute] == nil else { continue }
                beats[minute] = ValidRange.hr(sample.heartRate)
            }
            let valid = beats.compactMap { $0 }
            day.hrMin = ValidRange.hr(summary?.hrMin) ?? valid.min()
            day.hrMax = ValidRange.hr(summary?.hrMax) ?? valid.max()
            day.hrAvg = ValidRange.hr(summary?.hrAvg) ?? Self.mean(valid)
            day.hrResting = scores[index]?.rhr.map { Int($0.rounded()) } ?? ValidRange.hr(summary?.hrResting)
            day.heartRate = stride(from: 0, to: MinuteSeries.slots, by: 10).compactMap { first in
                let bucket = beats[first ..< first + 10].compactMap { $0 }
                guard !bucket.isEmpty else { return nil }
                return MacHistoryPoint(minute: first + 5, bpm: Double(bucket.reduce(0, +)) / Double(bucket.count))
            }

            let oxygen = series?.spo2.compactMap(ValidRange.spo2) ?? []
            day.spo2Avg = ValidRange.spo2(summary?.spo2Avg) ?? Self.mean(oxygen)
            day.spo2Min = ValidRange.spo2(summary?.spo2Min) ?? oxygen.min()
            let stress = series?.stress.compactMap(ValidRange.stress) ?? []
            day.stressAvg = ValidRange.stress(summary?.stressAvg) ?? Self.mean(stress)
            day.stressMin = ValidRange.stress(summary?.stressMin) ?? stress.min()
            day.stressMax = ValidRange.stress(summary?.stressMax) ?? stress.max()

            if let score = scores[index] {
                day.hrv = score.hrv
                day.sleepScore = score.sleepScore
                day.recoveryScore = score.recoveryScore
                day.strain = score.strain
            }

            let around = [minutes[index - 1], series].compactMap { $0 }
            day.sleeps = nights.map { row in
                MacHistorySleep(id: row.sourceFileID, isNap: row.isNap, tzOffsetMinutes: row.tzOffsetMinutes,
                                metrics: SleepMetricsCalc.compute(row.draft().input, minutes: around, awakeHRMean: nil),
                                segments: StageSegment.unpack(row.stageTimeline))
            }
            day.readings = (readings[index] ?? []).map {
                MacHistoryReading(ts: $0.ts, kind: $0.kind, value: $0.value, celsius: $0.celsius)
            }
            day.workouts = (workouts[index] ?? []).map {
                MacHistoryWorkout(id: $0.sourceFileID, sport: $0.sport, start: $0.start, end: $0.end, activeSeconds: $0.activeSeconds,
                                  distanceMeters: $0.distanceMeters, steps: $0.steps, calories: $0.calories,
                                  hrAvg: $0.hrAvg, hrMax: $0.hrMax)
            }
            return day
        }
        return snapshot
    }

    /// The sum of the minutes that carry a value; nil when none does.
    private static func total(_ values: [Int?]) -> Int? {
        let known = values.compactMap { $0 }
        return known.isEmpty ? nil : known.reduce(0, +)
    }

    private static func mean(_ values: [Int]) -> Int? {
        values.isEmpty ? nil : Int((Double(values.reduce(0, +)) / Double(values.count)).rounded())
    }
}
