import Foundation

enum BandCatalog: Hashable {
    case watchFaces, nativeApps
}

enum TimerSetup: String, CaseIterable {
    case minutape = "733648029"
    case minutapeClang = "733648030"

    static let minutapeVersion = "1.1"

    var appName: String { "Minutape" }
    var title: String { appName + " Installer" }

    static func bundled(_ data: Data) -> WatchFaceInstall? {
        guard data.count > 0x100, data.starts(with: [0x5A, 0xA5, 0x34, 0x12]),
              let setup = allCases.first(where: { data[40..<50].elementsEqual(($0.rawValue + "\0").utf8) }),
              data[104...].starts(with: (setup.title + "\0").utf8) else { return nil }
        return WatchFaceInstall(id: setup.rawValue, title: setup.title, package: data)
    }
}

struct WatchFaceInstall: Equatable, Sendable {
    let id: String
    let title: String
    let package: Data

    var setup: TimerSetup? { TimerSetup(rawValue: id) }
    var isSetup: Bool { setup != nil }

    var builtIn: PixelFace? { PixelFace.allCases.first { $0.id == id } }
}

/// The pixel-art watch faces Freeband builds for a Band 10 Pro (336 × 480), as the band's native
/// watch-face file. Format, sources and limits: docs/PIXEL-FACES.md. No I/O.
enum PixelFace: String, CaseIterable, Identifiable, Sendable {
    case plus
    case moonrise

    static let width = 336
    static let height = 480

    /// The watch-face ID in the file, and what the band lists and installs the face under.
    var id: String {
        switch self {
        case .moonrise: "733648001"
        case .plus: "733648005"
        }
    }

    var title: String {
        switch self {
        case .moonrise: "Moonrise"
        case .plus: "Moonrise Plus"
        }
    }

    var install: WatchFaceInstall { WatchFaceInstall(id: id, title: title, package: package()) }

    /// The file to upload as a watch face (upload type 16).
    func package() -> Data {
        let art = PixelFaceArt.of(self)
        let faces = [art.normal, art.alwaysOn].map { PixelFaceFile.Face.clock(art, $0) }
        let preview = PixelFaceFile.Image(
            width: Self.width, height: Self.height,
            pixels: normalPixels(hour: PixelFaceArt.previewHour, minute: PixelFaceArt.previewMinute))
        return PixelFaceFile.data(id: id, name: title, faces: faces, preview: preview)
    }

    /// The face as the band draws it at a time: 336 × 480 bytes, row by row from the top-left,
    /// 0 black to 255 white. The band's rounded corners and its notification dot are not drawn.
    func preview(hour: Int, minute: Int) -> Data {
        Self.greys(normalPixels(hour: hour, minute: minute))
    }

    private func normalPixels(hour: Int, minute: Int) -> [UInt8] {
        let art = PixelFaceArt.of(self)
        return art.screen(art.normal, hour: hour, minute: minute)
    }

    /// The always-on face of the same file, in the same form as `preview(hour:minute:)`.
    func alwaysOnPreview(hour: Int, minute: Int) -> Data {
        let art = PixelFaceArt.of(self)
        return Self.greys(art.screen(art.alwaysOn, hour: hour, minute: minute))
    }

    /// The six greys of the faces, darkest first. The band shows a grey below 24 as black.
    static let greyLevels: [UInt8] = [0, 56, 96, 144, 200, 255]

    private static func greys(_ levels: [UInt8]) -> Data {
        Data(levels.map { greyLevels[Int($0)] })
    }
}

/// Writer of the watch-face file: docs/PIXEL-FACES.md section 2, with the choices of section 4.
enum PixelFaceFile {
    /// Pixel bytes index a BGRA palette, padded to 256 entries on disk.
    struct Image {
        let width: Int
        let height: Int
        let pixels: [UInt8]
        let palette: [UInt8]

        static let opaque = PixelFace.greyLevels.flatMap { [$0, $0, $0, UInt8(255)] }
        static let transparent = PixelFace.greyLevels.flatMap { [$0, $0, $0, $0 == 0 ? UInt8(0) : UInt8(255)] }

        init(width: Int, height: Int, pixels: [UInt8], palette: [UInt8] = Image.opaque) {
            precondition(pixels.count == width * height)
            self.width = width
            self.height = height
            self.pixels = pixels
            self.palette = palette
        }

        init(_ canvas: PixelFaceCanvas, scale: Int, palette: [UInt8] = Image.opaque) {
            self.init(width: canvas.width * scale, height: canvas.height * scale, pixels: canvas.scaled(scale), palette: palette)
        }
    }

    struct Widget {
        let x: Int
        let y: Int
        let source: UInt16
        let places: UInt8
        let list: Int
        let centered: Bool

