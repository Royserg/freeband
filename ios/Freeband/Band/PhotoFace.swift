import Foundation

/// Native photos and number widgets, docs/PIXEL-FACES.md §6.2. Pixels are opaque sRGB BGRA.
struct PhotoFace: Sendable {
    enum Filter: String, CaseIterable, Codable, Sendable { case original, grayscale, pixel }

    private static let scale = 3
    private static let clockDigits = PixelFaceArt.of(.plus).normal.digits.map {
        PixelFaceFile.Image($0, scale: scale, palette: PixelFaceFile.Image.transparent)
    }
    private static let readingDigits = PixelFaceArt.of(.plus).normal.metrics.map {
        PixelFaceFile.Image($0, scale: scale, palette: PixelFaceFile.Image.transparent)
    }
    private let face: PixelFaceFile.Face
    private let samples: [String]

    static func background(_ pixels: [UInt8], filter: Filter) -> PixelFaceFile.Image? {
        guard pixels.count == PixelFace.width * PixelFace.height * 4 else { return nil }
        if filter == .original { return PhotoPalette.colour(pixels) }
        let greys = grayscale(pixels, pixelArt: filter == .pixel)
        return .init(width: PixelFace.width, height: PixelFace.height, pixels: greys, palette: PhotoPalette.greys)
    }

    init(background: PixelFaceFile.Image, layout: Layout) {
        var scene = background.pixels
        var lists: [[PixelFaceFile.Image]] = []
        if layout.centers[.clock] != nil { lists.append(Self.clockDigits) }
        if layout.hasReadings { lists.append(Self.readingDigits) }
        var widgets: [PixelFaceFile.Widget] = []
        var samples: [String] = []
        if let point = layout.centers[.clock] {
            var colon = PixelFaceCanvas(4, 20)
            colon.fill(0, 4, 4, 4, 5)
            colon.fill(0, 12, 4, 4, 5)
            Self.paint(.init(colon, scale: Self.scale), x: point.x - 6, y: point.y - 30, on: &scene)
            widgets += PixelFaceFile.Widget.clock(x: point.x - 108, minuteX: point.x + 12, y: point.y - 30)
        }
        for (i, item) in [Item.steps, .heart, .battery].enumerated() {
            guard let point = layout.centers[item] else { continue }
            let field = PixelFaceArt.readings[i]
            let rows = PixelFaceArt.icons[i]
            var icon = PixelFaceCanvas(rows[0].count, rows.count)
            icon.stamp(rows, 0, 0)
            Self.paint(.init(icon, scale: Self.scale), x: point.x - icon.width * Self.scale / 2,
                       y: point.y - 30 + (9 - icon.height) / 2 * Self.scale, on: &scene)
            widgets.append(.reading(field.source, places: field.places, list: lists.count - 1, center: point.x, y: point.y))
            samples.append(field.example)
        }
        self.samples = samples
        face = PixelFaceFile.Face(scene: .init(width: background.width, height: background.height,
                                               pixels: scene, palette: background.palette), lists: lists, widgets: widgets)
    }

    func preview(hour: Int, minute: Int) -> PixelFaceFile.Image {
        var pixels = face.scene.pixels
        var sample = samples.makeIterator()
        for widget in face.widgets {
            let digits = face.lists[widget.list]
            if widget.centered {
                let value = sample.next()!.utf8
                var x = widget.x - value.count * digits[0].width / 2
                for byte in value {
                    let digit = digits[Int(byte - 48)]
                    Self.paint(digit, x: x, y: widget.y, on: &pixels)
                    x += digit.width
                }
            } else {
                let value = widget.source == 0x1108 ? (hour % 24 + 24) % 24 : (minute % 60 + 60) % 60
                Self.paint(digits[value / 10], x: widget.x, y: widget.y, on: &pixels)
                Self.paint(digits[value % 10], x: widget.x + digits[0].width, y: widget.y, on: &pixels)
            }
        }
        return .init(width: face.scene.width, height: face.scene.height, pixels: pixels, palette: face.scene.palette)
    }

    func install(id: String, title: String) -> WatchFaceInstall {
        let image = preview(hour: PixelFaceArt.previewHour, minute: PixelFaceArt.previewMinute)
        let package = PixelFaceFile.data(id: id, name: title, faces: [face], preview: image)
        return WatchFaceInstall(id: id, title: title, package: package)
    }

    private static func paint(_ image: PixelFaceFile.Image, x: Int, y: Int, on pixels: inout [UInt8]) {
        for row in 0..<image.height {
            let offset = (row + y) * PixelFace.width + x
            for column in 0..<image.width where image.pixels[row * image.width + column] != 0 {
                pixels[offset + column] = 255
            }
        }
    }

    private static func grayscale(_ source: [UInt8], pixelArt: Bool) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: source.count / 4)
        let width = PixelFace.width
        for index in pixels.indices {
            let i = index * 4
            let luminance = 29 * Int(source[i]) + 150 * Int(source[i + 1]) + 77 * Int(source[i + 2])
            pixels[index] = UInt8((luminance + 128) >> 8)
        }
        guard pixelArt else { return pixels }
        let scale = PixelFaceArt.scale
        let levels = PixelFace.greyLevels
        for y in stride(from: 0, to: PixelFace.height, by: scale) {
            for x in stride(from: 0, to: width, by: scale) {
                var total = 0
                for dy in 0..<scale {
                    for dx in 0..<scale { total += Int(pixels[(y + dy) * width + x + dx]) }
                }
                let average = total / (scale * scale)
                var high = 1
                while Int(levels[high]) < average { high += 1 }
                let low = Int(levels[high - 1])
                let amount = (average - low) * 16 / (Int(levels[high]) - low)
                let grey = PixelFaceCanvas.dithered(x / scale, y / scale, amount) ? levels[high] : levels[high - 1]
                for dy in 0..<scale {
                    for dx in 0..<scale { pixels[(y + dy) * width + x + dx] = grey }
                }
            }
        }
        return pixels
    }
}
