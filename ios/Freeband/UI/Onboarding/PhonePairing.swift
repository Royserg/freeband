import SafariServices
import SwiftUI

private struct ApprovalBrowser: UIViewControllerRepresentable {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    final class Coordinator: NSObject, SFSafariViewControllerDelegate {
        let close: DismissAction
        init(_ close: DismissAction) { self.close = close }
        func safariViewControllerDidFinish(_ controller: SFSafariViewController) { close() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(dismiss) }

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.delegate = context.coordinator
        return controller
    }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

private struct PairingPage<Content: View>: View {
    let title: String
    let busy: Bool
    @ViewBuilder let content: Content
    @EnvironmentObject private var session: BandLink

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(title: title).disabled(busy)
            ScrollView {
                VStack(alignment: .leading, spacing: FBSpace.m) {
                    if session.phase.isBusy {
                        Text("Wait for the current band session to finish.")
                    } else {
                        content
                    }
                }
                .textStyle(.body)
                .foregroundStyle(.textPrimary)
                .padding(FBSpace.gutter)
                .containerRelativeFrame(.horizontal, alignment: .leading)
            }
            .id(busy)
        }
        .fbSheet(.form)
        .interactiveDismissDisabled(busy)
    }
}

struct PhoneXiaomiSetup: View {
    @ObservedObject var setup: XiaomiSetup
    let done: (Band) -> Void
    @EnvironmentObject private var model: AppModel
    @State private var consent = false
    @State private var browser = false
    @State private var saved: Band?

    private var title: String {
        if setup.lookupOnly { return String(localized: "Use existing pairing") }
        return setup.transferring ? String(localized: "Switch to this iPhone") : String(localized: "Pair with Xiaomi")
    }

    private var signInTitle: String {
        if setup.lookupOnly { return String(localized: "Sign in to retrieve key") }
        return setup.transferring ? String(localized: "Sign in and check account") : String(localized: "Sign in and pair")
    }

    var body: some View {
        PairingPage(title: title, busy: setup.busy) {
            Text(setup.label).textStyle(.headline).privacySensitive()
            if let saved {
                Text("Key saved on this iPhone. Connect to check that the band accepts it.")
                Button("Continue") { done(saved) }.buttonStyle(.fbPrimary)
            } else if setup.busy {
                progress
            } else {
                if let error = setup.failure {
                    Label {
                        Text(error)
                    } icon: {
                        PixelIcon(.circleAlert)
                    }
                    .foregroundStyle(.low)
                }
                if setup.lookupOnly {
                    Text("Sign in with the same account and region you used to pair. Monoband reads your Xiaomi device list without changing the pairing. The band may still refuse a second device.")
                } else {
                    if setup.transferring {
                        Text("Use the same Xiaomi account and region as on the Mac. A new account will not work. Keep Connect new phone open on the band. After approval, choose the matching address to start pairing.")
                        Text("Switching can stop the Mac from connecting. It does not add a second simultaneous connection.")
                            .textStyle(.headline)
                    }
                    Text("Xiaomi receives the band’s Bluetooth address, serial number, model and device ID to register it. Monoband then reads your device list.")
                    Toggle("I understand this can replace the current pairing and erase data on the band.", isOn: $consent)
                        .toggleStyle(.pixel)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Footnote(String(localized: "Only the band key is kept in Keychain. Monoband does not send health history to Xiaomi."))
                PixelSelect(title: String(localized: "Xiaomi account region"), selection: $setup.region,
                            options: XiaomiRegion.allCases, label: \.title)
                    .padding(.horizontal, FBSpace.s)
                    .pixelFrame(.control)
                Button(signInTitle) {
                    start()
                }.buttonStyle(.fbPrimary).disabled(!setup.lookupOnly && !consent)
            }
        }
        .onReceive(setup.$approval) { browser = $0 != nil }
        .sheet(isPresented: $browser) {
            if let url = setup.approval { ApprovalBrowser(url: url).ignoresSafeArea() }
        }
    }

    @ViewBuilder private var progress: some View {
        Text(setup.status).fixedSize(horizontal: false, vertical: true)
        if setup.approval != nil {
            Text("Waiting for Xiaomi approval. If you only created an account or closed the page, reopen sign-in and approve this request. Return here after approval.")
            Button("Open Xiaomi sign-in") { browser = true }.buttonStyle(.fbPrimary)
        } else if let number = setup.comparison {
            Text(number).textStyle(.figureL).privacySensitive()
            Text("Confirm only if the band shows the same number.")
            Button("Numbers match") { setup.accept() }.buttonStyle(.fbPrimary)
        } else if !setup.addresses.isEmpty {
            ForEach(setup.addresses, id: \.self) { address in
                Button {
                    setup.choose(address)
                } label: {
                    VStack(spacing: FBSpace.xxs) {
                        if setup.transferring { Text("Start transfer") }
                        Text(verbatim: stride(from: 0, to: 12, by: 2).map { String(address.dropFirst($0).prefix(2)) }.joined(separator: ":"))
                            .monospacedDigit().privacySensitive()
                    }
                }.buttonStyle(.fbSecondary(fullWidth: true))
            }
        } else {
            PixelSpinner(size: 24)
        }
        Button("Stop") { setup.stop() }.buttonStyle(.fbSecondary(fullWidth: true))
    }

    private func start() {
        setup.start(prepare: { BandLink() }) { key, address, confirmed in
            let peripheral = confirmed ? setup.operation.peripheral : nil
            saved = try model.savePairing(name: setup.label, address: address, key: key, peripheral: peripheral, appDeviceID: nil)
            return String(localized: "Key saved on this iPhone. Connect to check that the band accepts it.")
        }
    }
}

struct LocalSetup: View {
    let device: BandDiscovery.Device
    let address: String?
    let done: (Band) -> Void
    @EnvironmentObject private var model: AppModel
    @StateObject private var link = BandLink()
    @State private var code = ""
    @State private var consent = false
    @State private var pending: MiBind.Bound?
    @State private var failure: String?
    @State private var saved: Band?

