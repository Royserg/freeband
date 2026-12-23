import Foundation
import SwiftData

enum MacHistoryError: LocalizedError {
    /// The store could not be read, so there is nothing truthful to export.
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let reason): return reason
        }
    }
}

/// The export of one band's history: one JSON document, schema `freeband.history.v1`.
///
/// `days` holds what the history shows (the band's totals and Freeband's scores) with the minute
/// values of each day; `sleeps`, `manual_readings`, `workouts` and `samples` hold the stored rows.
/// Times are ISO 8601 in UTC, with the band's offset beside them. A value the band did not send
/// is left out (null inside the minute arrays). RR intervals and the raw files are not included,
/// and neither is the band's identifier.
extension MacHistory {
    static let exportSchema = "freeband.history.v1"

    func exportJSON(_ id: UUID, at date: Date = Date()) throws -> Data {
        let snapshot = snapshot(id)
        if let reason = snapshot.loadError { throw MacHistoryError.unreadable(reason) }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        func time(_ date: Date) -> String { iso.string(from: date) }
        func object(_ pairs: [(String, Any?)]) -> [String: Any] {
            var out: [String: Any] = [:]
            for (key, value) in pairs { if let value { out[key] = value } }
            return out
        }
        func slots(_ values: [Int?]) -> [Any] { values.map { $0.map { $0 as Any } ?? NSNull() } }

        var minutes: [Int: MinuteSeries] = [:]
        for row in try context.fetch(FetchDescriptor<MinuteDay>(predicate: #Predicate { $0.bandID == id }))
        where minutes[row.dayIndex] == nil {
            minutes[row.dayIndex] = row.series
        }

        let days: [[String: Any]] = snapshot.days.reversed().map { day in
            var row = object([
                ("day", day.day.string), ("utc_offset_minutes", day.tzOffsetMinutes), ("steps", day.steps),
                ("distance_m", day.distanceMeters), ("active_kcal", day.activeCalories), ("total_kcal", day.totalCalories),
                ("standing_hours", day.standingHours), ("hourly_steps", day.hourlySteps.isEmpty ? nil : day.hourlySteps),
            ])
            let heart = object([("resting", day.hrResting), ("min", day.hrMin), ("avg", day.hrAvg), ("max", day.hrMax)])
            if !heart.isEmpty { row["heart_rate"] = heart }
            let oxygen = object([("avg", day.spo2Avg), ("min", day.spo2Min)])
            if !oxygen.isEmpty { row["spo2"] = oxygen }
            let stress = object([("avg", day.stressAvg), ("min", day.stressMin), ("max", day.stressMax)])
            if !stress.isEmpty { row["stress"] = stress }
            let scores = object([("sleep", day.sleepScore), ("recovery", day.recoveryScore), ("strain", day.strain),
                                 ("hrv_rmssd_ms", day.hrv)])
            if !scores.isEmpty { row["scores"] = scores }
            if let series = minutes[day.day.index] {
                row["minutes"] = [
                    "steps": slots(series.steps), "heart_rate": slots(series.heartRate), "spo2": slots(series.spo2),
                    "stress": slots(series.stress), "active_kcal": slots(series.kcal), "distance_m": slots(series.distance),
                ]
            }
            return row
        }

        let sleeps: [[String: Any]] = try context.fetch(FetchDescriptor<SleepRecord>(
            predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.bedTime)])).map { s in
            var row = object([
                ("day", s.day), ("utc_offset_minutes", s.tzOffsetMinutes), ("bed_time", time(s.bedTime)),
                ("wake_time", time(s.wakeTime)), ("source", s.kind), ("nap", s.isNap), ("primary", s.isPrimary),
                ("deep_minutes", s.deepMinutes), ("light_minutes", s.lightMinutes), ("rem_minutes", s.remMinutes),
                ("awake_minutes", s.awakeMinutes), ("wake_count", s.wakeCount),
            ])
            let stages = StageSegment.unpack(s.stageTimeline)
            if !stages.isEmpty {
                row["stages"] = stages.map { ["start": time($0.start), "minutes": $0.minutes, "stage": "\($0.stage)"] as [String: Any] }
            }
            if let start = s.hrStart, !s.hrValues.isEmpty {
                row["heart_rate"] = ["start": time(start), "interval_seconds": s.hrIntervalSeconds,
                                     "values": s.hrValues.map(Int.init)] as [String: Any]
            }
            if let start = s.spo2Start, !s.spo2Values.isEmpty {
                row["spo2"] = ["start": time(start), "interval_seconds": s.spo2IntervalSeconds,
                               "values": s.spo2Values.map(Int.init)] as [String: Any]
            }
            return row
        }

        let readings: [[String: Any]] = try context.fetch(FetchDescriptor<ManualReading>(
            predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.ts)])).map {
            object([("ts", time($0.ts)), ("day", $0.day), ("kind", $0.kind), ("value", $0.value), ("celsius", $0.celsius)])
        }

        let workouts: [[String: Any]] = try context.fetch(FetchDescriptor<Workout>(
            predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.start)])).map { w in
            object([
                ("sport", w.sport), ("day", w.day), ("utc_offset_minutes", w.tzOffsetMinutes), ("start", time(w.start)),
                ("end", time(w.end)), ("active_seconds", w.activeSeconds), ("distance_m", w.distanceMeters), ("steps", w.steps),
                ("active_kcal", w.calories), ("total_kcal", w.totalCalories), ("hr_avg", w.hrAvg), ("hr_max", w.hrMax),
                ("hr_min", w.hrMin), ("pace_avg_s_per_km", w.paceAvg), ("pace_best_s_per_km", w.paceBest),
                ("speed_avg_kmh", w.speedAvg), ("speed_max_kmh", w.speedMax), ("cadence_avg", w.cadenceAvg),
                ("cadence_max", w.cadenceMax), ("aerobic_effect", w.aerobicEffect), ("anaerobic_effect", w.anaerobicEffect),
                ("vo2max", w.vo2max), ("recovery_hours", w.recoveryHours), ("load", w.load), ("vitality", w.vitality),
            ])
        }

        let samples: [[String: Any]] = try context.fetch(FetchDescriptor<Sample>(
            predicate: #Predicate { $0.bandID == id }, sortBy: [SortDescriptor(\.ts)])).map { s in
            if s.kind == "battery" { return ["type": s.kind, "ts": time(s.ts), "battery": s.level] }
            return ["type": s.kind, "ts": time(s.ts), "steps": s.steps, "calories": s.calories, "heart_rate": ValidRange.hr(s.heartRate) ?? 0,
                    "standing_hours": s.standingHours]
        }

        let body: [String: Any] = [
            "schema": Self.exportSchema, "exported_at": time(date), "days": days, "sleeps": sleeps,
            "manual_readings": readings, "workouts": workouts, "samples": samples,
        ]
        return try JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
    }
}
