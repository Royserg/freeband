import Foundation

extension PhotoFace {
    struct Point: Codable, Equatable, Sendable {
        var x: Int
        var y: Int
    }

    enum Item: String, CaseIterable, CodingKey, Codable, Sendable {
        case clock, steps, heart, battery

        var halfWidth: Int {
            switch self {
            case .clock: 108
            case .steps: 45
            case .heart, .battery: 27
            }
        }

        var initial: Point {
            switch self {
            case .clock: Point(x: 168, y: 104)
            case .steps: Point(x: 74, y: 390)
            case .heart: Point(x: 180, y: 390)
            case .battery: Point(x: 270, y: 390)
            }
        }
    }

    struct Layout: Codable, Equatable, Sendable {
        private(set) var centers: [Item: Point] = [:]
        var hasReadings: Bool { centers.keys.contains { $0 != .clock } }

        init() {}

        mutating func set(_ item: Item, at point: Point?) {
            guard let point else {
                centers[item] = nil
                return
            }
            let x = min(330 - item.halfWidth, max(6 + item.halfWidth, point.x))
            let y = min(438, max(66, point.y))
            // If the target overlaps, try the nearest free edge of another widget.
            var xs = [x, 19 + item.halfWidth, 317 - item.halfWidth], ys = [y, 420, 66, 438]
            for other in Item.allCases where other != item {
                guard let center = centers[other] else { continue }
                let gap = item.halfWidth + other.halfWidth + 10
                xs += [center.x - gap, center.x + gap]
                ys += [center.y - 70, center.y + 70]
            }
            var best = Int.max
            for cy in ys where (66...438).contains(cy) {
                let inset = cy > 420 ? 19 : 6
                for cx in xs where cx >= inset + item.halfWidth && cx <= 336 - inset - item.halfWidth {
                    let distance = (cx - x) * (cx - x) + (cy - y) * (cy - y)
                    guard distance < best, !centers.contains(where: { other, value in
                        other != item && abs(value.y - cy) < 70 && abs(value.x - cx) < item.halfWidth + other.halfWidth + 10
                    }) else { continue }
                    best = distance
                    centers[item] = Point(x: cx, y: cy)
                }
            }
        }

        private enum CodingKeys: String, CodingKey { case centers }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if container.contains(.centers) {
                let saved = try container.decode([Item: Point].self, forKey: .centers)
                for item in Item.allCases { set(item, at: saved[item]) }
                return
            }
            // Build 9 stored the row name for each field, not screen coordinates.
            enum Row: String, Decodable { case off, top, middle, bottom }
            let old = try decoder.container(keyedBy: Item.self)
            let rows = try Item.allCases.map { try old.decode(Row.self, forKey: $0) }
            for (row, y) in [(Row.top, 108), (.middle, 248), (.bottom, 388)] {
                let readings = zip(Item.allCases, rows).compactMap { item, value in
                    item != .clock && value == row ? item : nil
                }
                let clock = rows[0] == row
                if clock { set(.clock, at: Point(x: 168, y: readings.isEmpty ? y : y - 35)) }
                let total = readings.reduce(0) { $0 + $1.halfWidth * 2 + 21 }
                var x = (336 - total + 9) / 2
                for item in readings {
                    set(item, at: Point(x: x + 6 + item.halfWidth, y: clock ? y + 35 : y))
                    x += item.halfWidth * 2 + 21
                }
            }
        }
    }
}
