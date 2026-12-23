import SwiftUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// The pixel kit: the parts of the black-and-white pixel style that the iPhone and the Mac
// share. Colours and fonts come from design/tokens.json (docs/design-v4-pixel.md).

extension Color {
    /// A token colour that follows light, dark and Increase Contrast on both platforms.
    static func pixel(_ entry: FBTokenTable.ColorEntry) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let high = traits.accessibilityContrast == .high
            return UIColor(pixelHex: dark ? (high ? entry.darkContrast : entry.dark) : (high ? entry.lightContrast : entry.light))
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex: UInt32
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: hex = entry.dark
            case .accessibilityHighContrastAqua: hex = entry.lightContrast
            case .accessibilityHighContrastDarkAqua: hex = entry.darkContrast
            default: hex = entry.light
            }
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        })
        #endif
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(pixelHex hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
#endif

/// The kit's colour roles.
enum PixelColor {
    private typealias T = FBTokenTable.Colors

    static let ink = Color.pixel(T.textPrimary)
    static let body = Color.pixel(T.textBody)
    static let dim = Color.pixel(T.textSecondary)
    static let ghost = Color.pixel(T.textTertiary)
    static let paper = Color.pixel(T.canvas)
    static let surface = Color.pixel(T.surface)
    static let raised = Color.pixel(T.raised)
    /// Pixel frames.
    static let line = Color.pixel(T.hairlineStrong)
    /// Dividers and tracks.
    static let faint = Color.pixel(T.hairline)
    static let action = Color.pixel(T.action)
    static let actionPressed = Color.pixel(T.actionPressed)
    static let onInk = Color.pixel(T.onAction)
}

enum PixelFont {
    /// Square everywhere: it stays solid and bright. Grid only for the largest figures, where
    /// its pixel gaps read as a dot-matrix display; smaller, they look grey.
    static func name(size: CGFloat) -> String {
        size >= 56 ? FBTokenTable.FontName.display : FBTokenTable.FontName.regular
    }
}

extension Font {
    static func pixel(_ size: CGFloat, relativeTo style: Font.TextStyle = .body) -> Font {
        .custom(PixelFont.name(size: size), size: size, relativeTo: style)
    }

    static func pixel(_ entry: FBTokenTable.TypeEntry) -> Font {
        let font = Font.pixel(entry.size, relativeTo: entry.relativeTo)
        return entry.isFigure ? font.monospacedDigit() : font
    }
}
