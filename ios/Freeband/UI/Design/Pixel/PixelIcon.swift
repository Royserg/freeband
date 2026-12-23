import SwiftUI

/// A pixel icon that takes the foreground style. Sizes 12, 16, 24, 32 and 48 keep the pixels even.
/// Icons are decorative; give the control around them an accessibility label.
struct PixelIcon: View {
    let symbol: PixelSymbol
    let size: CGFloat

    init(_ symbol: PixelSymbol, size: CGFloat = 16) {
        self.symbol = symbol
        self.size = size
    }

    var body: some View {
        symbol.image(size: size)
            .resizable()
            .frame(width: size, height: size)
    }
}

extension PixelSymbol {
    /// A template image of `size` points, for `Text` interpolation, `Label` and menus.
    func image(size: CGFloat = 16) -> Image {
        Image(decorative: PixelSymbol.bitmaps[self]!, scale: 24 / size)
            .renderingMode(.template)
            .interpolation(.none)
    }

    private static let bitmaps: [PixelSymbol: CGImage] = Dictionary(uniqueKeysWithValues: allCases.map { symbol in
        let context = CGContext(data: nil, width: 24, height: 24, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        for (y, row) in symbol.rows.enumerated() where row != 0 {
            for x in 0..<24 where row & (1 << UInt32(x)) != 0 {
                context.fill(CGRect(x: x, y: 23 - y, width: 1, height: 1))
            }
        }
        return (symbol, context.makeImage()!)
    })
}
