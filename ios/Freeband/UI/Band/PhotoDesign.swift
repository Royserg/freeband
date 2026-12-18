import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct PhotoCrop: Codable, Equatable, Sendable {
    var zoom: CGFloat = 1
    var offset = CGSize.zero

    private func size(_ image: CGImage) -> CGSize {
        let scale = max(CGFloat(PixelFace.width) / CGFloat(image.width), CGFloat(PixelFace.height) / CGFloat(image.height)) * zoom
        return CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    }

    mutating func constrain(_ image: CGImage) {
        zoom = min(4, max(1, zoom))
        let size = size(image)
        let x = max(0, (size.width - CGFloat(PixelFace.width)) / 2)
        let y = max(0, (size.height - CGFloat(PixelFace.height)) / 2)
        offset.width = min(x, max(-x, offset.width))
        offset.height = min(y, max(-y, offset.height))
    }

    func pixels(_ image: CGImage) throws -> [UInt8] {
        let width = PixelFace.width, height = PixelFace.height
        let size = size(image)
        let rect = CGRect(x: (CGFloat(width) - size.width) / 2 + offset.width,
                          y: (CGFloat(height) - size.height) / 2 - offset.height,
                          width: size.width, height: size.height)
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        try pixels.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width * 4, space: PhotoDesign.space,
                                          bitmapInfo: PhotoDesign.bitmap.rawValue) else { throw CocoaError(.coderInvalidValue) }
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.draw(image, in: rect)
        }
        return pixels
    }
}

struct PhotoSettings: Codable, Equatable, Sendable {
    var crop = PhotoCrop()
    var filter = PhotoFace.Filter.original
    var layout = PhotoFace.Layout()

    var framing: PhotoSettings { PhotoSettings(crop: crop, filter: filter) }

    nonisolated func background(_ image: CGImage) async throws -> PixelFaceFile.Image {
        try Task.checkCancellation()
        let pixels = try crop.pixels(image)
        try Task.checkCancellation()
        guard let background = PhotoFace.background(pixels, filter: filter) else { throw CocoaError(.coderInvalidValue) }
        return background
    }

    nonisolated func render(_ image: CGImage) async throws -> PhotoFace {
        PhotoFace(background: try await background(image), layout: layout)
    }
}

/// A decoded, orientation-correct source. The file stores a re-encoded image, not the Photos asset or its metadata.
struct PhotoDesign: Identifiable, Sendable {
    let id: String
    let source: CGImage
    let settings: PhotoSettings
    let saved: Bool
    var title: String { String(localized: "Photo \(String(id.suffix(4)))") }

    /// The band only checks the ID. Build 9 used the local 8xx/9xx ID for the opaque version.
    static func bandID(_ local: String) -> String {
        (local.hasPrefix("8") ? "2" : "3") + local.dropFirst()
    }

    fileprivate static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    fileprivate static let bitmap = CGBitmapInfo.byteOrder32Little.union(CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue))

    static func image(_ face: PhotoFace, at date: Date) -> CGImage? {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        guard var hour = time.hour, let minute = time.minute else { return nil }
        if !MiAuth.phoneUses24Hour { hour = (hour + 11) % 12 + 1 }
        let frame = face.preview(hour: hour, minute: minute)
        var rgb = [UInt8]()
        rgb.reserveCapacity(768)
        for i in stride(from: 0, to: 1024, by: 4) {
            rgb.append(frame.palette[i + 2])
            rgb.append(frame.palette[i + 1])
            rgb.append(frame.palette[i])
        }
        guard let indexed = CGColorSpace(indexedBaseSpace: space, last: 255, colorTable: rgb),
              let provider = CGDataProvider(data: Data(frame.pixels) as CFData) else { return nil }
        return CGImage(width: frame.width, height: frame.height, bitsPerComponent: 8, bitsPerPixel: 8,
                       bytesPerRow: frame.width, space: indexed, bitmapInfo: [], provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    static func decode(_ data: Data) throws -> CGImage {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 1920]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }
}

actor PhotoLibrary {
    static let shared = PhotoLibrary()
    private struct File: Codable {
        let png: Data
        let settings: PhotoSettings
    }

    private func folder() throws -> URL {
        var url = URL.applicationSupportDirectory.appending(path: "PhotoFaces", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return url
    }

    func designs() throws -> [String] {
        let files = try FileManager.default.contentsOfDirectory(at: folder(), includingPropertiesForKeys: [.contentModificationDateKey])
        var entries: [(String, Date)] = []
        for url in files where url.pathExtension == "face" {
            let id = url.deletingPathExtension().lastPathComponent
            guard id.utf8.count == 9, id.utf8.allSatisfy({ (48...57).contains($0) }) else { continue }
            let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            entries.append((id, date ?? .distantPast))
        }
        return entries.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func create(_ data: Data) throws -> PhotoDesign {
        PhotoDesign(id: UUID().uuidString, source: try PhotoDesign.decode(data), settings: PhotoSettings(), saved: false)
    }

    func read(_ id: String) throws -> PhotoDesign {
        let data = try Data(contentsOf: folder().appending(path: id + ".face"))
        let file = try PropertyListDecoder().decode(File.self, from: data)
        let source = try PhotoDesign.decode(file.png)
        var settings = file.settings
        settings.crop.constrain(source)
        return PhotoDesign(id: id, source: source, settings: settings, saved: true)
    }

    func save(_ design: PhotoDesign, settings: PhotoSettings) throws -> String {
        let png = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        CGImageDestinationAddImage(writer, design.source, nil)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        let data = try PropertyListEncoder().encode(File(png: png as Data, settings: settings))
        let directory = try folder()
        var id: String
        repeat { id = String(Int.random(in: 800_000_000...999_999_999)) }
        while FileManager.default.fileExists(atPath: directory.appending(path: id + ".face").path)
        try data.write(to: directory.appending(path: id + ".face"), options: [.atomic, .completeFileProtection])
        return id
    }

    func remove(_ id: String) throws {
        try FileManager.default.removeItem(at: folder().appending(path: id + ".face"))
    }
}
