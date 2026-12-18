import Foundation

/// A drawing surface on the art grid of the pixel faces: one byte for each art pixel, a grey level
/// 0 to 5 (an index into `PixelFace.greyLevels`). One art pixel is 4 × 4 screen pixels.
struct PixelFaceCanvas: Sendable {
    let width: Int
    let height: Int
    private(set) var levels: [UInt8]

    init(_ width: Int, _ height: Int) {
        self.width = width
        self.height = height
        levels = [UInt8](repeating: 0, count: width * height)
    }

    func at(_ x: Int, _ y: Int) -> UInt8 {
        x >= 0 && x < width && y >= 0 && y < height ? levels[y * width + x] : 0
    }

    /// A pixel outside the canvas is ignored, so a shape may hang over an edge.
    mutating func set(_ x: Int, _ y: Int, _ level: UInt8) {
        if x >= 0 && x < width && y >= 0 && y < height { levels[y * width + x] = level }
    }

    mutating func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int, _ level: UInt8) {
        for py in max(0, y)..<max(0, min(height, y + h)) {
            for px in max(0, x)..<max(0, min(width, x + w)) { levels[py * width + px] = level }
        }
    }

    /// The 4 × 4 Bayer matrix: the order in which the pixels of a cell switch on.
    private static let bayer: [Int] = [0, 8, 2, 10, 12, 4, 14, 6, 3, 11, 1, 9, 15, 7, 13, 5]

    /// Ordered dithering: true for `amount` of every 16 pixels, in a fixed pattern.
    static func dithered(_ x: Int, _ y: Int, _ amount: Int) -> Bool {
        bayer[(y & 3) * 4 + (x & 3)] < amount
    }

    mutating func dither(_ x: Int, _ y: Int, _ level: UInt8, _ amount: Int) {
        if Self.dithered(x, y, amount) { set(x, y, level) }
    }


    /// Draws sprite rows: a digit 0 to 5 sets that level, any other character leaves the pixel.
    mutating func stamp(_ rows: [String], _ x: Int, _ y: Int) {
        for (dy, row) in rows.enumerated() {
            for (dx, character) in row.utf8.enumerated() where character >= 0x30 && character <= 0x35 {
                set(x + dx, y + dy, character - 0x30)
            }
        }
    }

    mutating func paste(_ other: PixelFaceCanvas, _ x: Int, _ y: Int) {
        for py in 0..<other.height {
            for px in 0..<other.width { set(x + px, y + py, other.levels[py * other.width + px]) }
        }
    }


    /// Fills every column from its top in `tops` down to `bottom`: a silhouette from a height list.
    mutating func silhouette(_ tops: [Int], bottom: Int, _ level: UInt8) {
        for (x, top) in tops.enumerated() where top <= bottom {
            fill(x, top, 1, bottom - top + 1, level)
        }
    }

    /// The top of a ridge for every column, from hand-placed points joined by straight slopes.
    static func ridge(_ points: [(x: Int, y: Int)], width: Int) -> [Int] {
        var tops = [Int](repeating: Int.max, count: width)
        for (from, to) in zip(points, points.dropFirst()) {
            for x in max(0, from.x)...min(width - 1, to.x) {
                let span = max(1, to.x - from.x)
                tops[x] = from.y + ((to.y - from.y) * (x - from.x) * 2 + span).floorDivided(by: span * 2)
            }
        }
        return tops
    }

    /// Every art pixel as `factor` × `factor` screen pixels, row by row.
    func scaled(_ factor: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: width * factor * height * factor)
        let rowLength = width * factor
        out.withUnsafeMutableBufferPointer { buffer in
            for y in 0..<height {
                let first = y * factor * rowLength
                for x in 0..<width {
                    let level = levels[y * width + x]
                    guard level != 0 else { continue }
                    for dx in 0..<factor { buffer[first + x * factor + dx] = level }
                }
                for dy in 1..<factor {
                    for index in 0..<rowLength { buffer[first + dy * rowLength + index] = buffer[first + index] }
                }
            }
        }
        return out
    }
}

private extension Int {
    func floorDivided(by divisor: Int) -> Int {
        let quotient = self / divisor
        return self % divisor != 0 && (self < 0) != (divisor < 0) ? quotient - 1 : quotient
    }
}

