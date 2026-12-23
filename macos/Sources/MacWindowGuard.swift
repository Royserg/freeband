import AppKit
import SwiftUI

/// Keeps the window it sits in from closing while `closable` is false: the close button is off
/// and Close does nothing. The app uses it while a band's key exists in memory only, so the
/// window with the way to save that key stays on screen.
struct MacWindowGuard: NSViewRepresentable {
    let closable: Bool

    final class Probe: NSView {
        var closable = true {
            didSet { apply() }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            apply()
        }

        private func apply() {
            guard let window else { return }
            if closable {
                window.styleMask.insert(.closable)
            } else {
                window.styleMask.remove(.closable)
            }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.closable = closable
        return probe
    }

    func updateNSView(_ probe: Probe, context: Context) {
        if probe.closable != closable { probe.closable = closable }
    }
}

/// Asked at Quit while a key exists in memory only. An app-modal panel, because the answer
/// is needed before `applicationShouldTerminate` returns.
@MainActor enum MacQuitWarning {
    private static let title = "A band's key is not saved"

    static func quitsAnyway() -> Bool {
        let panel = NSPanel(contentViewController: NSHostingController(rootView: warning))
        panel.styleMask = [.titled, .fullSizeContentView]
        panel.title = title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.center()
        let answer = NSApp.runModal(for: panel)
        panel.orderOut(nil)
        return answer == .OK
    }

    private static var warning: some View {
        MacDialog(title: title,
                  message: "The band confirmed a key that the Keychain did not take. It is in memory only. If you quit now the key is lost, and this Mac cannot log in to that band again. Go back to save it again under Key & pairing.") {
            VStack(spacing: 12) {
                Button { NSApp.stopModal(withCode: .cancel) } label: {
                    HStack(spacing: 8) {
                        PixelArrow(direction: .back).frame(width: 20, height: 20)
                        Text("Go Back")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pixel(.ghost))
                .keyboardShortcut(.defaultAction)
                Button { NSApp.stopModal(withCode: .OK) } label: {
                    Text("Quit and Lose the Key").frame(maxWidth: .infinity)
                }
                .buttonStyle(.macDestructive)
            }
        }
    }
}
