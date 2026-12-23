import SwiftUI

/// Left-aligned in a card: a 48pt pixel icon, a headline, a sentence of body and at most one
/// secondary button. Used for "no band yet", "first sync", "calibrating 2 of 3 nights".
struct EmptyState: View {
    let icon: PixelSymbol
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: FBSpace.xs) {
                PixelIcon(icon, size: 48)
                    .foregroundStyle(.textSecondary)
                    .padding(.bottom, FBSpace.xxs)
                Text(title)
                    .textStyle(.headline)
                    .foregroundStyle(.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Text(message)
                    .textStyle(.body)
                    .foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .buttonStyle(.fbSecondary)
                        .padding(.top, FBSpace.xs)
                }
            }
        }
    }
}

#Preview("EmptyState") {
    FBPreviewMatrix {
        EmptyState(icon: .moon, title: "No sleep yet",
                   message: "Wear the band tonight. Your first night shows here after the morning sync.")
        EmptyState(icon: .radioTower, title: "Add your band",
                   message: "Monoband reads the band directly. No account, nothing leaves this phone.",
                   actionTitle: "Add band") {}
    }
}
