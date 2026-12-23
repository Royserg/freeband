#if os(iOS)
import SwiftUI
import UIKit

extension View {
    /// Replaces the system navigation bar with a pixel header. Pushed and presented screens get
    /// a back button; `large` puts the title below it, as a large title does.
    func pixelNavigationBar(_ title: String, large: Bool = false) -> some View {
        modifier(PixelNavigationBar(title: title, large: large) { EmptyView() })
    }

    func pixelNavigationBar<Trailing: View>(_ title: String, large: Bool = false,
                                            @ViewBuilder trailing: @escaping () -> Trailing) -> some View {
        modifier(PixelNavigationBar(title: title, large: large, trailing: trailing))
    }
}

private struct PixelNavigationBar<Trailing: View>: ViewModifier {
    let title: String
    let large: Bool
    @ViewBuilder let trailing: () -> Trailing

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .background(SwipeBackEnabler().frame(width: 0, height: 0))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            if isPresented || !large || Trailing.self != EmptyView.self {
                controls
            }
            if large {
                Text(title)
                    .font(.pixel(FBTokenTable.TypeScale.title))
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(PixelColor.ink)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, FBTokenTable.Space.gutter)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .background(PixelColor.paper)
    }

    private var controls: some View {
        HStack(spacing: 12) {
            if isPresented {
                PixelArrowButton(direction: .back, label: String(localized: "Back")) { dismiss() }
            }
            if !large {
                Text(title)
                    .font(.pixel(FBTokenTable.TypeScale.headline))
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer(minLength: 0)
            trailing()
        }
        .frame(minHeight: FBTokenTable.Size.minTarget)
    }
}

/// The system turns off swipe-back when the navigation bar is hidden; this keeps it on for
/// every screen above the root.
private struct SwipeBackEnabler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            // At the root a pop gesture would freeze the stack.
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}
#endif
