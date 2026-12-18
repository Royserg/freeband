import Foundation

/// The lake and boat, drawn on the art grid from hand-written sprites and hand-placed shapes.
/// In a sprite a digit 0 to 5 is a grey level and a dot leaves what is below.
/// Every scene leaves rows 0 to 8 and the digit cells black (docs/PIXEL-FACES.md section 4).
enum PixelFaceScenes {
    private static let width = PixelFaceArt.columns
    private static let height = PixelFaceArt.rows

    private static func stars(_ canvas: inout PixelFaceCanvas, _ points: [(Int, Int, UInt8)]) {
        for (x, y, level) in points { canvas.set(x, y, level) }
    }

    /// A bright star with four dimmer points.
    private static func sparkle(_ canvas: inout PixelFaceCanvas, _ x: Int, _ y: Int) {
        canvas.stamp([".3.", "353", ".3."], x - 1, y - 1)
    }

    // MARK: Moonrise

    private static let moon: [String] = [
        "........5555555........",
        "......55555555555......",
        "....555555555555555....",
        "...55555544555555555...",
        "..5555554444555555555..",
        "..5555544444455555555..",
        ".555555444445555545555.",
        ".555555544455555444555.",
        "55555555555555554445555",
        "55555555555555555455555",
        "55544555555555555555555",
        "55444455555544555555555",
        "55444455555444455555555",
        "55544555555444445555555",
        "55555555555544455555555",
        ".555555555555555555555.",
        ".555555555555555554455.",
        "..5555555555555554445..",
        "..5554455555555555555..",
        "...55444555555555555...",
        "....555555555555555....",
        "......55555555555......",
        "........5555555........",
    ]

    private static let pine: [String] = [
        "....0....",
        "....0....",
        "...000...",
        "...000...",
        "..00000..",
        "...000...",
        "..00000..",
        ".0000000.",
        "..00000..",
        ".0000000.",
        "000000000",
        "..00000..",
        ".0000000.",
        "000000000",
        "....0....",
        "....0....",
    ]

    private static let smallPine: [String] = [
        "...0...",
        "...0...",
        "..000..",
        "..000..",
        ".00000.",
        "..000..",
        ".00000.",
        "0000000",
        ".00000.",
        "0000000",
        "...0...",
    ]

    private static let boat: [String] = [
        "....3..........",
        "...333.....5...",
        "...232.....4...",
        "..33333....2...",
        "444444444444444",
        ".3333333333333.",
        "..22222222222..",
    ]

    /// If a point inside a ridge lies under a slope that faces the light. The slope is found by going up
    /// and toward the light, so the line between a lit side and a shaded side slants down from each peak.
    private static func facesLight(_ tops: [Int], _ x: Int, _ y: Int, lightX: Int) -> Bool {
        let toLight = x <= lightX ? 1 : -1
        var column = x, row = y
        while row > tops[column], column + toLight >= 0, column + toLight < tops.count {
            column += toLight
            row -= 2
        }
        let ahead = min(max(column + toLight * 2, 0), tops.count - 1)
        let behind = min(max(column - toLight * 2, 0), tops.count - 1)
        return tops[ahead] > tops[behind]
    }

