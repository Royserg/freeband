import Foundation

/// A sample at a transition belongs to the next stage. Gaps have no samples.
struct NightInterval {
    let start: Date
    let end: Date

    func contains(_ time: Date) -> Bool { start <= time && time < end }

    func mean(_ samples: [(Date, Double)]) -> Double? {
        var sum = 0.0
        var count = 0
        for (date, value) in samples where contains(date) && value.isFinite {
            sum += value
            count += 1
        }
        return count > 0 ? sum / Double(count) : nil
    }
}
