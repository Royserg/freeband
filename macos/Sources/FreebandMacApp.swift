import AppKit
import SwiftUI

@main
struct FreebandMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    @StateObject private var model = MacAppModel()

    var body: some Scene {
        Window("Freeband", id: "main") {
            MacRootView(model: model)
                .frame(minWidth: 900, minHeight: 580)
                .onAppear { delegate.model = model }
        }
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Band") {
                // No key equivalent: a shortcut typed for another app must not start Bluetooth.
                Button(model.scanner.scanning ? "Stop Search" : "Search for Bands") {
                    if model.scanner.scanning { model.stopSearch() } else { model.search() }
                }
                .disabled(model.sessionBusy || model.scanner.monitoring)
                Button("Stop Session") { model.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.sessionBusy)
            }
        }
    }
}

final class MacAppDelegate: NSObject, NSApplicationDelegate {
    weak var model: MacAppModel?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A key the band confirmed and the Keychain did not take exists only in this process.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, model.hasUnsavedKeys else { return .terminateNow }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "A band's key is not saved"
        alert.informativeText = "The band confirmed a key that the Keychain did not take. It is in memory only. If you quit now the key is lost, and this Mac cannot log in to that band again. Go back to save it again under Key & pairing."
        alert.addButton(withTitle: "Go Back")
        alert.addButton(withTitle: "Quit and Lose the Key")
        guard alert.runModal() == .alertFirstButtonReturn else { return .terminateNow }
        model.showUnsavedKey()
        for window in sender.windows where window.canBecomeMain {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.shutdown()
    }
}