        static func clock(x: Int, minuteX: Int, y: Int) -> [Widget] {
            [Widget(x: x, y: y, source: 0x1108, places: 2, list: 0, centered: false),
             Widget(x: minuteX, y: y, source: 0x1110, places: 2, list: 0, centered: false)]
        }

        static func reading(_ source: UInt8, places: UInt8, list: Int, center: Int, y: Int) -> Widget {
            Widget(x: center, y: y, source: UInt16(source) << 8 | 8, places: places, list: list, centered: true)
        }
    }

    struct Face {
        let scene: Image
        let lists: [[Image]]
        let widgets: [Widget]
        var resources: [[UInt8]] = []
        var widgetCount: Int { widgets.count }
        var elementCount: Int { 1 + widgetCount + (resources.isEmpty ? 0 : 1) }
        var definitionsSize: Int { (elementCount + 1 + lists.count + resources.count + widgetCount) * definitionSize }
        var propertiesSize: Int { elementCount * elementSize + widgetCount * numberWidgetSize }

        static func clock(_ art: PixelFaceArt, _ layer: PixelFaceArt.Layer) -> Face {
            let scale = PixelFaceArt.scale
            var lists = [layer.digits]
            if !layer.metrics.isEmpty { lists.append(layer.metrics) }
            var widgets = Widget.clock(x: PixelFaceArt.hourColumn * scale,
                                       minuteX: PixelFaceArt.minuteColumn * scale, y: art.digitRow * scale)
            if !layer.metrics.isEmpty {
                for reading in PixelFaceArt.readings {
                    widgets.append(.reading(reading.source, places: reading.places, list: 1,
                                            center: reading.center * scale, y: PixelFaceArt.readingRow * scale))
                }
            }
            return Face(scene: Image(layer.scene, scale: scale),
                        lists: lists.map { cells in cells.map { Image($0, scale: scale) } },
                        widgets: widgets)
        }
    }

    private static let mainHeaderSize = 0xA8
    private static let faceHeaderSize = 0x58
    private static let definitionSize = 16
    private static let elementSize = 16
    private static let numberWidgetSize = 20

    private enum Kind: UInt8 {
        case element = 0
        case image = 2
        case imageList = 3
        case resource = 5
        case widget = 7
    }

    static func data(id: String, name: String, faces: [Face], preview: Image) -> Data {
        precondition(id.utf8.count == 9 && id.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 })
        precondition(name.utf8.count <= 60)
        precondition(faces.count == 1 || faces.count == 2)

        let previewBlock = imageBlock(preview)
        let sceneBlocks = faces.map { imageBlock($0.scene) }
        let digitBlocks = faces.map { $0.lists.map(imageListBlock) }

        // Where each part starts. The preview block follows the first face's properties.
        var tablesStart: [Int] = []
        var sceneStart: [Int] = []
        var digitsStart: [Int] = []
        var previewStart = 0
        var offset = mainHeaderSize + faces.count * faceHeaderSize
        for index in faces.indices {
            tablesStart.append(offset)
            offset += faces[index].definitionsSize + faces[index].propertiesSize
            if index == 0 {
                previewStart = offset
                offset += previewBlock.count
            }
            sceneStart.append(offset)
            offset += sceneBlocks[index].count
            digitsStart.append(offset)
            for block in digitBlocks[index] { offset += block.count }
            for block in faces[index].resources { offset += block.count }
        }

        var out = [UInt8]()
        out.reserveCapacity(offset)

        // Main header.
        out += [0x5A, 0xA5, 0x34, 0x12]
        out += zeros(0x10 - out.count)
        out += le32(0x800)
        out += zeros(0x1C - out.count)
        out += le16(faces.count)
        out += le16(faces.count > 1 ? faces.count + 2 : 1)
        out += le32(previewStart)
        out += zeros(0x28 - out.count)
        out += Array(id.utf8)
        out += zeros(0x68 - out.count)
        out += Array(name.utf8)
        out += zeros(mainHeaderSize - out.count)

        // Face headers: ten (count, offset) pairs. An empty table gets the offset where it would start.
        for index in faces.indices {
            var table = tablesStart[index]
            out += le32(0)
            out += le32(index == 0 ? previewStart : 0)
            let face = faces[index]
            for count in [face.elementCount, 0, 1, face.lists.count, 0, face.resources.count, 0, face.widgetCount, 0, 0] {
                out += le32(count) + le32(table)
                table += count * definitionSize
            }
        }

