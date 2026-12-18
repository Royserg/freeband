import AppKit
import SwiftUI

// Freeband's design tokens on the Mac. The values come from design/tokens.json through
// ios/Freeband/UI/Design/Tokens.generated.swift; this file maps them to AppKit and SwiftUI.

extension NSColor {
    /// A token colour that follows dark mode and Increase Contrast.
    convenience init(token: FBTokenTable.ColorEntry) {
        self.init(name: nil) { appearance in
            let hex: UInt32
            switch appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]) {
            case .darkAqua: hex = token.dark
            case .accessibilityHighContrastAqua: hex = token.lightContrast
            case .accessibilityHighContrastDarkAqua: hex = token.darkContrast
            default: hex = token.light
            }
            return NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                           blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
    }
}

enum MacColor {
    private typealias T = FBTokenTable.Colors

    static let canvas = Color(nsColor: NSColor(token: T.canvas))
    static let surface = Color(nsColor: NSColor(token: T.surface))
    static let raised = Color(nsColor: NSColor(token: T.raised))
    static let hairline = Color(nsColor: NSColor(token: T.hairline))
    static let hairlineStrong = Color(nsColor: NSColor(token: T.hairlineStrong))
    static let textPrimary = Color(nsColor: NSColor(token: T.textPrimary))
    static let textBody = Color(nsColor: NSColor(token: T.textBody))
    static let textSecondary = Color(nsColor: NSColor(token: T.textSecondary))
    static let textTertiary = Color(nsColor: NSColor(token: T.textTertiary))
    static let action = Color(nsColor: NSColor(token: T.action))
    static let actionPressed = Color(nsColor: NSColor(token: T.actionPressed))
    static let onAction = Color(nsColor: NSColor(token: T.onAction))
    static let destructive = Color(nsColor: NSColor(token: T.destructive))
    static let good = Color(nsColor: NSColor(token: T.good))
    static let fair = Color(nsColor: NSColor(token: T.fair))
    static let low = Color(nsColor: NSColor(token: T.low))
    static let activity = Color(nsColor: NSColor(token: T.activity))
    static let heart = Color(nsColor: NSColor(token: T.heart))
}

typealias MacType = FBTokenTable.TypeScale
typealias MacSpace = FBTokenTable.Space

extension Font {
    /// Open Sauce Sans in the token's size and weight; the system font when the bundle has no fonts.
    static func fb(_ entry: FBTokenTable.TypeEntry) -> Font {
        let name = entry.weight >= 600 ? FBTokenTable.FontName.semibold
            : entry.weight >= 500 ? FBTokenTable.FontName.medium : FBTokenTable.FontName.regular
        let font = Font.custom(name, size: entry.size)
        return entry.isFigure ? font.monospacedDigit() : font
    }
}

extension MacVerdict.Tone {
    var color: Color {
        switch self {
        case .good: return MacColor.good
        case .info: return MacColor.activity
        case .warning: return MacColor.fair
        case .error: return MacColor.low
        }
    }

    var systemImage: String {
        switch self {
        case .good: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    /// Spoken before the text, since the colour and the symbol are not read.
    var spoken: String {
        switch self {
        case .good: return "Done"
        case .info: return "Note"
        case .warning: return "Warning"
        case .error: return "Error"
        }
    }
}

// MARK: - Buttons

struct MacButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }

    var kind = Kind.secondary

    func makeBody(configuration: Configuration) -> some View {
        Face(kind: kind, configuration: configuration)
    }

    private struct Face: View {
        let kind: Kind
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
            configuration.label
                .font(.fb(MacType.button))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .foregroundStyle(foreground)
                .background(background, in: shape)
                .overlay(shape.strokeBorder(border, lineWidth: 1))
                .contentShape(shape)
                .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
        }

        private var foreground: Color {
            guard isEnabled else { return MacColor.textTertiary }
            switch kind {
            case .primary: return MacColor.onAction
            case .secondary: return MacColor.textPrimary
            case .destructive: return MacColor.destructive
            }
        }

        private var background: Color {
            switch kind {
            case .primary:
                guard isEnabled else { return MacColor.hairline }
                return configuration.isPressed ? MacColor.actionPressed : MacColor.action
            case .secondary, .destructive:
                return configuration.isPressed ? MacColor.hairline : MacColor.raised
            }
        }

