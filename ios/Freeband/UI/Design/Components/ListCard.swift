import SwiftUI

/// A card of rows (Band controls, Settings): rows edge to edge with dividers inset to the text.
struct ListCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .frame(maxWidth: .infinity)
            .fbCardBackground()
            .clipShape(PixelRectangle.card)
    }
}

/// A 52pt row: optional icon, title (and subtitle), trailing value, then a chevron or a
/// toggle. Wrap it in `NavigationLink(value:)` with `.buttonStyle(.fbRow)` for the pressed tone.
struct ListRow: View {
    enum Accessory {
        case chevron
        case none
        case toggle(Binding<Bool>)
    }

    let title: String
    var subtitle: String?
    var value: String?
    var icon: PixelSymbol?
    var accessory: Accessory = .chevron
    /// Divider under the row; turn off for the last row.
    var showsDivider = true

    @ScaledMetric(relativeTo: .body) private var scaledIcon: CGFloat = FBSize.rowIcon
    private var iconSize: CGFloat { min(scaledIcon, 32) }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if case .toggle(let isOn) = accessory {
                Toggle(isOn: isOn) { labels }
                    .toggleStyle(.pixel)
            } else {
                HStack(spacing: FBSpace.s) {
                    labels
                    if case .chevron = accessory {
                        PixelIcon(.chevronRight, size: 12)
                            .foregroundStyle(.textTertiary)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, FBSpace.s)
        .padding(.vertical, FBSpace.xs)
        .frame(minHeight: FBSize.row)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            if showsDivider {
                PixelDivider()
                    .padding(.leading, FBSpace.s + (icon == nil ? 0 : iconSize + FBSpace.s))
            }
        }
    }

    private var labels: some View {
        HStack(spacing: FBSpace.s) {
            if let icon {
                PixelIcon(icon, size: 16)
                    .foregroundStyle(.textPrimary)
                    .frame(width: iconSize, height: iconSize)
            }
            let stacked = dynamicTypeSize.isAccessibilitySize
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .textStyle(.body)
                    .foregroundStyle(.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .textStyle(.subhead)
                        .foregroundStyle(.textSecondary)
                }
                if stacked, let value {
                    Text(value)
                        .textStyle(.subhead)
                        .foregroundStyle(.textSecondary)
                }
            }
            Spacer(minLength: 0)
            if !stacked, let value {
                Text(value)
                    .textStyle(.body)
                    .foregroundStyle(.textSecondary)
                    .multilineTextAlignment(.trailing)
                    .lineLimit(2)
            }
        }
    }
}

/// Pressed rows take the raised tone; nothing moves.
struct FBRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Color.raised : Color.clear)
            .fbStateAnimation(configuration.isPressed)
    }
}

extension ButtonStyle where Self == FBRowButtonStyle {
    static var fbRow: FBRowButtonStyle { FBRowButtonStyle() }
}

#Preview("ListCard") {
    FBPreviewMatrix {
        ListCard {
            ListRow(title: "Alarms", value: "2 on", icon: .alarmClock)
            ListRow(title: "Health monitoring", value: "Smart", icon: .heart)
            ListRow(title: "Smart wake", subtitle: "Wakes you in light sleep.", accessory: .toggle(.constant(true)))
            ListRow(title: "About this band", value: "2.1.7", icon: .info, showsDivider: false)
        }
    }
}