/// How the lit pixels of a digit are shaded.
enum PixelFaceDigitStyle {
    /// White, dithered to light grey toward the bottom.
    case moonlit
    /// Only the rim, for the always-on face.
    case outline

    func level(x: Int, y: Int, height: Int, edge: Bool) -> UInt8 {
        switch self {
        case .moonlit:
            let fade = (y - height / 2) * 14 / (height / 2)
            return PixelFaceCanvas.dithered(x, y, fade) ? 4 : 5
        case .outline:
            return edge ? 4 : 0
        }
    }
}

/// The characters of the time: hand-written patterns of 13 rows, drawn at twice their size with stepped corners.
enum PixelFaceGlyphs {
    /// 0 to 9, then the minus sign: the order of the band's digit image list.
    static let digits: [[String]] = [
        [".#####.", "#######", "##...##", "##...##", "##...##", "##...##", "##...##",
         "##...##", "##...##", "##...##", "##...##", "#######", ".#####."],
        ["...##..", "..###..", ".####..", ".####..", "...##..", "...##..", "...##..",
         "...##..", "...##..", "...##..", "...##..", ".######", ".######"],
        [".#####.", "#######", "##...##", ".....##", ".....##", "....###", "...###.",
         "..###..", ".###...", "###....", "##.....", "#######", "#######"],
        [".#####.", "#######", "##...##", ".....##", ".....##", "..####.", "..####.",
         ".....##", ".....##", ".....##", "##...##", "#######", ".#####."],
        ["##...##", "##...##", "##...##", "##...##", "##...##", "#######", ".######",
         ".....##", ".....##", ".....##", ".....##", ".....##", ".....##"],
        ["#######", "#######", "##.....", "##.....", "##.....", "######.", "#######",
         ".....##", ".....##", ".....##", "##...##", "#######", ".#####."],
        [".#####.", "#######", "##...##", "##.....", "##.....", "######.", "#######",
         "##...##", "##...##", "##...##", "##...##", "#######", ".#####."],
        ["#######", "#######", ".....##", ".....##", "....##.", "....##.", "...##..",
         "...##..", "..##...", "..##...", "..##...", "..##...", "..##..."],
        [".#####.", "#######", "##...##", "##...##", "##...##", ".#####.", ".#####.",
         "##...##", "##...##", "##...##", "##...##", "#######", ".#####."],
        [".#####.", "#######", "##...##", "##...##", "##...##", "##...##", "#######",
         ".######", ".....##", ".....##", "##...##", "#######", ".#####."],
        [".......", ".......", ".......", ".......", ".......", ".......", ".#####.",
         ".#####.", ".......", ".......", ".......", ".......", "......."],
    ]

    /// Tabular clock numerals with square terminals and a stepped slash on zero.
    static let square = [
        [62, 127, 99, 103, 111, 123, 115, 99, 127, 62],
        [12, 28, 60, 44, 12, 12, 12, 12, 63, 63],
        [62, 127, 99, 3, 7, 30, 56, 112, 127, 127],
        [127, 127, 6, 12, 30, 31, 3, 99, 127, 62],
        [6, 14, 30, 54, 102, 102, 127, 127, 6, 6],
        [127, 127, 96, 96, 126, 127, 3, 99, 127, 62],
        [30, 62, 112, 96, 126, 127, 99, 99, 127, 62],
        [127, 127, 3, 6, 6, 12, 12, 24, 24, 24],
        [62, 127, 99, 99, 62, 127, 99, 99, 127, 62],
        [62, 127, 99, 99, 127, 63, 3, 7, 62, 60],
        [0, 0, 0, 0, 62, 62, 0, 0, 0, 0],
    ]

    static let small = [
        [14, 31, 27, 27, 27, 27, 27, 27, 31, 14],
        [6, 14, 30, 6, 6, 6, 6, 6, 31, 31],
        [14, 31, 27, 3, 7, 14, 28, 24, 31, 31],
        [30, 31, 3, 3, 14, 15, 3, 3, 31, 30],
        [3, 7, 15, 27, 27, 31, 31, 3, 3, 3],
        [31, 31, 24, 24, 30, 31, 3, 3, 31, 30],
        [14, 30, 24, 24, 30, 31, 27, 27, 31, 14],
        [31, 31, 3, 3, 6, 6, 12, 12, 12, 12],
        [14, 31, 27, 27, 14, 31, 27, 27, 31, 14],
        [14, 31, 27, 27, 31, 15, 3, 3, 15, 14],
        [0, 0, 0, 0, 31, 31, 0, 0, 0, 0],
    ]

