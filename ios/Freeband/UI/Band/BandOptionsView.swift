import SwiftData
import SwiftUI
import UIKit
import UserNotifications

/// How Freeband and the band deal with each other: the held connection, what happens to
/// records once Freeband has them, and what the phone tells the band. Each switch is off until
/// the user turns it on.
struct BandOptionsView: View {
    let bandID: UUID

    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var link: BandLink
    @Query private var matches: [Band]
    @Environment(\.scenePhase) private var scenePhase
    @State private var state = NotificationReadiness()
    @StateObject private var consent = SharingRequest()
    @AppStorage(AppModel.stayConnectedKey) private var stayConnected = false
    @AppStorage(AppModel.clearBandKey) private var clearBand = false
    @AppStorage(AppModel.shareLocationKey) private var shareLocation = false
    @AppStorage(AppModel.sleepToBandKey) private var sleepToBand = false

    init(bandID: UUID) {
        self.bandID = bandID
        _matches = Query(filter: #Predicate<Band> { $0.id == bandID })
    }

    private var name: String { matches.first?.shortName ?? String(localized: "the band") }

    /// What Stay connected does, and while it's on, whether the session is open right now.
    private var stayConnectedSubtitle: String {
        guard stayConnected else {
            return String(localized: "Lets \(name) find this phone and sync on its own. Mi Fitness can't connect while it's on.")
        }
        switch link.holdState {
        case .connected where link.bandID == bandID: return String(localized: "Connected. \(name) can find this phone.")
        default: return String(localized: "Waiting for \(name)…")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.l) {
                group(String(localized: "Connection")) {
                    ListRow(title: String(localized: "Stay connected"), subtitle: stayConnectedSubtitle, icon: .link,
                            accessory: .toggle(Binding(get: { stayConnected }, set: { model.setStayConnected($0) })),
                            showsDivider: false)
                }
                if !DemoData.isActive || DebugScreen.current == .connection {
                    notificationStatus
                }
                group(String(localized: "Records")) {
                    ListRow(title: String(localized: "Clear the band after sync"),
                            subtitle: String(localized: "The band deletes records Monoband has stored. Mi Fitness won't get them."),
                            icon: .download, accessory: .toggle($clearBand))
                    ListRow(title: String(localized: "Show sleep on the band"),
                            subtitle: String(localized: "Experimental. After a night is synced, Monoband sends its summary to the band, as Mi Fitness does to fill the band's own sleep screen. Not tried on a band yet."),
                            icon: .moon, accessory: .toggle($sleepToBand), showsDivider: false)
                }
                group(String(localized: "Phone")) {
                    ListRow(title: String(localized: "Share location with the band"),
                            subtitle: String(localized: "The band asks where this phone is at every sync. Monoband answers only while this is on."),
                            icon: .mapPin,
                            accessory: .toggle(Binding(get: { shareLocation }, set: { model.setShareLocation($0) })),
                            showsDivider: false)
                }
            }
            .padding(.horizontal, FBSpace.gutter)
            .padding(.bottom, FBSpace.xl)
        }
        .task(id: scenePhase) {
            if scenePhase == .background { consent.finish() }
            await refresh()
        }
        .onDisappear { consent.finish() }
        .onChange(of: consent.state) { _, value in
            if value == .authorized { state.sharing = .authorized }
        }
        .onChange(of: link.holdState) { refreshSharing() }
        .onChange(of: link.bluetooth) { refreshSharing() }
        .onChange(of: link.nearby.contains(bandID)) { refreshSharing() }
        .onChange(of: link.phase.isBusy) { _, busy in
            if !busy { refreshSharing() }
        }
        .fbScreen()
        .pixelNavigationBar(String(localized: "Connection and data"))
    }

    private func refresh() async {
        guard scenePhase == .active else { return }
        if DemoData.isActive {
            state = NotificationReadiness(sharing: .authorized, alerts: .authorized, refresh: true)
            return
        }
        var current = await model.readiness(bandID)
        guard !Task.isCancelled else { return }
        if consent.state == .authorized, current.sharing == .unconfirmed {
            current.sharing = .authorized
        }
        state = current
    }

    private func refreshSharing() {
        guard scenePhase == .active, !DemoData.isActive else { return }
        state.sharing = link.sharingState(for: bandID)
    }

    private var notificationStatus: some View {
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            group(String(localized: "Notification permissions")) {
                ListRow(title: String(localized: "iPhone notifications"), subtitle: state.sharing.detail,
                        icon: state.sharing == .authorized ? .circleCheck : .smartphone, accessory: .none)
                if state.sharing == .unconfirmed && !DemoData.isActive {
                    sharingRequest
                }
                Button {
                    if state.alerts == .notDetermined {
                        Task {
                            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
                            await refresh()
                        }
                    } else {
                        BandPresentation.openSystemSettings()
                    }
                } label: {
                    ListRow(title: String(localized: "Monoband alerts"), subtitle: state.alertDetail, icon: .bell)
                }
                .buttonStyle(.fbRow)
                .disabled(DemoData.isActive || state.alerts == nil)
                ListRow(title: String(localized: "Background refresh"), subtitle: state.refreshDetail,
                        icon: .refreshCw, accessory: .none, showsDivider: false)
            }
            Footnote(String(localized: "If some messages are missing, check Focus, the source app’s Notification Center setting and Do Not Disturb on the band."))
        }
    }

    @ViewBuilder private var sharingRequest: some View {
        if let accessory = link.verifiedAccessory(bandID) {
            Button {
                guard scenePhase == .active else { return }
                let owner = model
                consent.ask(accessory) { [weak owner, bandID] in
                    guard let model = owner, AppModel.shared === model, !model.isDemo, !model.settingUpBand,
                          model.selectedBand()?.id == bandID,
                          let selected = model.link.verifiedAccessory(bandID) else { return false }
                    return SharingConsent(selected: selected).mayRequest(connected: accessory,
                        sharing: model.link.sharingState(for: bandID),
                        foreground: UIApplication.shared.applicationState == .active, busy: model.link.phase.isBusy)
                }
            } label: {
                ListRow(title: consent.state == .checking ? String(localized: "Checking…") : String(localized: "Request sharing"),
                        subtitle: consent.state == .checkSettings
                            ? String(localized: "If no prompt appears, use the Bluetooth setting above.")
                            : String(localized: "Allow the band to display notifications from other apps."),
                        icon: .share)
            }
            .buttonStyle(.fbRow)
            .disabled(consent.state == .checking || link.phase.isBusy)
        } else {
            ListRow(title: String(localized: "Sync once to verify this band."), icon: .refreshCw, accessory: .none)
        }
    }

    private func group(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            SectionHeader(title: title)
            ListCard { rows() }
        }
    }
}
