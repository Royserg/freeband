import Foundation
import CoreGraphics
import ImageIO

@main
struct ByteBlockArt {
    static let digits = [
        [14,17,19,21,25,17,14], [4,28,4,4,4,4,31], [14,17,1,6,8,16,31],
        [14,17,1,6,1,17,14], [2,6,10,18,31,2,2], [31,16,30,1,1,17,14],
        [14,16,16,30,17,17,14], [31,1,2,4,4,4,4], [14,17,17,14,17,17,14], [14,17,17,15,1,17,14]
    ]

    static let drum: [[Int]] = (0...Int(42 * 68 * Double.pi / 180)).map { distance in
        let angle = Double(distance) / 42
        let depth = (1 - cos(angle)) / (1 - cos(68 * Double.pi / 180))
        let dx = Int((42 * sin(angle)).rounded())
        let lift = Int((5 * depth).rounded())
        let major = Int((13 - 5 * depth).rounded())
        let minor = Int((8 - 3 * depth).rounded())
        let ink = distance == 0 ? 5 : cos(angle) > 0.65 ? 3 : cos(angle) > 0.5 ? 2 : 1
        let size = distance <= 4 ? 2 : cos(angle) >= 0.62 ? 1 : 0
        return [dx, lift, major, minor, ink, size]
    }
    static func main() throws {
        let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        if CommandLine.arguments.count > 2 {
            let clang = CommandLine.arguments.count == 4 && CommandLine.arguments[3] == "--clang"
            precondition(CommandLine.arguments.count == 3 || clang)
            try package(output, script: CommandLine.arguments[2], timer: clang ? .minutapeClang : .minutape)
            return
        }
        precondition(PixelFaceArt.columns == 84 && PixelFaceArt.rows == 120 && PixelFaceArt.scale == 4)
        func row<T: BinaryInteger>(_ values: [T]) -> String {
            "{" + values.map { String($0) }.joined(separator: ",") + "}"
        }
        print("static const uint8_t grey[] = \(row(PixelFace.greyLevels));")
        print("static const uint8_t digits[10][7] = {")
        for digit in digits { print(row(digit) + ",") }
        print("};")
        // Project the drum once on the Mac, not on each frame of the band.
        print("static const struct { uint8_t dx, lift, major, minor, ink, size; } drum[] = {")
        for tick in drum { print(row(tick) + ",") }
        print("};")
    }

    private static func package(_ output: URL, script: String, timer: TimerSetup) throws {
        let module = try Data(contentsOf: output.appendingPathComponent("\(timer.appName)-M2552B1-3.201.026.elf"))
        let iconURL = output.appendingPathComponent(timer.appName.lowercased() + ".png")
        var iconArt = PixelFaceCanvas(28, 28)
        for (x, digit) in [(3, 2), (15, 5)] {
            for (row, bits) in digits[digit].enumerated() {
                for bit in 0..<5 where bits & (16 >> bit) != 0 {
                    iconArt.fill(x + 2 * bit, 6 + 2 * row, 2, 2, 5)
                }
            }
        }
        for i in -3...3 {
            let height = i == 0 ? 5 : (i.isMultiple(of: 2) ? 3 : 2)
            iconArt.fill(13 + 3 * i, 21, 2, height, i == 0 ? 5 : 3)
        }
        var rgba = [UInt8]()
        var preview = PixelFaceCanvas(84, 120)
        rgba.reserveCapacity(112 * 112 * 4)
        for y in 0..<28 {
            let row = rgba.count
            for x in 0..<28 {
                let distance = (2*x - 27)*(2*x - 27) + (2*y - 27)*(2*y - 27)
                let inside = distance <= 28 * 28
                let level: UInt8 = inside ? max(iconArt.at(x, y), 1) : 0
                let value = PixelFace.greyLevels[Int(level)]
                for _ in 0..<4 {
                    rgba.append(value)
                    rgba.append(value)
                    rgba.append(value)
                    rgba.append(inside ? 255 : 0)
                }
                preview.set(28 + x, 46 + y, level)
            }
            for _ in 0..<3 {
                for i in row..<(row + 448) { rgba.append(rgba[i]) }
            }
        }
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let image = CGImage(width: 112, height: 112, bitsPerComponent: 8, bitsPerPixel: 32,
                                  bytesPerRow: 448, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
              let dest = CGImageDestinationCreateWithURL(iconURL as CFURL, "public.png" as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }

        try writeSetup(timer, output, script, Data(contentsOf: iconURL), module, preview)
    }

    private static func writeSetup(_ timer: TimerSetup, _ output: URL, _ script: String,
                                   _ icon: Data, _ module: Data, _ preview: PixelFaceCanvas) throws {
        let entry = "local ICON_BYTES, APP_BYTES, APP_NAME = \(icon.count), \(module.count), '\(timer.appName)'\n"
            + "local MINUTAPE_VERSION = '\(TimerSetup.minutapeVersion)'\n"
            + (try String(contentsOfFile: script, encoding: .utf8))
        func resource(_ name: String, _ bytes: Data) -> [UInt8] {
            let path = Array("lua/\(name)".utf8)
            precondition(bytes.count < 1 << 24)
            var block = [UInt8](repeating: 0, count: 20)
            block.reserveCapacity(20 + path.count + bytes.count)
            for i in 0..<3 { block[i] = UInt8(truncatingIfNeeded: bytes.count >> (8 * i)) }
            block[3] = UInt8(path.count)
            block += path
            block += bytes
            return block
        }
        let screen = PixelFaceFile.Image(preview, scale: 4)
        let setup = PixelFaceFile.Face(scene: screen, lists: [], widgets: [], resources: [
            resource("main.lua", Data(entry.utf8)), resource("fbminute.png", icon),
            resource("fbminute.elf", module)
        ])
        let data = PixelFaceFile.data(id: timer.rawValue, name: timer.title,
                                      faces: [setup], preview: screen)
        try data.write(to: output.appendingPathComponent("MinutapeSetup.face"))
    }
}
