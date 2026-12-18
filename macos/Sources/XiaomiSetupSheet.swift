import CoreImage
import SwiftUI

struct XiaomiSetupSheet: View {
    @ObservedObject var setup: XiaomiSetup
    let start: () -> Void
    let close: () -> Void
    @State private var consent = false

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpace.s) {
            Text("Pair with Xiaomi").font(.fb(MacType.title))
            Text(setup.label).font(.fb(MacType.button))
            if let done = setup.completion {
                Text(done)
            } else if setup.busy {
                HStack { ProgressView().controlSize(.small); Text(setup.status) }
                if let url = setup.approval {
                    if let image = Self.qr(url) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .frame(width: 186, height: 186).padding(12).background(.white)
                            .frame(maxWidth: .infinity).privacySensitive()
                        Text("Scan with your phone’s camera. Sign in only on Xiaomi’s site. Don’t share this code.")
                    }
                    Link("Open Xiaomi sign-in in your browser", destination: url)
                }
                if let code = setup.comparison {
                    Text(code).font(.largeTitle.monospacedDigit()).privacySensitive()
                    Text("Only continue if the numbers on the band and Mac match.")
                    Button("Numbers match") { setup.accept() }.buttonStyle(.macPrimary)
                }
            } else {
                if let failure = setup.failure {
                    Text(failure).foregroundStyle(MacColor.low)
                }
                if !setup.lookupOnly {
                    Text("For a new or reset band that reports SERVER_PSK. This experimental setup requires Internet and a Xiaomi account, not Mi Fitness.")
                    Text("Xiaomi receives the band’s address, serial number, model and device ID and registers it to your account. Freeband reads the account’s device list to find this band’s key. Only the band key is saved in Keychain. Health history stays on this Mac.")
                    Toggle("I authorize Xiaomi pairing. It can replace an existing pairing and erase data on the band.", isOn: $consent)
                }
                Picker("Xiaomi account region", selection: $setup.region) {
                    ForEach(XiaomiRegion.allCases, id: \.self) { region in Text(region.title).tag(region) }
                }
            }
            Divider()
            HStack {
                Button(setup.busy ? "Stop" : "Close") {
                    if setup.busy { setup.stop() } else { close() }
                }.buttonStyle(.macSecondary)
                Spacer()
                if !setup.busy && setup.completion == nil {
                    Button(setup.lookupOnly ? "Sign in to retrieve key" : "Sign in and pair", action: start)
                        .buttonStyle(.macPrimary).disabled(!consent)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(MacSpace.l).frame(width: 480)
        .interactiveDismissDisabled()
    }

    private static func qr(_ url: URL) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}
