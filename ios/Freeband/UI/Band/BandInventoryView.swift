import SwiftUI

struct BandInventoryView: View {
    let inventory: BandInventory?
    let canManage: Bool
    let busy: Bool
    let status: String?
    let request: (BandInventory.Request) -> Void
    let stop: () -> Void
    @State private var choosingClock = false

    var body: some View {
        VStack(alignment: .leading, spacing: FBSpace.m) {
            if let status { Footnote(status) }
            if busy {
                Button("Stop", action: stop).buttonStyle(.fbSecondary(fullWidth: true))
            } else {
                if inventory == nil {
                    Footnote(String(localized: "Read the band’s launcher and timer packages. Refresh does not change anything on the band."))
                }
                Button("Refresh list") { request(.refresh) }
                    .buttonStyle(.fbSecondary(fullWidth: true))
                    .disabled(!canManage)
            }
            if let inventory {
                if inventory.installerActive {
                    if inventory.clocks.isEmpty {
                        Footnote(String(localized: "To leave the installer, apply Moonrise in Watch faces → Built-in."))
                    } else {
                        Button("Return to clock") { choosingClock = true }
                            .buttonStyle(.fbPrimary)
                            .disabled(!canManage)
                            .confirmationDialog("Return to clock", isPresented: $choosingClock, titleVisibility: .visible) {
                                ForEach(inventory.clocks) { clock in
                                    Button(clock.name) { if canManage { request(.restore(clock)) } }
                                }
                                Button("Cancel", role: .cancel) {}
                            }
                        Footnote(String(localized: "Choose an installed clock to leave the installer. No package will be deleted."))
                    }
                }
                if inventory.packages.isEmpty {
                    Footnote(String(localized: "No recognized ByteBlock or Minutape packages."))
                } else {
                    packages(inventory.packages, title: String(localized: "Timer packages"))
                    Footnote(String(localized: "Removing an installer does not unload the app or erase its files. To remove an active package, switch to a regular clock and refresh."))
                }
                SectionHeader(title: String(localized: "Band launcher"))
                if let apps = inventory.launcher, !apps.isEmpty {
                    ForEach(apps.filter { $0.name == "Minutape" || $0.name == "ByteBlock" || $0.name == "Probe" }) { timer in
                        Footnote(timer.hidden
                            ? String(localized: "\(timer.name) is marked hidden. Check Apps on the band.")
                            : String(localized: "\(timer.name) is listed. Open it on the band to check that it runs."))
                    }
                    ListCard {
                        ForEach(apps) { app in
                            ListRow(title: app.name, value: app.hidden ? String(localized: "Hidden") : nil,
                                    accessory: .none, showsDivider: app.id != apps.last?.id)
                        }
                    }
                    Footnote(String(localized: "Check Apps directly on the band. This list and Manage apps can omit working apps."))
                } else {
                    Footnote(String(localized: "The band did not return a launcher list."))
                }
            }
        }
    }

    @ViewBuilder private func packages(_ items: [BandInventory.Package], title: String) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: FBSpace.xs) {
                SectionHeader(title: title)
                ListCard {
                    ForEach(items) { item in
                        HStack(spacing: FBSpace.s) {
                            let kind = item.installer ? String(localized: "Installer") : String(localized: "Watch face")
                            ListRow(title: item.name, subtitle: "\(kind) · \(item.id)",
                                    value: item.removable ? nil : item.active ? String(localized: "Active") : String(localized: "Protected"),
                                    accessory: .none, showsDivider: false)
                            if item.removable {
                                FBDestructiveButton(title: String(localized: "Remove"),
                                    message: String(localized: "Remove \(item.name) · \(item.id) from the band? This deletes only this watch-face package.")) {
                                    request(.remove(item))
                                }
                                .accessibilityLabel(String(localized: "Remove \(item.name) · \(item.id)"))
                                .disabled(!canManage)
                                .padding(.trailing, FBSpace.s)
                            }
                        }
                        if item.id != items.last?.id { Divider().padding(.leading, FBSpace.s) }
                    }
                }
            }
        }
    }
}
