import SwiftUI

// The pixel style on the Mac. Colours, fonts and shapes come from the kit that the iPhone
// uses too (ios/Freeband/UI/Design/Pixel); this file has the parts only the Mac window needs.

typealias MacType = FBTokenTable.TypeScale
typealias MacSpace = FBTokenTable.Space

/// The window's look, chosen in the View menu.
enum MacAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    /// Set on the application, so sheets, popovers and panels follow it too.
    @MainActor func apply() {
        switch self {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }
}

extension MacVerdict.Tone {
    var icon: PixelSymbol {
        switch self {
        case .good: return .circleCheck
        case .info: return .info
        case .warning: return .triangleAlert
        case .error: return .octagonX
        }
    }

    /// Spoken before the text, since the frame and the symbol are not read.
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
    var kind = PixelButtonKind.secondary

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.pixel(MacType.button))
            .lineLimit(1)
            .modifier(PixelButtonChrome(kind: kind, isPressed: configuration.isPressed, minHeight: 34))
    }
}

extension ButtonStyle where Self == MacButtonStyle {
    static var macPrimary: MacButtonStyle { MacButtonStyle(kind: .primary) }
    static var macSecondary: MacButtonStyle { MacButtonStyle(kind: .secondary) }
    static var macDestructive: MacButtonStyle { MacButtonStyle(kind: .destructive) }
}

// MARK: - Lists

/// A row of a pixel list; the chosen one is inverted.
struct MacRowStyle: ButtonStyle {
    let selected: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? PixelColor.onInk : PixelColor.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(selected ? PixelColor.action : configuration.isPressed ? PixelColor.raised : .clear,
                        in: PixelRectangle.control)
            .contentShape(Rectangle())
    }
}

/// The up and down arrows move the choice once the list was clicked or has the keyboard focus.
private struct MacArrowSelection<ID: Hashable>: ViewModifier {
    let ids: [ID]
    let selected: ID?
    let select: (ID) -> Void

    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .simultaneousGesture(TapGesture().onEnded { focused = true })
            .onMoveCommand { direction in
                guard direction == .up || direction == .down, !ids.isEmpty else { return }
                let next = selected.flatMap { ids.firstIndex(of: $0) }
                    .map { min(max($0 + (direction == .up ? -1 : 1), 0), ids.count - 1) } ?? 0
                select(ids[next])
            }
    }
}

extension View {
    func macArrowSelection<ID: Hashable>(_ ids: [ID], selected: ID?, select: @escaping (ID) -> Void) -> some View {
        modifier(MacArrowSelection(ids: ids, selected: selected, select: select))
    }
}

// MARK: - Parts

/// A titled surface. `note` says in one line what the card is for.
struct MacCard<Content: View>: View {
    let title: String
    let icon: PixelSymbol
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    PixelIcon(icon)
                    Text(title)
                        .font(.pixel(MacType.headline))
                        .accessibilityAddTraits(.isHeader)
                }
                .foregroundStyle(PixelColor.ink)
                if let note {
                    Text(note)
                        .font(.pixel(MacType.subhead))
                        .foregroundStyle(PixelColor.dim)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            content
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .pixelFrame()
    }
}

/// One value with its name and unit. Without a value it shows a dash: nothing is made up.
struct MacFigure: View {
    let title: String
    let value: String?
    var unit = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.pixel(MacType.caption))
                .foregroundStyle(PixelColor.dim)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(value ?? "–")
                    .font(.pixel(MacType.figureL))
                    .foregroundStyle(value == nil ? PixelColor.ghost : PixelColor.ink)
                if value != nil, !unit.isEmpty {
                    Text(unit)
                        .font(.pixel(MacType.subhead))
                        .foregroundStyle(PixelColor.dim)
                }
            }
        }
        .frame(minWidth: 96, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.map { unit.isEmpty ? $0 : "\($0) \(unit)" } ?? "No value")
    }
}

/// A message with a tone: the symbol and the title carry the meaning; a warning and an error
/// also have a bright frame.
struct MacBanner<Actions: View>: View {
    let tone: MacVerdict.Tone
    var title: String?
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            PixelIcon(tone.icon)
                .foregroundStyle(PixelColor.ink)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let title {
                        Text(title)
                            .font(.pixel(MacType.button))
                            .foregroundStyle(PixelColor.ink)
                    }
                    Text(text)
                        .font(.pixel(MacType.subhead))
                        .foregroundStyle(PixelColor.body)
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
        .padding(14)
        .pixelFrame(.control, fill: PixelColor.raised,
                    line: tone == .warning || tone == .error ? PixelColor.ink : PixelColor.line)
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

/// A short state with a mark: "Not connected", "Logged in".
struct MacChip: View {
    let text: String
    var tone: MacVerdict.Tone?
    var busy = false

    var body: some View {
        HStack(spacing: 8) {
            if busy {
                PixelSpinner(size: 12)
            } else if let tone {
                PixelIcon(tone.icon, size: 12)
            } else {
                Rectangle()
                    .strokeBorder(PixelColor.dim, lineWidth: 2)
                    .frame(width: FBTokenTable.Size.statusGlyph, height: FBTokenTable.Size.statusGlyph)
            }
            Text(text)
                .font(.pixel(MacType.subhead))
                .lineLimit(1)
        }
        .foregroundStyle(PixelColor.body)
        .padding(.horizontal, 12)
        .frame(minHeight: 34)
        .pixelFrame(.control)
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
            .font(.pixel(MacType.subhead))
            .foregroundStyle(secondary ? PixelColor.dim : PixelColor.body)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Text {
    /// A field's prompt, dimmer than typed text: AppKit draws it in the field's own colour.
    static func placeholder(_ text: String) -> Text {
        Text(text).foregroundStyle(PixelColor.ghost)
    }
}

/// The whole area when there is nothing to show.
struct MacEmpty<Actions: View>: View {
    let icon: PixelSymbol
    let title: String
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: MacSpace.s) {
            PixelIcon(icon, size: 48)
                .foregroundStyle(PixelColor.dim)
            Text(title)
                .font(.pixel(MacType.title))
                .foregroundStyle(PixelColor.ink)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.pixel(MacType.body))
                .foregroundStyle(PixelColor.dim)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 460)
            actions
        }
        .padding(MacSpace.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension MacEmpty where Actions == EmptyView {
    init(icon: PixelSymbol, title: String, text: String) {
        self.init(icon: icon, title: title, text: text) { EmptyView() }
    }
}

/// The frame of a sheet or panel that asks for something, like the kit's dialog.
struct MacDialog<Content: View>: View {
    let title: String
    let message: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpace.s) {
            Text(title)
                .font(.pixel(MacType.headline))
                .foregroundStyle(PixelColor.ink)
                .accessibilityAddTraits(.isHeader)
            MacText(message)
            content
        }
        .padding(20)
        .pixelFrame(.card, fill: PixelColor.paper, line: PixelColor.ink)
        .padding(16)
        .frame(width: 412)
        .background(PixelColor.paper)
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
