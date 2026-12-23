import AppIntents
import SwiftData

// Open Monoband to run each shortcut against the selected band.

struct FindBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Find band"
    static var description = IntentDescription("Makes the band vibrate. Tap the band to stop it.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppModel.shared, let band = model.selectedBand() else {
            return .result(dialog: "There's no band in Monoband yet.")
        }
        guard band.supportsFind else { return .result(dialog: "\(band.shortName) can't vibrate on request.") }
        guard let band = await model.waitForShortcut(band.id), model.findBand(band, start: true) else {
            return .result(dialog: "Could not start. Check the band connection and try again.")
        }
        return .result(dialog: "Asking \(band.shortName) to vibrate.")
    }
}

struct SendToBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Send a notification to the band"
    static var description = IntentDescription("Shows a notification from Monoband on the band.")
    static var openAppWhenRun = true

    @Parameter(title: "Message")
    var message: String

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppModel.shared, let band = model.selectedBand() else {
            return .result(dialog: "There's no band in Monoband yet.")
        }
        guard let band = await model.waitForShortcut(band.id), model.notify(band, title: "Monoband", body: message) else {
            return .result(dialog: "Could not start. Check the band connection and try again.")
        }
        return .result(dialog: "Sending the notification to your band.")
    }
}

struct SyncBandIntent: AppIntent {
    static var title: LocalizedStringResource = "Sync band"
    static var description = IntentDescription("Reads today's data and the band's records.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let model = AppModel.shared, let band = model.selectedBand() else {
            return .result(dialog: "There's no band in Monoband yet.")
        }
        guard let band = await model.waitForShortcut(band.id), model.start(band, .sync) else {
            return .result(dialog: "Could not start. Check the band connection and try again.")
        }
        return .result(dialog: "Syncing.")
    }
}

struct FreebandShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FindBandIntent(),
                    phrases: ["Find my band with \(.applicationName)", "\(.applicationName) find my band"],
                    shortTitle: "Find band", systemImageName: "dot.radiowaves.left.and.right")
        AppShortcut(intent: SendToBandIntent(),
                    phrases: ["Send a message to my band with \(.applicationName)"],
                    shortTitle: "Send to band", systemImageName: "text.bubble")
        AppShortcut(intent: SyncBandIntent(),
                    phrases: ["Sync my band with \(.applicationName)"],
                    shortTitle: "Sync band", systemImageName: "arrow.triangle.2.circlepath")
    }
}