    var body: some View {
        PairingPage(title: String(localized: "Pair offline"), busy: link.phase.isBusy || (pending != nil && saved == nil)) {
            Text(device.name).textStyle(.headline).privacySensitive()
            if link.phase.isBusy {
                Text(link.macPairingStatus)
                Button("Stop") { link.stop() }.buttonStyle(.fbSecondary(fullWidth: true))
            } else if let saved {
                Text("Key saved on this iPhone. Connect to check that the band accepts it.")
                Button("Continue") { done(saved) }.buttonStyle(.fbPrimary)
            } else if let pending {
                Text(failure ?? "")
                Button("Save again") { save(pending) }.buttonStyle(.fbPrimary)
                FBDestructiveButton(title: String(localized: "Discard unsaved key")) { self.pending = nil }
            } else {
                if !link.macPairingStatus.isEmpty { Text(link.macPairingStatus) }
                Text("Only for bands that offer local pairing. No account or internet connection is used.")
                SecureField("Code on the band, if shown", text: $code).keyboardType(.numberPad).pixelField()
                Toggle("I understand this can replace the current pairing and erase data on the band.", isOn: $consent)
                    .toggleStyle(.pixel)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Pair offline") { start() }.buttonStyle(.fbPrimary).disabled(!consent)
            }
        }
        .onAppear { model.settingUpBand = true; model.updateHold() }
        .onDisappear {
            link.onMacBound = nil
            link.stop()
            model.settingUpBand = false
            model.updateHold()
        }
    }

    private func start() {
        let config = MiBind.Config(userID: UUID().uuidString, appDeviceID: UUID().uuidString, deviceName: "Monoband", dynamicCode: code)
        link.onMacBound = { [weak link] id, bound in
            link?.onMacBound = nil
            guard id == device.id else { return }
            save(bound)
        }
        link.pairMac(device.id, config: config, expectedAddress: address)
    }

    private func save(_ bound: MiBind.Bound) {
        do {
            saved = try model.savePairing(name: device.name, address: bound.info.mac, key: bound.authKey,
                                         peripheral: device.id, appDeviceID: bound.appDeviceID)
            pending = nil
        } catch {
            pending = bound
            failure = AppModel.PairingSaveError.storage.localizedDescription
        }
    }
}
