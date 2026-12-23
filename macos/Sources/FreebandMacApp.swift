import AppKit
import SwiftUI

@main
struct FreebandMacApp: App {
    @NSApplicationDelegateAdaptor(MacAppDelegate.self) private var delegate
    @StateObject private var model = MacAppModel()
    @AppStorage(MacAppearance.key) private var appearance = MacAppearance.dark

    var body: some Scene {
        Window("Monoband", id: "main") {
            MacRootView(model: model)
                .frame(minWidth: 900, minHeight: 580)
                .onAppear { delegate.model = model }
                .onChange(of: appearance, initial: true) { appearance.apply() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1180, height: 780)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(before: .toolbar) {
                Picker("Appearance", selection: $appearance) {
                    ForEach(MacAppearance.allCases) { Text($0.title).tag($0) }
                }
            }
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
        guard !MacQuitWarning.quitsAnyway() else { return .terminateNow }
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