        private var border: Color {
            kind == .primary ? .clear : MacColor.hairlineStrong
        }
    }
}

extension ButtonStyle where Self == MacButtonStyle {
    static var macPrimary: MacButtonStyle { MacButtonStyle(kind: .primary) }
    static var macSecondary: MacButtonStyle { MacButtonStyle(kind: .secondary) }
    static var macDestructive: MacButtonStyle { MacButtonStyle(kind: .destructive) }
}

// MARK: - Parts

/// A titled surface. `note` says in one line what the card is for.
struct MacCard<Content: View>: View {
    let title: String
    let systemImage: String
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FBTokenTable.Radius.card, style: .continuous)
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Label(title, systemImage: systemImage)
                    .font(.fb(MacType.headline))
                    .foregroundStyle(MacColor.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                if let note {
                    Text(note)
                        .font(.fb(MacType.subhead))
                        .foregroundStyle(MacColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(MacColor.surface, in: shape)
        .overlay(shape.strokeBorder(MacColor.hairline, lineWidth: 1))
    }
}

/// One value with its name and unit. Without a value it shows a dash: nothing is made up.
struct MacFigure: View {
    let title: String
    let value: String?
    var unit = ""
    var tint = MacColor.textPrimary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.fb(MacType.caption))
                .foregroundStyle(MacColor.textSecondary)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "–")
                    .font(.fb(MacType.figureL))
                    .foregroundStyle(value == nil ? MacColor.textTertiary : tint)
                if value != nil, !unit.isEmpty {
                    Text(unit)
                        .font(.fb(MacType.subhead))
                        .foregroundStyle(MacColor.textSecondary)
                }
            }
        }
        .frame(minWidth: 96, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { unit.isEmpty ? $0 : "\($0) \(unit)" } ?? "No value")
    }
}

/// A message with a tone: the symbol and the title carry the meaning, not the colour alone.
struct MacBanner<Actions: View>: View {
    let tone: MacVerdict.Tone
    var title: String?
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FBTokenTable.Radius.control, style: .continuous)
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: tone.systemImage)
                .foregroundStyle(tone.color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    if let title {
                        Text(title)
                            .font(.fb(MacType.button))
                            .foregroundStyle(MacColor.textPrimary)
                    }
                    Text(text)
                        .font(.fb(MacType.subhead))
                        .foregroundStyle(MacColor.textBody)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(tone.spoken): \(title.map { "\($0). " } ?? "")\(text)")
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(tone.color.opacity(0.10), in: shape)
        .overlay(shape.strokeBorder(tone.color.opacity(0.45), lineWidth: 1))
    }
}

extension MacBanner where Actions == EmptyView {
    init(tone: MacVerdict.Tone, title: String? = nil, text: String) {
        self.init(tone: tone, title: title, text: text) { EmptyView() }
    }

    init(_ verdict: MacVerdict) {
        self.init(tone: verdict.tone, title: verdict.title, text: verdict.detail)
    }
}

/// A short state with a dot: "Not connected", "Logged in".
struct MacChip: View {
    let text: String
    var tone: MacVerdict.Tone?
    var busy = false

    var body: some View {
        HStack(spacing: 6) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Circle()
                    .fill(tone?.color ?? MacColor.textTertiary)
                    .frame(width: FBTokenTable.Size.statusGlyph, height: FBTokenTable.Size.statusGlyph)
            }
            Text(text)
                .font(.fb(MacType.subhead))
                .foregroundStyle(MacColor.textBody)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 28)
        .background(MacColor.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(MacColor.hairlineStrong, lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(text)")
    }
}

/// Body text of a card.
struct MacText: View {
    let text: String
    var secondary = false

    init(_ text: String, secondary: Bool = false) {
        self.text = text
        self.secondary = secondary
    }

    var body: some View {
        Text(text)
            .font(.fb(MacType.subhead))
            .foregroundStyle(secondary ? MacColor.textSecondary : MacColor.textBody)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Cards side by side while the pane is wide enough, else one under the other.
struct MacColumns<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: MacSpace.s) { content }
                .frame(idealWidth: 760)
            VStack(spacing: MacSpace.s) { content }
        }
    }
}
