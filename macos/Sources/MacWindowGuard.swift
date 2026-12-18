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
