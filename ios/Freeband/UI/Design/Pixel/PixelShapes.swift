import SwiftUI

// Stair-stepped corners, after qNotes' PixelRectangle: a quarter circle rasterised on a grid of
// square cells. The frame is the outer outline minus an inner one, filled even-odd, so it stays
// crisp at any size (no strokes, no half pixels).

/// A rectangle with pixel corners. `radius` 0 is square, `PixelRectangle.full` a pixel circle or pill.
struct PixelRectangle: Shape {
    /// Corner radius in points; `.infinity` for a full circle or pill.
    var radius: CGFloat
    /// The side of one pixel cell in points.
    var pixel: CGFloat = 2

    /// Cards, sheets, panels.
    static let card = PixelRectangle(radius: FBTokenTable.Radius.card)
    /// Buttons, fields, segments, chips.
    static let control = PixelRectangle(radius: FBTokenTable.Radius.control)
    /// Small parts: knobs, legend keys.
    static let tiny = PixelRectangle(radius: 2)
    static let full = PixelRectangle(radius: .infinity)

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 0, rect.height > 0 else { return path }
        let corner = PixelCorner(rect: rect, radius: radius, pixel: pixel)
        corner.addOutline(to: &path, in: rect, insets: corner.insets, top: 0, side: 0)
        return path
    }

    /// The frame `width` cells wide. Fill it with `FillStyle(eoFill: true)`.
    func border(cells: Int = 1) -> PixelBorder {
        PixelBorder(shape: self, cells: cells)
    }
}

struct PixelBorder: Shape {
    var shape: PixelRectangle
    var cells: Int

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 0, rect.height > 0 else { return path }
        let corner = PixelCorner(rect: rect, radius: shape.radius, pixel: shape.pixel)
        corner.addOutline(to: &path, in: rect, insets: corner.insets, top: 0, side: 0)
        let width = CGFloat(cells) * corner.pixel
        let inner = rect.insetBy(dx: width, dy: width)
        guard inner.width > 0, inner.height > 0 else { return path }
        // Each inner row is one cell in from the outline on every side (4-neighbour erosion),
        // so the frame is one cell thick all the way round the steps.
        var insets = corner.insets
        for _ in 0..<cells {
            insets = insets.indices.map { i in
                let above = i > 0 ? insets[i - 1] : insets[i]
                let below = i + 1 < insets.count ? insets[i + 1] : 0
                return max(insets[i] + 1, above, below)
            }
            if !insets.isEmpty { insets.removeFirst() }
        }
        corner.addOutline(to: &path, in: rect, insets: insets, top: cells, side: cells)
        return path
    }
}

/// The stair of one corner: for each cell row from the edge, how many cells the outline is inset.
private struct PixelCorner {
    let pixel: CGFloat
    let insets: [Int]

    init(rect: CGRect, radius: CGFloat, pixel: CGFloat) {
        let limit = min(rect.width, rect.height) / 2
        let radius = max(0, min(radius, limit))
        let count = Int((radius / pixel).rounded())
        guard count > 0 else {
            self.pixel = pixel
            self.insets = []
            return
        }
        // A full circle must meet itself exactly, so the cells stretch to fit the radius.
        self.pixel = radius >= limit ? radius / CGFloat(count) : pixel
        let r = CGFloat(count)
        self.insets = (0..<count).map { row in
            let y = r - CGFloat(row) - 0.5
            let extent = min(count, max(1, Int((sqrt(max(0, r * r - y * y)) + 0.5).rounded(.down))))
            return count - extent
        }
    }

