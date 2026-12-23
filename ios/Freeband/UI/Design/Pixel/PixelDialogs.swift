import SwiftUI

// Pixel versions of the system's alert, confirmation dialog and menu picker.

struct PixelDialogAction {
    let title: String
    var role: ButtonRole?
    let action: () -> Void

    init(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }
}

extension View {
    /// A pixel alert over a dimmed screen. A Cancel button is added after `actions`.
    func pixelDialog(_ title: String, isPresented: Binding<Bool>, message: String? = nil,
                     actions: [PixelDialogAction]) -> some View {
        modifier(PixelDialogPresenter(title: title, isPresented: isPresented, message: message, actions: actions))
    }
}

private struct PixelDialogPresenter: ViewModifier {
    let title: String
    @Binding var isPresented: Bool
    let message: String?
    let actions: [PixelDialogAction]

    func body(content: Content) -> some View {
        #if os(iOS)
        content.fullScreenCover(isPresented: $isPresented) {
            panel
                .frame(maxWidth: 340)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .presentationBackground(Color.black.opacity(0.75))
        }
        .transaction(value: isPresented) { $0.disablesAnimations = true }
        #else
        content.sheet(isPresented: $isPresented) {
            panel.frame(width: 380).padding(16).background(PixelColor.paper)
        }
        #endif
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(.pixel(FBTokenTable.TypeScale.headline))
                .foregroundStyle(PixelColor.ink)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.pixel(FBTokenTable.TypeScale.subhead))
                    .foregroundStyle(PixelColor.body)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) {
                ForEach(actions.indices, id: \.self) { i in
                    let action = actions[i]
                    Button(action.title) {
                        isPresented = false
                        action.action()
                    }
                    .buttonStyle(.pixel(action.role == .destructive ? .destructive : .primary, fullWidth: true))
                    // Return confirms the first action, never a destructive one.
                    .keyboardShortcut(i == 0 && action.role != .destructive ? .defaultAction : nil)
                }
                Button(String(localized: "Cancel")) { isPresented = false }
                    .buttonStyle(.pixel(.secondary, fullWidth: true))
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .pixelFrame(.card, fill: PixelColor.paper, line: PixelColor.ink)
        .accessibilityAddTraits(.isModal)
    }
}

/// A row that shows the chosen value and opens a pixel list to change it. Replaces menu pickers.
struct PixelSelect<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    @State private var open = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 12) {
                Text(title)
                    .font(.pixel(FBTokenTable.TypeScale.body))
                    .foregroundStyle(isEnabled ? PixelColor.ink : PixelColor.ghost)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(label(selection))
                    .font(.pixel(FBTokenTable.TypeScale.body))
                    .foregroundStyle(isEnabled ? PixelColor.dim : PixelColor.ghost)
                    .lineLimit(1)
                PixelIcon(.chevronsUpDown, size: 16)
                    .foregroundStyle(isEnabled ? PixelColor.dim : PixelColor.ghost)
            }
            .padding(.vertical, 8)
            .frame(minHeight: FBTokenTable.Size.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(label(selection))
        .accessibilityAddTraits(.isButton)
        #if os(iOS)
        .sheet(isPresented: $open) {
            list
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(0)
                .presentationBackground(PixelColor.paper)
        }
        #else
        .popover(isPresented: $open) {
            list.frame(width: 260, height: min(320, CGFloat(options.count) * FBTokenTable.Size.minTarget + 58))
                .background(PixelColor.paper)
        }
        #endif
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(.pixel(FBTokenTable.TypeScale.headline))
                .foregroundStyle(PixelColor.ink)
                .padding(16)
                .accessibilityAddTraits(.isHeader)
            PixelDivider(color: PixelColor.line)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(options, id: \.self) { option in
                            row(option).id(option)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(selection, anchor: .center) }
            }
        }
    }

    private func row(_ option: Value) -> some View {
        let selected = option == selection
        return Button {
            selection = option
            open = false
        } label: {
            HStack {
                Text(label(option))
                    .font(.pixel(FBTokenTable.TypeScale.body))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if selected { PixelIcon(.check, size: 16) }
            }
            .foregroundStyle(selected ? PixelColor.onInk : PixelColor.ink)
            .padding(.horizontal, 16)
            .frame(minHeight: FBTokenTable.Size.minTarget)
            .background(selected ? PixelColor.action : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
