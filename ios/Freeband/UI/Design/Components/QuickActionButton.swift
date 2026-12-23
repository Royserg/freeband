import SwiftUI

/// A square pixel tile with an icon, caption below (up to two lines) in a 76pt column. A
/// toggle's on state inverts (ink fill, paper icon). Busy shows a spinner in place of the icon.
struct QuickActionButton: View {
    let title: String
    let icon: PixelSymbol
    /// nil for a plain action; true/false for a toggle such as Do Not Disturb.
    var isOn: Bool?
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title) // the style draws the tile; the label carries the caption
        }
        .buttonStyle(QuickActionStyle(icon: icon, isOn: isOn ?? false, isBusy: isBusy))
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
    }

    private var accessibilityValue: String {
        if isBusy { return String(localized: "In progress") }
        guard let isOn else { return "" }
        return isOn ? String(localized: "On") : String(localized: "Off")
    }
}

private struct QuickActionStyle: ButtonStyle {
    let icon: PixelSymbol
    let isOn: Bool
    let isBusy: Bool

    func makeBody(configuration: Configuration) -> some View {
        QuickActionBody(configuration: configuration, icon: icon, isOn: isOn, isBusy: isBusy)
    }

    private struct QuickActionBody: View {
        let configuration: Configuration
        let icon: PixelSymbol
        let isOn: Bool
        let isBusy: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.dynamicTypeSize) private var dynamicTypeSize
        @ScaledMetric(relativeTo: .body) private var tile: CGFloat = FBSize.quickAction
        @ScaledMetric(relativeTo: .body) private var column: CGFloat = FBSize.quickActionColumn

        var body: some View {
            let tile = min(self.tile, 80)
            let column = min(self.column, 150)
            let iconSize: CGFloat = dynamicTypeSize.isAccessibilitySize ? 32 : 24
            VStack(spacing: FBSpace.xs) {
                ZStack {
                    if isBusy {
                        PixelSpinner(size: iconSize, color: iconColor)
                    } else {
                        PixelIcon(icon, size: iconSize)
                            .foregroundStyle(iconColor)
                    }
                }
                .frame(width: tile, height: tile)
                .pixelFrame(.card, fill: fill, line: isOn ? nil : (isEnabled ? Color.hairlineStrong : Color.hairline))
                configuration.label
                    .textStyle(.caption)
                    .foregroundStyle(isEnabled ? Color.textPrimary : Color.textTertiary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: column)
            .contentShape(Rectangle())
            .fbStateAnimation(isOn)
            .fbStateAnimation(configuration.isPressed)
        }

        private var fill: Color {
            if isOn { return configuration.isPressed ? .textSecondary : .textPrimary }
            return configuration.isPressed ? .hairline : .surface
        }

        private var iconColor: Color {
            guard isEnabled else { return .textTertiary }
            return isOn ? .canvas : .textPrimary
        }
    }
}

/// Four quick actions in a row; a 2×2 grid at XXL and up.
struct QuickActionRow<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize >= .xxLarge {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .top), GridItem(.flexible(), alignment: .top)],
                      spacing: FBSpace.m) { content }
        } else {
            HStack(alignment: .top, spacing: 0) {
                content.frame(maxWidth: .infinity)
            }
        }
    }
}

#Preview("QuickActionButton") {
    FBPreviewMatrix {
        QuickActionRow {
            QuickActionButton(title: "Sync", icon: .refreshCw, isBusy: true) {}
            QuickActionButton(title: "Live HR", icon: .heart) {}
            QuickActionButton(title: "Find", icon: .vibrate) {}
            QuickActionButton(title: "Do Not Disturb", icon: .moon, isOn: true) {}
        }
    }
}
