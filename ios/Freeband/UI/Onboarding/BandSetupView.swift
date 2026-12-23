import SwiftUI

struct BandSetupView: View {
    let done: ([Band], UUID?) -> Void
    @EnvironmentObject private var model: AppModel
    @StateObject private var discovery = BandDiscovery()
    @State private var camera = false
    @State private var folder = false
    @State private var searching = false
    @State private var address: String?
    @State private var unidentifiedQR = false
    @State private var selected: BandDiscovery.Device?
    @State private var setup: XiaomiSetup?
    @State private var completed: Band?
    @State private var offline = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.m) {
                if model.isDemo {
                    Text("Leave demo mode to add a real band.")
                } else if let device = selected {
                    actions(device)
                } else if searching {
                    nearby
                } else {
                    options
                }
            }
            .textStyle(.body)
            .foregroundStyle(.textPrimary)
            .id(selected?.id)
            .padding(FBSpace.gutter)
            .containerRelativeFrame(.horizontal, alignment: .leading)
        }
        .id(searching)
        .sheet(isPresented: $camera) {
            BandCamera { payload in
                camera = false
                search(qr: payload)
            } cancel: { camera = false }
            .presentationCornerRadius(0)
            .presentationBackground(PixelColor.paper)
        }
        .sheet(isPresented: $folder) {
            VStack(spacing: 0) {
                SheetHeader(title: String(localized: "Import from Mi Fitness"))
                KeyImportStep { bands in folder = false; done(bands, nil) }
            }.fbSheet(.form)
        }
        .sheet(item: $setup, onDismiss: finishSetup) { owner in
            PhoneXiaomiSetup(setup: owner) { band in
                completed = band
                setup = nil
            }
        }
        .sheet(isPresented: $offline) {
            if let selected {
                LocalSetup(device: selected, address: address ?? selected.address) { band in
                    offline = false
                    done([band], selected.id)
                }
            }
        }
        .onDisappear { discovery.stop() }
    }

    private var options: some View {
        Group {
            StepTitle(text: String(localized: "Add your band"))
            Text("Scan the band’s QR code or find it nearby. Then choose first setup or switch from another device.")
                .textStyle(.body).foregroundStyle(.textBody)
            Button { camera = true } label: {
                Label { Text("Scan band QR code") } icon: { PixelIcon(.scanQrCode) }
            }.buttonStyle(.fbPrimary)
            Button { search(qr: nil) } label: {
                Label { Text("Find with Bluetooth") } icon: { PixelIcon(.radioTower) }
            }.buttonStyle(.fbSecondary(fullWidth: true))
            PixelDivider()
            SectionHeader(title: String(localized: "Already paired?"))
            Footnote(String(localized: "Use the same Xiaomi account and region as on your Mac. This only retrieves the existing key. It does not pair again."))
            Button("Use existing pairing") { recover() }.buttonStyle(.fbSecondary(fullWidth: true))
            Button("Import from Mi Fitness") { folder = true }.buttonStyle(.fbTertiary(fullWidth: true))
        }
    }

    private func search(qr: String?) {
        address = qr.flatMap(BandQR.address)
        unidentifiedQR = qr?.isEmpty == false && address == nil
        selected = nil
        searching = true
        discovery.start(address: address)
    }

    private func begin(_ operation: XiaomiSetup.Operation) {
        model.settingUpBand = true
        model.updateHold()
        setup = XiaomiSetup(label: selected?.name ?? String(localized: "Xiaomi band"), operation: operation)
    }

    private func finishSetup() {
        model.settingUpBand = false
        model.updateHold()
        if let completed {
            self.completed = nil
            done([completed], selected?.id)
        }
    }

    private func recover() {
        let mac = address ?? selected?.address
        begin(.retrieve(mac))
    }

    private var nearby: some View {
        Group {
            PixelArrowButton(direction: .back, label: String(localized: "Back")) { discovery.stop(); searching = false; address = nil }
            StepTitle(text: String(localized: "Nearby bands"))
            if let address {
                Text("Scanned ID: \(String(address.suffix(4)))").privacySensitive()
                Footnote(String(localized: "Select your band. If it hides its address, Monoband checks it during setup."))
            } else if unidentifiedQR {
                Text("This QR code has no supported band address. Choose your band by Bluetooth instead.")
            }
            Footnote(String(localized: "Scanning does not start pairing. Tap your band, then choose Switch to this iPhone if the band shows Connect new phone."))
            Footnote(discovery.status)
            ForEach(discovery.devices) { device in
                Button {
                    discovery.stop()
                    selected = device
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: FBSpace.xs) {
                            Text(device.name).textStyle(.headline).fixedSize(horizontal: false, vertical: true)
                            if let signal = device.signal { Text(verbatim: "\(signal) dBm").textStyle(.caption) }
                        }
                        Spacer()
                        PixelIcon(.chevronRight)
                    }.padding().pixelFrame(.card)
                }.buttonStyle(.plain).privacySensitive()
            }
            Button("Search again") { discovery.start(address: address) }.buttonStyle(.fbSecondary(fullWidth: true))
        }
    }

    @ViewBuilder private func actions(_ device: BandDiscovery.Device) -> some View {
        PixelArrowButton(direction: .back, label: String(localized: "Back")) { selected = nil; discovery.start(address: address) }
        StepTitle(text: device.name).privacySensitive()
        Button("Switch to this iPhone") {
            begin(.transfer(device.id, expectedAddress: address ?? device.address))
        }.buttonStyle(.fbPrimary)
        Footnote(String(localized: "For Connect new phone on the band. This may replace the Mac pairing."))
        Button("Use existing pairing") { recover() }.buttonStyle(.fbSecondary(fullWidth: true))
        Footnote(String(localized: "Read the key without switching devices. This will not start pairing on the band."))
        PixelDivider()
        SectionHeader(title: String(localized: "New or reset band"))
        Button("Pair with Xiaomi") {
            begin(.pair(device.id, expectedAddress: address ?? device.address))
        }.buttonStyle(.fbSecondary(fullWidth: true))
        Footnote(String(localized: "Band 10 Pro requires Xiaomi authorization for first setup. Other bands may support offline pairing."))
        Button("Pair offline") { offline = true }.buttonStyle(.fbSecondary(fullWidth: true))
    }
}
