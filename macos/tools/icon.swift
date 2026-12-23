import AppKit

// Draws the iOS app icon on the macOS icon grid as a pixel tile: a body with stair-stepped
// corners and a grey 1-cell frame on a transparent 1024 canvas, and writes it as a PNG.
// Usage: swift icon.swift AppIcon.png out.png

let arguments = CommandLine.arguments
guard arguments.count == 3,
      let source = NSImage(contentsOfFile: arguments[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write(Data("usage: icon.swift <source.png> <out.png>\n".utf8))
    exit(2)
}

let side = 1024
// The source is drawn on the same 32-cell grid. 26-pixel cells give an 832-point body, the
// whole-pixel size next to the 824 points of the macOS grid.
let cells = 32
let cell = 26
let origin = (side - cells * cell) / 2
/// Cells cut from each end of the outermost rows, from the edge inwards.
let corner = [5, 3, 2, 1, 1]

func isBody(_ column: Int, _ row: Int) -> Bool {
    guard 0..<cells ~= column, 0..<cells ~= row else { return false }
    let fromRow = min(row, cells - 1 - row)
    return fromRow >= corner.count || min(column, cells - 1 - column) >= corner[fromRow]
}

var body: [CGRect] = []
var frame: [CGRect] = []
for row in 0..<cells {
    for column in 0..<cells where isBody(column, row) {
        let rect = CGRect(x: origin + column * cell, y: origin + row * cell, width: cell, height: cell)
        body.append(rect)
        let isEdge = (-1...1).contains { dy in (-1...1).contains { dx in !isBody(column + dx, row + dy) } }
        if isEdge { frame.append(rect) }
    }
}

guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }
context.setShouldAntialias(false)
context.interpolationQuality = .none
context.saveGState()
context.clip(to: body)
context.draw(source, in: CGRect(x: origin, y: origin, width: cells * cell, height: cells * cell))
context.restoreGState()
context.setFillColor(CGColor(srgbRed: 0.18, green: 0.18, blue: 0.18, alpha: 1))
context.fill(frame)

guard let image = context.makeImage(),
      let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { exit(1) }
do {
    try png.write(to: URL(fileURLWithPath: arguments[2]))
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