        for (index, face) in faces.enumerated() {
            precondition(out.count == tablesStart[index])
            let properties = tablesStart[index] + face.definitionsSize
            let widgets = properties + face.elementCount * elementSize

            for element in 0..<face.elementCount {
                out += definition(element, .element, at: properties + element * elementSize, length: elementSize)
            }
            out += definition(0, .image, at: sceneStart[index], length: sceneBlocks[index].count)
            var start = digitsStart[index]
            for (list, block) in digitBlocks[index].enumerated() {
                out += definition(list, .imageList, at: start, length: block.count)
                start += block.count
            }
            for (i, block) in face.resources.enumerated() {
                out += definition(i, .resource, at: start, length: block.count)
                start += block.count
            }
            for widget in 0..<face.widgetCount {
                out += definition(widget, .widget, at: widgets + widget * numberWidgetSize, length: numberWidgetSize)
            }

            // Element properties, in drawing order.
            out += element(.image, 0, x: 0, y: 0)
            if !face.resources.isEmpty { out += element(.resource, 0, x: 0, y: 0) }
            for (i, widget) in face.widgets.enumerated() {
                out += element(.widget, i, x: widget.x, y: widget.y)
            }
            for widget in face.widgets {
                precondition(face.lists.indices.contains(widget.list))
                out += le16(Int(widget.source)) + [widget.places, widget.centered ? 0x12 : 0x15] + zeros(4)
                out += le24(widget.list) + [Kind.imageList.rawValue] + zeros(8)
            }

            if index == 0 {
                precondition(out.count == previewStart)
                out += previewBlock
            }
            precondition(out.count == sceneStart[index])
            out += sceneBlocks[index]
            precondition(out.count == digitsStart[index])
            for block in digitBlocks[index] { out += block }
            for block in face.resources { out += block }
        }
        precondition(out.count == offset)
        return Data(out)
    }

    private static func definition(_ index: Int, _ kind: Kind, at offset: Int, length: Int) -> [UInt8] {
        le16(index) + [0, kind.rawValue, 0, 0, 0, 0] + le32(offset) + le32(length)
    }

    private static func element(_ kind: Kind, _ index: Int, x: Int, y: Int) -> [UInt8] {
        le24(index) + [kind.rawValue] + le16(x) + le16(y) + zeros(8)
    }

    // MARK: Images

    private static let paletteFormat: UInt8 = 0x10
    private static let compressed: UInt8 = 4

    private static func imageBlock(_ image: Image) -> [UInt8] {
        let payload = compressedPayload(image)
        return [paletteFormat, compressed, 0, 0] + le16(image.width) + le16(image.height)
            + le32(payload.count) + payload
    }

    private static func imageListBlock(_ images: [Image]) -> [UInt8] {
        let first = images[0]
        precondition(images.count <= 255 && images.allSatisfy { $0.width == first.width && $0.height == first.height })
        let payloads = images.map(compressedPayload)
        let total = payloads.reduce(payloads.count * 4) { $0 + $1.count }
        var block = [paletteFormat, UInt8(images.count), compressed, 0] + le16(first.width) + le16(first.height)
            + le32(total)
        for payload in payloads { block += le32(payload.count) }
        for payload in payloads { block += payload }
        return block
    }

    /// The palette (256 entries of blue, green, red, alpha) and the pixels, run-length coded as one stream.
    private static func compressedPayload(_ image: Image) -> [UInt8] {
        var raw = [UInt8]()
        raw.reserveCapacity(1024 + image.pixels.count)
        raw += image.palette
        raw += zeros(1024 - raw.count)
        raw += image.pixels
        return [0xE0, 0x21, 0xA5, 0x5A] + le32(raw.count << 4 | 1) + runLength(raw)
    }

    /// A control byte below 0x80 repeats the next byte that many times; 0x80 + n copies the next n bytes.
    static func runLength(_ raw: [UInt8]) -> [UInt8] {
        let longest = 127
        var out = [UInt8]()
        out.reserveCapacity(raw.count / 4)
        var literalStart = 0
        var index = 0

        func flushLiteral(upTo end: Int, into out: inout [UInt8]) {
            var start = literalStart
            while start < end {
                let count = min(longest, end - start)
                out.append(0x80 | UInt8(count))
                out.append(contentsOf: raw[start..<start + count])
                start += count
            }
        }

        while index < raw.count {
            let value = raw[index]
            var run = 1
            while run < longest, index + run < raw.count, raw[index + run] == value { run += 1 }
            if run >= 3 {
                flushLiteral(upTo: index, into: &out)
                out.append(UInt8(run))
                out.append(value)
                index += run
                literalStart = index
            } else {
                index += run
            }
        }
        flushLiteral(upTo: raw.count, into: &out)
        return out
    }

    // MARK: Bytes

    private static func zeros(_ count: Int) -> [UInt8] { [UInt8](repeating: 0, count: count) }
    private static func le16(_ value: Int) -> [UInt8] { [UInt8(value & 0xFF), UInt8(value >> 8 & 0xFF)] }
    private static func le24(_ value: Int) -> [UInt8] { le16(value) + [UInt8(value >> 16 & 0xFF)] }
    private static func le32(_ value: Int) -> [UInt8] { le16(value) + le16(value >> 16) }
}
