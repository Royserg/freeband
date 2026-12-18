import Foundation

/// Format 0x10, docs/PIXEL-FACES.md §6.2. Index 255 stays white for the clock and readings.
enum PhotoPalette {
    static let greys: [UInt8] = (0...255).flatMap { (v: UInt8) in [v, v, v, 255] }

    private struct Bin {
        var count = 0
        var blue = 0
        var green = 0
        var red = 0
    }

    private struct Box {
        let range: Range<Int>
        let shift: Int
        let midpoint: Int
        let score: Int

        init(_ range: Range<Int>, keys: [Int], bins: [Bin]) {
            self.range = range
            var low = (31, 31, 31), high = (0, 0, 0), count = 0
            for i in range {
                let key = keys[i]
                let b = key & 31, g = (key >> 5) & 31, r = key >> 10
                low = (min(low.0, b), min(low.1, g), min(low.2, r))
                high = (max(high.0, b), max(high.1, g), max(high.2, r))
                count += bins[key].count
            }
            let b = high.0 - low.0, g = high.1 - low.1, r = high.2 - low.2
            let span = max(b, g, r)
            shift = span == g ? 5 : span == r ? 10 : 0
            midpoint = (span == g ? low.1 : span == r ? low.2 : low.0) + span / 2
            score = count * span * span
        }
    }

    static func colour(_ bgra: [UInt8]) -> PixelFaceFile.Image {
        let count = PixelFace.width * PixelFace.height
        var palette = [UInt8](repeating: 0, count: 1024)
        for i in 1020..<1024 { palette[i] = 255 }
        var indices = [UInt8](repeating: 0, count: count)
        var exact: [Int: UInt8] = [:]
        for i in indices.indices {
            let offset = i * 4
            let colour = Int(bgra[offset]) | Int(bgra[offset + 1]) << 8 | Int(bgra[offset + 2]) << 16
            if let index = exact[colour] {
                indices[i] = index
            } else if colour == 0xffffff {
                indices[i] = 255
            } else {
                if exact.count == 255 { break }
                let entry = exact.count * 4
                indices[i] = UInt8(exact.count)
                exact[colour] = indices[i]
                palette[entry..<(entry + 4)] = bgra[offset..<(offset + 4)]
            }
            if i == count - 1 {
                return .init(width: PixelFace.width, height: PixelFace.height, pixels: indices, palette: palette)
            }
        }

        // Split the most populated wide colour ranges first. Five bits per channel bound the histogram.
        func key(_ offset: Int) -> Int {
            Int(bgra[offset] >> 3) | Int(bgra[offset + 1] >> 3) << 5 | Int(bgra[offset + 2] >> 3) << 10
        }
        var bins = [Bin](repeating: Bin(), count: 32768)
        var keys: [Int] = []
        for offset in stride(from: 0, to: bgra.count, by: 4) {
            let k = key(offset)
            if bins[k].count == 0 { keys.append(k) }
            bins[k].count += 1
            bins[k].blue += Int(bgra[offset])
            bins[k].green += Int(bgra[offset + 1])
            bins[k].red += Int(bgra[offset + 2])
        }
        var boxes = [Box(keys.indices, keys: keys, bins: bins)]
        while boxes.count < min(255, keys.count) {
            let i = boxes.indices.max { boxes[$0].score < boxes[$1].score }!
            let box = boxes[i]
            let split = keys[box.range].partition { (($0 >> box.shift) & 31) > box.midpoint }
            boxes[i] = Box(box.range.lowerBound..<split, keys: keys, bins: bins)
            boxes.append(Box(split..<box.range.upperBound, keys: keys, bins: bins))
        }
        var lookup = [UInt8](repeating: 0, count: bins.count)
        for (i, box) in boxes.enumerated() {
            var sum = Bin()
            for k in keys[box.range] {
                lookup[k] = UInt8(i)
                sum.count += bins[k].count
                sum.blue += bins[k].blue
                sum.green += bins[k].green
                sum.red += bins[k].red
            }
            palette[i * 4] = UInt8((sum.blue + sum.count / 2) / sum.count)
            palette[i * 4 + 1] = UInt8((sum.green + sum.count / 2) / sum.count)
            palette[i * 4 + 2] = UInt8((sum.red + sum.count / 2) / sum.count)
            palette[i * 4 + 3] = 255
        }
        for i in indices.indices { indices[i] = lookup[key(i * 4)] }
        return .init(width: PixelFace.width, height: PixelFace.height, pixels: indices, palette: palette)
    }
}
