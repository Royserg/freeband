import SwiftUI

/// A 7-day shape at row scale: 56×20, one stepped textSecondary line and a block on the last
/// value. Monochrome on purpose and hidden from VoiceOver: the row's label already says the
/// value and the delta. Missing days break the line.
struct Sparkline: View {
    let values: [Double?]
    var color: Color = .textSecondary
    var expands = false

    var body: some View {
        Canvas { context, size in
            let cell = PixelMarks.cell
            let known = values.compactMap { $0 }
            guard let lo = known.min(), let hi = known.max(), values.count > 1 else {
                // Nothing to draw: a flat rule keeps the row's rhythm.
                context.fill(Path(CGRect(x: 0, y: PixelMarks.snap(size.height / 2), width: size.width, height: cell)),
                             with: .color(.hairlineStrong))
                return
            }
            let dot = cell * 3
            let span = hi - lo
            let step = (size.width - dot) / CGFloat(values.count - 1)
            func point(_ index: Int, _ value: Double) -> CGPoint {
                let y = span == 0 ? 0.5 : (value - lo) / span
                return CGPoint(x: cell + CGFloat(index) * step, y: cell + (size.height - dot) * (1 - y))
            }
            var path = Path()
            var run: [CGPoint] = []
            for (index, value) in values.enumerated() {
                if let value {
                    run.append(point(index, value))
                } else {
                    PixelMarks.addStairs(&path, through: run)
                    run = []
                }
            }
            PixelMarks.addStairs(&path, through: run)
            if let lastIndex = values.lastIndex(where: { $0 != nil }), let last = values[lastIndex] {
                let p = PixelMarks.snap(point(lastIndex, last))
                path.addRect(CGRect(x: p.x - cell, y: p.y - cell, width: dot, height: dot))
            }
            context.fill(path, with: .color(color))
        }
        .frame(width: expands ? nil : FBSize.sparklineWidth, height: expands ? 28 : FBSize.sparklineHeight)
        .accessibilityHidden(true)
    }
}

// MARK: pixel marks, shared by the chart drawings

/// Geometry on the charts' pixel grid.
enum PixelMarks {
    static let cell: CGFloat = 2

    static func snap(_ value: CGFloat) -> CGFloat { (value / cell).rounded(.down) * cell }

    static func snap(_ point: CGPoint) -> CGPoint { CGPoint(x: snap(point.x), y: snap(point.y)) }

    /// One unbroken run as a stair, one cell thick: each value holds until halfway to the next.
    /// A run of one value is a small block.
    static func addStairs(_ path: inout Path, through points: [CGPoint]) {
        guard let first = points.first else { return }
        var previous = snap(first)
        if points.count == 1 {
            path.addRect(CGRect(x: previous.x - cell / 2, y: previous.y - cell / 2, width: cell * 2, height: cell * 2))
            return
        }
        for point in points.dropFirst() {
            let next = snap(point)
            let middle = snap((previous.x + next.x) / 2)
            path.addRect(CGRect(x: previous.x, y: previous.y, width: middle - previous.x + cell, height: cell))
            path.addRect(CGRect(x: middle, y: min(previous.y, next.y), width: cell, height: abs(next.y - previous.y) + cell))
            path.addRect(CGRect(x: middle, y: next.y, width: next.x - middle + cell, height: cell))
            previous = next
        }
    }

    /// The area of `rect` as a mark: solid, or the checkerboard of `dither` on the shared grid.
    static func area(_ rect: CGRect, dither: PixelDither?) -> Path {
        guard let dither else { return Path(rect) }
        var path = Path()
        guard rect.width > 0, rect.height > 0 else { return path }
        for row in Int((rect.minY / cell).rounded(.down)) ..< Int((rect.maxY / cell).rounded(.up)) {
            for column in Int((rect.minX / cell).rounded(.down)) ..< Int((rect.maxX / cell).rounded(.up)) {
                let evenColumn = column.isMultiple(of: 2)
                let evenRow = row.isMultiple(of: 2)
                let lit = switch dither {
                case .quarter: evenColumn && evenRow
                case .half: evenColumn == evenRow
                case .threeQuarter: evenColumn || evenRow
                }
                guard lit else { continue }
                path.addRect(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell)
                    .intersection(rect))
            }
        }
        return path
    }
}

/// A mark's fill: a grey, solid or checkered, so series differ by more than their level.
struct PixelFill {
    let color: Color
    var dither: PixelDither?
}

extension GraphicsContext {
    func fill(_ rect: CGRect, with mark: PixelFill) {
        fill(PixelMarks.area(rect, dither: mark.dither), with: .color(mark.color))
    }
}

/// A rectangle of one fill: legend swatches and rules. It takes the size it is given.
struct PixelPatch: View {
    let fill: PixelFill

    var body: some View {
        Canvas { context, size in
            context.fill(CGRect(origin: .zero, size: size), with: fill)
        }
        .accessibilityHidden(true)
    }
}

#Preview("Sparkline") {
    FBPreviewMatrix {
        HStack(spacing: FBSpace.m) {
            Sparkline(values: [6.1, 7.4, 5.2, 8.8, 7.9, 6.4, 6.4])
            Sparkline(values: [58, 57, 57, 56, nil, 55, 56])
            Sparkline(values: [96, 96, 96, 96, 96, 96, 96])
            Sparkline(values: [])
        }
    }
}
