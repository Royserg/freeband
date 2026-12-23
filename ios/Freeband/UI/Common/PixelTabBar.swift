import SwiftUI
import UIKit

/// The tab bar under the four tabs: a pixel icon over its name, the selected one inverted. It steps
/// aside for the keyboard, as the system bar stays behind it.
struct PixelTabBar: View {
    @EnvironmentObject private var router: AppRouter
    @State private var keyboardShown = false

    var body: some View {
        VStack(spacing: 0) {
            if !keyboardShown {
                PixelDivider(color: PixelColor.line)
                HStack(spacing: FBSpace.xxs) {
                    ForEach(AppTab.allCases, id: \.self) { item($0) }
                }
                .padding(.horizontal, FBSpace.xs)
                .padding(.vertical, 6)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isTabBar)
            }
        }
        .background(.canvas)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
    }

    private func item(_ tab: AppTab) -> some View {
        let selected = router.tab == tab
        return Button { router.select(tab) } label: {
            VStack(spacing: FBSpace.xxs) {
                PixelIcon(tab.symbol, size: 24)
                Text(tab.title)
                    .textStyle(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? PixelColor.onInk : PixelColor.dim)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: FBSize.minTarget)
            .pixelFrame(.control, fill: selected ? PixelColor.action : nil, line: nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Like the system bar: the text stops growing and a long press shows the item large.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityShowsLargeContentViewer {
            Label { Text(tab.title) } icon: { tab.symbol.image(size: 48) }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private extension AppTab {
    var title: String {
        switch self {
        case .today: String(localized: "Today")
        case .sleep: String(localized: "Sleep")
        case .trends: String(localized: "Trends")
        case .band: String(localized: "Band")
        }
    }

    var symbol: PixelSymbol {
        switch self {
        case .today: .circleDashed
        case .sleep: .moon
        case .trends: .chartLine
        case .band: .watch
        }
    }
}