    static func moonrise(boatY: Int) -> PixelFaceCanvas {
        var canvas = PixelFaceCanvas(width, height)
        let moonX = 60, moonY = 57
        let shore = 80

        stars(&canvas, [
            (11, 10, 2), (70, 9, 3), (2, 19, 2), (82, 15, 3), (81, 31, 2), (3, 34, 4),
            (5, 43, 3), (24, 45, 2), (33, 41, 4), (41, 48, 2), (16, 51, 3), (29, 54, 2),
            (9, 56, 2), (38, 43, 2), (22, 40, 3), (81, 42, 3), (36, 57, 3),
        ])
        sparkle(&canvas, 13, 44)
        sparkle(&canvas, 30, 48)

        // The moon's glow, in rings that thin out.
        for y in 40..<shore {
            for x in 30..<width {
                let distance = (x - moonX) * (x - moonX) + (y - moonY) * (y - moonY)
                switch distance {
                case ..<(14 * 14):
                    canvas.set(x, y, 1)
                    canvas.dither(x, y, 2, 7)
                case ..<(17 * 17): canvas.dither(x, y, 1, 10)
                case ..<(21 * 21): canvas.dither(x, y, 1, 5)
                case ..<(26 * 26): canvas.dither(x, y, 1, 2)
                default: break
                }
            }
        }
        canvas.stamp(moon, moonX - 11, moonY - 11)
        // A shaded limb on the side away from the light.
        for y in -11...11 {
            for x in -11...11 where canvas.at(moonX + x, moonY + y) == 5 {
                let away = y - x
                if x * x + y * y > 49 && away > 5 { canvas.dither(moonX + x, moonY + y, 4, (away - 5) * 2) }
            }
        }

        // Two ridges, each with a lit side and a shaded side under its peaks. The near one is darker.
        let far = PixelFaceCanvas.ridge([
            (0, 67), (7, 61), (12, 64), (23, 49), (27, 53), (31, 51), (42, 62),
            (50, 67), (57, 64), (64, 68), (75, 58), (79, 61), (83, 59),
        ], width: width)
        for (x, top) in far.enumerated() {
            for y in top..<shore {
                let depth = y - top
                if facesLight(far, x, y, lightX: moonX) {
                    canvas.set(x, y, depth == 0 ? 4 : 2)
                    if depth > 0 { canvas.dither(x, y, 3, 11 - depth * 3) }
                    canvas.dither(x, y, 1, (depth - 9) * 2)
                } else {
                    canvas.set(x, y, depth == 0 ? 2 : 1)
                    canvas.dither(x, y, 0, min(8, (depth - 6) * 2))
                }
            }
        }
        let middle = PixelFaceCanvas.ridge([
            (0, 73), (9, 69), (17, 73), (27, 67), (37, 73), (47, 71), (56, 75), (66, 70), (76, 74), (83, 71),
        ], width: width)
        for (x, top) in middle.enumerated() {
            for y in top..<shore {
                if facesLight(middle, x, y, lightX: moonX) {
                    canvas.set(x, y, 1)
                    canvas.dither(x, y, 0, (y - top - 2) * 3)
                } else {
                    canvas.set(x, y, 0)
                    canvas.dither(x, y, 1, 5 - (y - top) * 2)
                }
            }
        }
        let land = PixelFaceCanvas.ridge([(0, 76), (14, 78), (40, 79), (62, 79), (72, 78), (83, 76)], width: width)
        canvas.silhouette(land, bottom: shore - 1, 0)
        canvas.stamp(pine, 1, 62)
        canvas.stamp(smallPine, 9, 68)
        canvas.stamp(smallPine, 65, 68)
        canvas.stamp(pine, 72, 62)
        canvas.stamp(smallPine, 79, 66)

        // The lake: the far ridge upside down in broken lines, then the moon's path.
        for (x, top) in far.enumerated() {
            let depth = (shore - top) * 2 / 3
            for y in shore..<shore + depth where (y - shore) % 3 != 2 {
                canvas.dither(x, y, 1, 11 - (y - shore) / 2)
            }
        }
        canvas.fill(0, shore, width, 1, 1)
        for x in stride(from: 3, to: width, by: 9) { canvas.fill(x, shore, 4, 1, 2) }
        for (y, x, length) in [
            (86, 8, 6), (89, 30, 5), (92, 18, 4), (95, 40, 6), (98, 6, 5), (100, 72, 6), (104, 34, 7),
            (106, 12, 5), (108, 74, 5), (110, 24, 6), (112, 40, 5), (114, 8, 7), (116, 30, 5),
            (118, 68, 6), (90, 71, 5), (84, 37, 4), (102, 44, 3), (93, 76, 4),
        ] {
            canvas.fill(x, y, length, 1, 1)
        }
        for (y, x, length, level) in [
            (81, 58, 5, 5), (82, 57, 7, 5), (84, 56, 9, 5), (85, 58, 5, 4), (87, 55, 11, 5), (88, 57, 6, 4),
            (90, 54, 12, 4), (91, 57, 7, 5), (93, 53, 13, 4), (94, 58, 5, 3), (96, 55, 9, 5), (97, 52, 6, 3),
            (97, 61, 6, 3), (99, 54, 12, 4), (101, 51, 8, 3), (101, 62, 5, 4), (103, 55, 10, 4),
            (105, 52, 6, 3), (105, 60, 8, 3), (107, 56, 8, 4), (109, 50, 7, 2), (109, 60, 9, 3),
            (111, 55, 9, 3), (113, 52, 6, 2), (113, 62, 6, 2), (115, 56, 8, 3), (117, 53, 12, 2),
        ] as [(Int, Int, Int, UInt8)] {
            canvas.fill(x, y, length, 1, level)
        }

        // A rowing boat with a lantern, and both on the water.
        let boatX = 15
        for y in -3...3 {
            for x in -3...3 where x * x + y * y <= 10 { canvas.dither(boatX + 11 + x, boatY + 1 + y, 1, 8) }
        }
        canvas.stamp(boat, boatX, boatY)
        canvas.fill(boatX + 2, boatY + 8, 11, 1, 1)
        canvas.fill(boatX + 4, boatY + 10, 6, 1, 1)
        canvas.set(boatX + 11, boatY + 8, 4)
        canvas.fill(boatX + 10, boatY + 10, 3, 1, 3)
        canvas.set(boatX + 11, boatY + 12, 2)
        return canvas
    }
}