    static func block(_ rows: [Int], small: Bool = false, outline: Bool = false) -> PixelFaceCanvas {
        let width = small ? 5 : 7
        let scale = small ? 1 : 2
        var cell = PixelFaceCanvas(small ? 6 : 16, rows.count * scale)
        func lit(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && x < width * scale && y >= 0 && y < cell.height &&
                rows[y / scale] & (1 << (width - 1 - x / scale)) != 0
        }
        for y in 0..<cell.height {
            for x in 0..<(width * scale) where lit(x, y) {
                if outline && lit(x - 1, y) && lit(x + 1, y) && lit(x, y - 1) && lit(x, y + 1) { continue }
                cell.set(x + (small ? 0 : 1), y, outline ? 4 : 5)
            }
        }
        return cell
    }

    static let colon: [String] = [
        "....", "....", "....", ".##.", ".##.", "....", "....",
        "....", ".##.", ".##.", "....", "....", "....",
    ]

    /// A pattern at twice its size on black, with `padding` empty columns on each side.
    /// A quarter of a pattern pixel takes the value of its two outer neighbours when they agree
    /// with each other and not with the neighbours on the opposite sides: corners and slopes get a step.
    static func cell(_ pattern: [String], _ style: PixelFaceDigitStyle, padding: Int) -> PixelFaceCanvas {
        let rows = pattern.map { Array($0.utf8).map { $0 == 0x23 } }
        let patternWidth = rows[0].count
        func on(_ x: Int, _ y: Int) -> Bool {
            y >= 0 && y < rows.count && x >= 0 && x < patternWidth && rows[y][x]
        }

        let width = patternWidth * 2
        let height = rows.count * 2
        var mask = [Bool](repeating: false, count: width * height)
        for y in 0..<rows.count {
            for x in 0..<patternWidth {
                let centre = on(x, y)
                let up = on(x, y - 1), down = on(x, y + 1), left = on(x - 1, y), right = on(x + 1, y)
                mask[y * 2 * width + x * 2] = left == up && left != down && up != right ? up : centre
                mask[y * 2 * width + x * 2 + 1] = up == right && up != left && right != down ? right : centre
                mask[(y * 2 + 1) * width + x * 2] = down == left && down != right && left != up ? left : centre
                mask[(y * 2 + 1) * width + x * 2 + 1] = right == down && right != up && down != left ? down : centre
            }
        }
        func lit(_ x: Int, _ y: Int) -> Bool {
            x >= 0 && x < width && y >= 0 && y < height && mask[y * width + x]
        }

        var canvas = PixelFaceCanvas(width + padding * 2, height)
        for y in 0..<height {
            for x in 0..<width where lit(x, y) {
                let edge = !(lit(x - 1, y) && lit(x + 1, y) && lit(x, y - 1) && lit(x, y + 1))
                canvas.set(x + padding, y, style.level(x: x, y: y, height: height, edge: edge))
            }
        }
        return canvas
    }
}

/// The art of one face on the grid of 84 × 120 art pixels, and the screen it makes at a time.
struct PixelFaceArt: Sendable {
    static let scale = 4
    static let columns = PixelFace.width / scale
    static let rows = PixelFace.height / scale
    /// The left edge of the hour's two cells, of the colon, and of the minute's two cells.
    static let hourColumn = 6
    static let colonColumn = 38
    static let minuteColumn = 46
    /// The time of the preview image inside the file.
    static let previewHour = 10
    static let previewMinute = 9

    /// One face of the file: the scene with the colon, and the digit cells drawn over it.
    struct Layer: Sendable {
        let scene: PixelFaceCanvas
        let digits: [PixelFaceCanvas]
        var metrics: [PixelFaceCanvas] = []
    }

    let normal: Layer
    let alwaysOn: Layer
    /// The top of the digit cells.
    let digitRow: Int

    /// The art of a face. It is drawn at the first use and kept.
    static func of(_ face: PixelFace) -> PixelFaceArt {
        face == .plus ? plus : moonrise
    }

