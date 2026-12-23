import SwiftUI

// Controls of the pixel kit, shared by the iPhone and the Mac: buttons, toggle, segments,
// spinner, progress bar, text field.

enum PixelButtonKind {
    /// Filled ink with a hard shadow. One per screen.
    case primary
    /// Framed.
    case secondary
    /// Text only; frames while pressed.
    case ghost
    /// Dashed frame; pair it with a confirmation.
    case destructive
}

/// The look of a pixel button around its label. Button styles apply it.
struct PixelButtonChrome: ViewModifier {
    let kind: PixelButtonKind
    let isPressed: Bool
    var minHeight: CGFloat = FBTokenTable.Size.button
    var fullWidth = false

    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = PixelRectangle.control
        let label = content
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .ghost ? 8 : 16)
            .padding(.vertical, 6)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: minHeight)
        Group {
            switch kind {
            case .primary:
                // Pressed: the button drops onto its shadow.
                label
                    .pixelFrame(shape, fill: fill, line: nil)
                    .offset(x: isPressed ? 3 : 0, y: isPressed ? 3 : 0)
                    .background {
                        if isEnabled { shape.fill(PixelColor.line).offset(x: 3, y: 3) }
                    }
            case .secondary:
                label.pixelFrame(shape, fill: fill, line: isEnabled ? PixelColor.line : PixelColor.faint)
            case .ghost:
                label.pixelFrame(shape, fill: fill, line: isPressed ? PixelColor.line : nil)
            case .destructive:
                label
                    .background(fill)
                    .overlay(PixelDashedFrame(line: isEnabled ? PixelColor.ink : PixelColor.faint))
            }
        }
        .contentShape(Rectangle())
    }

    private var foreground: Color {
        guard isEnabled else { return PixelColor.ghost }
        switch kind {
        case .primary: return PixelColor.onInk
        case .secondary, .ghost, .destructive: return isPressed ? PixelColor.onInk : PixelColor.ink
        }
    }

    private var fill: Color {
        switch kind {
        case .primary:
            guard isEnabled else { return PixelColor.faint }
            return isPressed ? PixelColor.actionPressed : PixelColor.action
        case .secondary, .destructive: return isPressed && isEnabled ? PixelColor.action : PixelColor.surface
        case .ghost: return isPressed && isEnabled ? PixelColor.action : .clear
        }
    }
}

struct PixelButtonStyle: ButtonStyle {
    var kind = PixelButtonKind.secondary
    var minHeight: CGFloat = FBTokenTable.Size.button
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.pixel(FBTokenTable.TypeScale.button))
            .modifier(PixelButtonChrome(kind: kind, isPressed: configuration.isPressed,
                                        minHeight: minHeight, fullWidth: fullWidth))
    }
}

extension ButtonStyle where Self == PixelButtonStyle {
    static var pixel: PixelButtonStyle { PixelButtonStyle() }
    static func pixel(_ kind: PixelButtonKind, minHeight: CGFloat = FBTokenTable.Size.button,
                      fullWidth: Bool = false) -> PixelButtonStyle {
        PixelButtonStyle(kind: kind, minHeight: minHeight, fullWidth: fullWidth)
    }
}

// MARK: Toggle

/// A square switch: a framed track with a square knob; on fills the track.
struct PixelToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        PixelToggleBody(configuration: configuration)
    }

    private struct PixelToggleBody: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            HStack(spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    configuration.isOn.toggle()
                } label: {
                    track.frame(minWidth: 52, minHeight: FBTokenTable.Size.minTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(configuration.isOn ? String(localized: "On") : String(localized: "Off"))
            .accessibilityAction { configuration.isOn.toggle() }
        }

        private var track: some View {
            let on = configuration.isOn
            let ink = isEnabled ? PixelColor.ink : PixelColor.ghost
            return ZStack(alignment: on ? .trailing : .leading) {
                Color.clear
                    .frame(width: 48, height: 28)
                    .pixelFrame(.control, fill: on ? ink : PixelColor.surface, line: on ? ink : PixelColor.line)
                Rectangle()
                    .fill(on ? PixelColor.onInk : (isEnabled ? PixelColor.dim : PixelColor.ghost))
                    .frame(width: 20, height: 20)
                    .padding(4)
            }
        }
    }
}

