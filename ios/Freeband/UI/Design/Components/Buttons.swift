import SwiftUI

// The app's button styles, in the pixel kit's chrome. Primary is filled ink, Secondary framed,
// Tertiary text, Destructive dashed and always confirmed. 44pt tall.

/// Filled ink with a hard shadow. One per screen, usually pinned at the bottom.
struct FBPrimaryButtonStyle: ButtonStyle {
    var fullWidth = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.button)
            .multilineTextAlignment(.center)
            .modifier(PixelButtonChrome(kind: .primary, isPressed: configuration.isPressed, fullWidth: fullWidth))
    }
}

/// Framed. For the second action, or the only action in an empty state.
struct FBSecondaryButtonStyle: ButtonStyle {
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.button)
            .multilineTextAlignment(.center)
            .modifier(PixelButtonChrome(kind: .secondary, isPressed: configuration.isPressed, fullWidth: fullWidth))
    }
}

/// Text only, 44pt hit target. "Skip for now", "Stop", trailing card actions.
struct FBTertiaryButtonStyle: ButtonStyle {
    var tint: Color = .textPrimary
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        FBTertiaryBody(configuration: configuration, tint: tint, fullWidth: fullWidth)
    }

    private struct FBTertiaryBody: View {
        let configuration: Configuration
        let tint: Color
        let fullWidth: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .textStyle(.button)
                .foregroundStyle(isEnabled ? tint : Color.textTertiary)
                .opacity(configuration.isPressed ? 0.6 : 1)
                // No side padding, so the label lines up with the text column; 44pt hit area.
                .frame(minWidth: FBSize.minTarget, maxWidth: fullWidth ? .infinity : nil, minHeight: FBSize.minTarget)
                .contentShape(Rectangle())
                .fbStateAnimation(configuration.isPressed)
        }
    }
}

/// Dashed frame. Pair it with a confirmation (see `FBDestructiveButton`).
struct FBDestructiveButtonStyle: ButtonStyle {
    var fullWidth = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textStyle(.button)
            .multilineTextAlignment(.center)
            .modifier(PixelButtonChrome(kind: .destructive, isPressed: configuration.isPressed, fullWidth: fullWidth))
    }
}

extension ButtonStyle where Self == FBPrimaryButtonStyle {
    static var fbPrimary: FBPrimaryButtonStyle { FBPrimaryButtonStyle() }
    static func fbPrimary(fullWidth: Bool) -> FBPrimaryButtonStyle { FBPrimaryButtonStyle(fullWidth: fullWidth) }
}

extension ButtonStyle where Self == FBSecondaryButtonStyle {
    static var fbSecondary: FBSecondaryButtonStyle { FBSecondaryButtonStyle() }
    static func fbSecondary(fullWidth: Bool) -> FBSecondaryButtonStyle { FBSecondaryButtonStyle(fullWidth: fullWidth) }
}

extension ButtonStyle where Self == FBTertiaryButtonStyle {
    static var fbTertiary: FBTertiaryButtonStyle { FBTertiaryButtonStyle() }
    static func fbTertiary(fullWidth: Bool) -> FBTertiaryButtonStyle { FBTertiaryButtonStyle(fullWidth: fullWidth) }
}

extension ButtonStyle where Self == FBDestructiveButtonStyle {
    static var fbDestructive: FBDestructiveButtonStyle { FBDestructiveButtonStyle() }
    static func fbDestructive(fullWidth: Bool) -> FBDestructiveButtonStyle { FBDestructiveButtonStyle(fullWidth: fullWidth) }
}

/// A destructive button that asks first: "Delete alarm" → confirmation dialog.
struct FBDestructiveButton: View {
    let title: String
    var confirmTitle: String?
    var message: String?
    var fullWidth = false
    let action: () -> Void

    @State private var confirming = false

    var body: some View {
        Button(title) { confirming = true }
            .buttonStyle(.fbDestructive(fullWidth: fullWidth))
            .pixelDialog(title, isPresented: $confirming, message: message,
                         actions: [PixelDialogAction(confirmTitle ?? title, role: .destructive, action: action)])
    }
}

#Preview("Buttons") {
    FBPreviewMatrix {
        VStack(alignment: .leading, spacing: FBSpace.s) {
            Button("Save") {}.buttonStyle(.fbPrimary)
            Button("Save") {}.buttonStyle(.fbPrimary).disabled(true)
            Button("Choose folder") {}.buttonStyle(.fbSecondary)
            Button("Skip for now") {}.buttonStyle(.fbTertiary)
            FBDestructiveButton(title: "Delete alarm", message: "The band stops ringing at 06:45.") {}
        }
    }
}
