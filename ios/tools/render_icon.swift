// Renders the Monoband app icon: a pixel fitness band with a heartbeat on its
// screen, on a 32×32 cell grid. Black and white pixel art (docs/design-v4-pixel.md): no anti-aliasing.
//
// Writes three opaque 1024×1024 PNGs into an asset catalog app icon set:
//   AppIcon.png         white on black (default, the brand mark)
//   AppIcon-Dark.png    softer white on black (luminosity: dark)
//   AppIcon-Tinted.png  grey body and strap, white heartbeat, for the iOS 18 tint (luminosity: tinted)
// and, with a second argument, a 192×192 copy of the default icon for the docs.
//
// Run from ios/:
//   swift tools/render_icon.swift Freeband/Resources/Assets.xcassets/AppIcon.appiconset ../docs/img/icon.png
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// `#` is the band's body, `+` the heartbeat, `=` the strap, which runs off both edges.
let art = [
    "...........==========...........",
    "...........==========...........",
    "...........==========...........",
    "...........==========...........",
    "................................",
    "............########............",
    "...........##########...........",
    "..........###......###..........",
    ".........##..........##.........",
    "........###..........###........",
    "........##............##........",
    "........##....++......##........",
    "........##....++......##........",
    "........##...+++......##........",
    "........##...++++.....##........",
    "........##...++.+..++.##........",
    "........##.+++..+..++.##........",
    "........##.+++..++++..##........",
    "........##......++++..##........",
    "........##.......++...##........",
    "........##.......++...##........",
    "........##............##........",
    "........###..........###........",
    ".........##..........##.........",
    "..........###......###..........",
    "...........##########...........",
    "............########............",
    "................................",
    "...........==========...........",
    "...........==========...........",
    "...........==========...........",
    "...........==========...........",
]

func grey(_ level: UInt8) -> CGColor {
    let value = CGFloat(level) / 255
    return CGColor(srgbRed: value, green: value, blue: value, alpha: 1)
}

/// `side` must be a multiple of the grid, so every cell is a whole number of pixels.
func render(side: Int, body: UInt8, pulse: UInt8, strap: UInt8, to url: URL) {
    let cell = side / art.count
    let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.setShouldAntialias(false)
    ctx.setFillColor(grey(0))
    ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
    for (row, line) in art.enumerated() {
        for (column, mark) in line.enumerated() where mark != "." {
            ctx.setFillColor(grey(mark == "+" ? pulse : mark == "=" ? strap : body))
            // CoreGraphics is y-up.
            ctx.fill(CGRect(x: column * cell, y: side - (row + 1) * cell, width: cell, height: cell))
        }
    }

    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("cannot write \(url.path)")
    }
    CGImageDestinationAddImage(destination, ctx.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("cannot write \(url.path)") }
    print("wrote \(url.path)")
}

let arguments = CommandLine.arguments
let outDir = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : ".", isDirectory: true)
render(side: 1024, body: 0xFF, pulse: 0xFF, strap: 0x8A, to: outDir.appendingPathComponent("AppIcon.png"))
render(side: 1024, body: 0xDA, pulse: 0xDA, strap: 0x70, to: outDir.appendingPathComponent("AppIcon-Dark.png"))
render(side: 1024, body: 0xB8, pulse: 0xFF, strap: 0x60, to: outDir.appendingPathComponent("AppIcon-Tinted.png"))
if arguments.count > 2 {
    render(side: 192, body: 0xFF, pulse: 0xFF, strap: 0x8A, to: URL(fileURLWithPath: arguments[2]))
}
