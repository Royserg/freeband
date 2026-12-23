import CoreImage
import SwiftUI

struct XiaomiSetupSheet: View {
    @ObservedObject var setup: XiaomiSetup
    let start: () -> Void
    let close: () -> Void
    @State private var consent = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: MacSpace.s) {
            Text("Pair with Xiaomi")
                .font(.pixel(MacType.title))
                .accessibilityAddTraits(.isHeader)
            Text(setup.label).font(.pixel(MacType.button))
            if let done = setup.completion {
                Text(done)
            } else if setup.busy {
                HStack(spacing: 8) { PixelSpinner(); Text(setup.status) }
                if let url = setup.approval {
                    if let image = Self.qr(url) {
                        Image(decorative: image, scale: 1).interpolation(.none).resizable()
                            .frame(width: 186, height: 186).padding(12).background(.white)
                            .frame(maxWidth: .infinity).privacySensitive()
                        Text("Scan with your phone’s camera. Sign in only on Xiaomi’s site. Don’t share this code.")
                    }
                    Button("Open Xiaomi sign-in in your browser") { openURL(url) }
                        .buttonStyle(.macSecondary)
                        .accessibilityAddTraits(.isLink)
                }
                if let code = setup.comparison {
                    Text(code).font(.pixel(MacType.figureL)).privacySensitive()
                    Text("Only continue if the numbers on the band and Mac match.")
                    Button("Numbers match") { setup.accept() }.buttonStyle(.macPrimary)
                }
            } else {
                if let failure = setup.failure {
                    MacBanner(tone: .error, text: failure)
                }
                if !setup.lookupOnly {
                    Text("For a new or reset band that reports SERVER_PSK. This experimental setup requires Internet and a Xiaomi account, not Mi Fitness.")
                    Text("Xiaomi receives the band’s address, serial number, model and device ID and registers it to your account. Monoband reads the account’s device list to find this band’s key. Only the band key is saved in Keychain. Health history stays on this Mac.")
                    Toggle("I authorize Xiaomi pairing. It can replace an existing pairing and erase data on the band.", isOn: $consent)
                        .toggleStyle(.pixel)
                }
                PixelSelect(title: "Xiaomi account region", selection: $setup.region,
                            options: XiaomiRegion.allCases) { $0.title }
                    .padding(.horizontal, 12)
                    .pixelFrame(.control)
            }
            PixelDivider()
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
        .font(.pixel(MacType.subhead))
        .foregroundStyle(PixelColor.ink)
        .background(PixelColor.paper)
        .interactiveDismissDisabled()
    }

    private static func qr(_ url: URL) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(url.absoluteString.utf8), forKey: "inputMessage")
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}
