// Harness of the pixel faces (docs/PIXEL-FACES.md). It writes what the code produced; it expects nothing.
// faces_ref.py reads the files with its own parser and holds the expectations.
//
//   faces <folder>   writes <case>.bin, <case>-HHMM.gray and <case>-aod-HHMM.gray, and prints a report
import CryptoKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: faces <folder>\n".utf8))
    exit(2)
}
let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let times = [(0, 0), (10, 9), (12, 34), (23, 59), (7, 5), (18, 46)]

func hex(_ bytes: some Sequence<UInt8>) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

func write(_ data: Data, _ name: String) {
    do {
        try data.write(to: folder.appendingPathComponent(name))
    } catch {
        FileHandle.standardError.write(Data("cannot write \(name): \(error)\n".utf8))
        exit(1)
    }
}

for face in PixelFace.allCases {
    let started = Date()
    let package = face.package()
    let milliseconds = Int(Date().timeIntervalSince(started) * 1000)
    write(package, "\(face.rawValue).bin")
    print("face \(face.rawValue) id \(face.id) title \(hex(face.title.utf8)) size \(package.count) md5 \(hex(Insecure.MD5.hash(data: package))) ms \(milliseconds)")
    for (hour, minute) in times {
        let name = String(format: "%02d%02d", hour, minute)
        write(face.preview(hour: hour, minute: minute), "\(face.rawValue)-\(name).gray")
        write(face.alwaysOnPreview(hour: hour, minute: minute), "\(face.rawValue)-aod-\(name).gray")
    }
    // A time outside the clock wraps around; the same call twice gives the same bytes.
    print("wrap \(face.rawValue) \(face.preview(hour: 24, minute: 60) == face.preview(hour: 0, minute: 0)) \(face.preview(hour: -1, minute: -1) == face.preview(hour: 23, minute: 59))")
    print("stable \(face.rawValue) \(face.package() == package)")
}
print("ids \(Set(PixelFace.allCases.map(\.id)).count) of \(PixelFace.allCases.count)")

var pixels: [UInt8] = []
pixels.reserveCapacity(336 * 480 * 4)
for y in 0..<480 {
    for x in 0..<336 {
        pixels += [UInt8(x % 256), UInt8(y % 256), x < 128 ? 0 : 255, 255]
    }
}
func layout(_ positions: [(PhotoFace.Item, Int, Int)]) -> PhotoFace.Layout {
    var result = PhotoFace.Layout()
    for (item, x, y) in positions { result.set(item, at: .init(x: x, y: y)) }
    let data = try! PropertyListEncoder().encode(result)
    let decoded = try! PropertyListDecoder().decode(PhotoFace.Layout.self, from: data)
    precondition(decoded == result)
    return decoded
}

let legacy = try! PropertyListEncoder().encode(["clock": "middle", "steps": "middle", "heart": "middle", "battery": "middle"])
let stack = try! PropertyListDecoder().decode(PhotoFace.Layout.self, from: legacy)
var moved = layout([(.clock, 135, 146), (.steps, 227, 239), (.heart, 59, 319), (.battery, 282, 389)])
moved.set(.steps, at: nil)
precondition(moved.centers[.steps] == nil && moved.centers[.heart] == .init(x: 59, y: 319))
moved.set(.steps, at: .init(x: 227, y: 239))
let edge = layout([(.clock, -400, -100), (.battery, 900, 900), (.heart, 900, 900)])
precondition(edge.centers[.battery] != edge.centers[.heart])
let photos: [(String, PhotoFace.Filter, PhotoFace.Layout)] = [
    ("original", .original, .init()),
    ("grey", .grayscale, .init()),
    ("pixel", .pixel, .init()),
    ("battery", .original, layout([(.battery, 168, 388)])),
    ("clock", .original, layout([(.clock, 168, 108)])),
    ("stack", .original, stack),
    ("split", .original, moved),
    ("edge", .original, edge),
]
for (name, filter, layout) in photos {
    let background = PhotoFace.background(pixels, filter: filter)!
    let face = PhotoFace(background: background, layout: layout)
    write(face.install(id: "200000001", title: "Photo").package, "\(name).photo")
    write(Data(face.preview(hour: 23, minute: 58).pixels), "\(name).indices")
}

var noise = pixels
var seed: UInt32 = 123
for i in noise.indices where i % 4 != 3 {
    seed = seed &* 1664525 &+ 1013904223
    noise[i] = UInt8(seed >> 24)
}
let busy = PhotoFace(background: PhotoFace.background(noise, filter: .original)!, layout: moved)
write(busy.install(id: "200000002", title: "Photo").package, "noise.photo")