    private static let moonrise = PixelFaceArt(drawing: .moonrise)
    private static let plus = PixelFaceArt(drawing: .plus)

    private init(drawing face: PixelFace) {
        var scene: PixelFaceCanvas
        var dark = PixelFaceCanvas(Self.columns, Self.rows)
        switch face {
        case .moonrise:
            digitRow = 12
            scene = PixelFaceScenes.moonrise(boatY: 95)
            scene.paste(PixelFaceGlyphs.cell(PixelFaceGlyphs.colon, .moonlit, padding: 0), Self.colonColumn, digitRow)
            dark.paste(PixelFaceGlyphs.cell(PixelFaceGlyphs.colon, .outline, padding: 0), Self.colonColumn, digitRow)
            normal = Layer(scene: scene, digits: PixelFaceGlyphs.digits.map { PixelFaceGlyphs.cell($0, .moonlit, padding: 1) })
            alwaysOn = Layer(scene: dark, digits: PixelFaceGlyphs.digits.map { PixelFaceGlyphs.cell($0, .outline, padding: 1) })
        case .plus:
            digitRow = 10
            scene = PixelFaceCanvas(Self.columns, Self.rows)
            scene.paste(PixelFaceScenes.moonrise(boatY: 88), 0, -8)
            scene.fill(0, 0, Self.columns, 32, 0)
            scene.fill(0, 92, Self.columns, Self.rows - 92, 0)
            for y in [digitRow + 4, digitRow + 12] {
                scene.fill(40, y, 4, 4, 5)
                dark.fill(40, y, 4, 4, 3)
                dark.fill(41, y + 1, 2, 2, 0)
            }
            for (item, icon) in zip(Self.readings, Self.icons) {
                scene.stamp(icon, item.center - icon[0].count / 2, 94 + (10 - icon.count) / 2)
            }
            normal = Layer(scene: scene, digits: PixelFaceGlyphs.square.map { PixelFaceGlyphs.block($0) },
                           metrics: PixelFaceGlyphs.small.map { PixelFaceGlyphs.block($0, small: true) })
            alwaysOn = Layer(scene: dark, digits: PixelFaceGlyphs.square.map { PixelFaceGlyphs.block($0, outline: true) })
        }
    }

    /// The grey levels of the 336 × 480 screen: the scene, then the cells of the hour and of the minute.
    /// An hour outside 0 to 23 or a minute outside 0 to 59 wraps around.
    func screen(_ layer: Layer, hour: Int, minute: Int) -> [UInt8] {
        let hour = (hour % 24 + 24) % 24
        let minute = (minute % 60 + 60) % 60
        let cellWidth = layer.digits[0].width
        var canvas = layer.scene
        canvas.paste(layer.digits[hour / 10], Self.hourColumn, digitRow)
        canvas.paste(layer.digits[hour % 10], Self.hourColumn + cellWidth, digitRow)
        canvas.paste(layer.digits[minute / 10], Self.minuteColumn, digitRow)
        canvas.paste(layer.digits[minute % 10], Self.minuteColumn + cellWidth, digitRow)
        if !layer.metrics.isEmpty {
            for field in Self.readings {
                let digits = field.example.utf8
                var x = field.center - digits.count * layer.metrics[0].width / 2
                for digit in digits {
                    let cell = layer.metrics[Int(digit - 48)]
                    canvas.paste(cell, x, Self.readingRow)
                    x += cell.width
                }
            }
        }
        return canvas.scaled(Self.scale)
    }

    static let readingRow = 105
    static let readings: [(center: Int, source: UInt8, places: UInt8, example: String)] = [
        (19, 0x21, 5, "12864"), (46, 0x22, 3, "72"), (69, 0x41, 3, "86"),
    ]
    static let icons = [
        ["....44..", "....44..", "..444...", ".44444..", "44.44.44",
         "...44...", "..4444..", ".44..44.", "44...44."],
        [".444..444.", "4444444444", "4444444444", "4444444444",
         ".44444444.", "..444444..", "...4444...", "....44...."],
        ["44444444444.", "4.........4.", "4.........44", "4.........44",
         "4.........44", "4.........4.", "44444444444."],
    ]
}