extension ToggleStyle where Self == PixelToggleStyle {
    static var pixel: PixelToggleStyle { PixelToggleStyle() }
}

// MARK: Segments

/// Equal segments in one pixel frame; the selected one is filled with ink.
struct PixelSegmented<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    var fillsWidth = true
    let label: (Value) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.pixel(FBTokenTable.TypeScale.button))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(selected ? PixelColor.onInk : PixelColor.dim)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: FBTokenTable.Size.minTarget)
                        // The fill sits inside the frame; the whole 44pt height takes the tap.
                        .background {
                            if selected { PixelRectangle.tiny.fill(PixelColor.action).padding(.vertical, 4) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 4)
        .pixelFrame(.control)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: Progress

/// Eight blocks around a square, lit one after the other. Replaces the system spinner.
struct PixelSpinner: View {
    var size: CGFloat = 16
    var color: Color = PixelColor.ink

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Block positions on a 3×3 grid, clockwise from the top left.
    private static let ring: [(Int, Int)] = [(0, 0), (1, 0), (2, 0), (2, 1), (2, 2), (1, 2), (0, 2), (0, 1)]

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { context in
            let head = reduceMotion ? 0 : Int(context.date.timeIntervalSinceReferenceDate * 10) % 8
            Canvas { graphics, canvas in
                let cell = canvas.width / 3
                for (i, position) in Self.ring.enumerated() {
                    let age = (head - i + 8) % 8
                    let rect = CGRect(x: CGFloat(position.0) * cell, y: CGFloat(position.1) * cell, width: cell, height: cell)
                        .insetBy(dx: cell * 0.1, dy: cell * 0.1)
                    graphics.fill(Path(rect), with: .color(color.opacity(age < 3 ? 1 - Double(age) * 0.3 : 0.15)))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(String(localized: "Loading"))
    }
}

/// Determinate progress as a row of blocks.
struct PixelProgressBar: View {
    /// 0...1
    let value: Double
    var height: CGFloat = 12

    var body: some View {
        Canvas { graphics, size in
            let count = max(1, Int(size.width / 8))
            let cell = size.width / CGFloat(count)
            let lit = Int((min(1, max(0, value)) * Double(count)).rounded())
            for i in 0..<count {
                let rect = CGRect(x: CGFloat(i) * cell, y: 0, width: cell - 2, height: size.height)
                graphics.fill(Path(rect), with: .color(i < lit ? PixelColor.ink : PixelColor.faint))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
    }
}

// MARK: Text field

extension View {
    /// Framed text input for `TextField` and `SecureField`.
    func pixelField() -> some View {
        textFieldStyle(.plain)
            .font(.pixel(FBTokenTable.TypeScale.body))
            .foregroundStyle(PixelColor.ink)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: FBTokenTable.Size.button)
            .pixelFrame(.control)
    }
}

#Preview("Pixel controls") {
    @Previewable @State var on = true
    @Previewable @State var range = 7
    VStack(spacing: 24) {
        Button("Primary") {}.buttonStyle(.pixel(.primary, fullWidth: true))
        Button("Secondary") {}.buttonStyle(.pixel)
        Button("Ghost") {}.buttonStyle(.pixel(.ghost))
        Button("Delete") {}.buttonStyle(.pixel(.destructive))
        Toggle("Stay connected", isOn: $on).toggleStyle(.pixel)
        PixelSegmented(title: "Range", selection: $range, options: [7, 30, 90]) { "\($0)d" }
        PixelSpinner(size: 24)
        PixelProgressBar(value: 0.6)
    }
    .font(.pixel(16))
    .padding(32)
    .background(PixelColor.paper)
    .foregroundStyle(PixelColor.ink)
    .preferredColorScheme(.dark)
}