    /// Clockwise outline: `insets[i]` is the inset of cell row `top + i`; straight rows use `side`.
    func addOutline(to path: inout Path, in rect: CGRect, insets: [Int], top: Int, side: Int) {
        let p = pixel
        let y0 = rect.minY + CGFloat(top) * p
        let y1 = rect.maxY - CGFloat(top) * p
        let straight = CGFloat(side) * p
        // Rows from the top edge: (upper y, lower y, inset).
        var rows: [(CGFloat, CGFloat, CGFloat)] = []
        for (i, inset) in insets.enumerated() {
            let a = y0 + CGFloat(i) * p
            rows.append((a, a + p, CGFloat(max(inset, side)) * p))
        }
        let bodyTop = y0 + CGFloat(insets.count) * p
        let bodyBottom = y1 - CGFloat(insets.count) * p
        if bodyBottom > bodyTop { rows.append((bodyTop, bodyBottom, straight)) }
        for (i, inset) in insets.enumerated().reversed() {
            let b = y1 - CGFloat(i) * p
            rows.append((b - p, b, CGFloat(max(inset, side)) * p))
        }
        guard let first = rows.first else {
            path.addRect(rect.insetBy(dx: straight, dy: CGFloat(top) * p))
            return
        }
        path.move(to: CGPoint(x: rect.minX + first.2, y: first.0))
        for row in rows {
            path.addLine(to: CGPoint(x: rect.maxX - row.2, y: row.0))
            path.addLine(to: CGPoint(x: rect.maxX - row.2, y: row.1))
        }
        for row in rows.reversed() {
            path.addLine(to: CGPoint(x: rect.minX + row.2, y: row.1))
            path.addLine(to: CGPoint(x: rect.minX + row.2, y: row.0))
        }
        path.closeSubpath()
    }
}

extension View {
    /// Pixel-cornered background and frame. `line: nil` draws no frame.
    func pixelFrame(_ shape: PixelRectangle = .card, fill: Color? = PixelColor.surface,
                    line: Color? = PixelColor.line, cells: Int = 1) -> some View {
        background {
            if let fill { shape.fill(fill) }
        }
        .overlay {
            if let line {
                shape.border(cells: cells)
                    .fill(line, style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)
            }
        }
    }

    /// The hard, offset drop shadow of a raised pixel part.
    func pixelShadow(_ shape: PixelRectangle = .card, color: Color = PixelColor.line, offset: CGFloat = 4) -> some View {
        background {
            shape.fill(color).offset(x: offset, y: offset)
        }
    }
}

/// A dashed frame: the mark of a destructive or provisional control.
struct PixelDashedFrame: View {
    var line: Color = PixelColor.line

    var body: some View {
        Rectangle()
            .strokeBorder(line, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            .allowsHitTesting(false)
    }
}

/// A 2pt divider; `dashed` draws a pixel dotted line.
struct PixelDivider: View {
    var dashed = false
    var color: Color = PixelColor.faint

    var body: some View {
        Group {
            if dashed {
                GeometryReader { geometry in
                    Path { path in
                        for x in stride(from: CGFloat(0), to: geometry.size.width, by: 6) {
                            path.addRect(CGRect(x: x, y: 0, width: 2, height: 2))
                        }
                    }
                    .fill(color)
                }
            } else {
                Rectangle().fill(color)
            }
        }
        .frame(height: 2)
        .accessibilityHidden(true)
    }
}

/// Checkerboard fills: levels of grey that read as pixel art (chart series, disabled areas).
enum PixelDither: CaseIterable {
    case quarter, half, threeQuarter

    /// A tiling paint of 2pt pixels on transparent, in the foreground style.
    func paint() -> ImagePaint {
        ImagePaint(image: Image(decorative: tile, scale: 0.5).renderingMode(.template).interpolation(.none))
    }

    private var tile: CGImage {
        switch self {
        case .quarter: PixelDither.quarterTile
        case .half: PixelDither.halfTile
        case .threeQuarter: PixelDither.threeQuarterTile
        }
    }

    private static let quarterTile = bitmap([[1, 0], [0, 0]])
    private static let halfTile = bitmap([[1, 0], [0, 1]])
    private static let threeQuarterTile = bitmap([[1, 1], [1, 0]])

    private static func bitmap(_ rows: [[UInt8]]) -> CGImage {
        let side = rows.count
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for (y, row) in rows.enumerated() {
            for (x, on) in row.enumerated() where on == 1 {
                context.fill(CGRect(x: x, y: side - 1 - y, width: 1, height: 1))
            }
        }
        return context.makeImage()!
    }
}

#Preview("Pixel shapes") {
    VStack(spacing: 24) {
        Text(verbatim: "Card").frame(width: 200, height: 80).pixelFrame()
        Text(verbatim: "Control").frame(width: 200, height: 44).pixelFrame(.control).pixelShadow(.control)
        Color.clear.frame(width: 44, height: 44).pixelFrame(.full)
        Rectangle().fill(PixelDither.half.paint()).frame(width: 200, height: 40)
        PixelDivider(dashed: true).frame(width: 200)
    }
    .padding(40)
    .background(PixelColor.paper)
    .foregroundStyle(PixelColor.ink)
    .preferredColorScheme(.dark)
}
