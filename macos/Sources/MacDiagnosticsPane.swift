import AppKit
import SwiftUI

/// The state of the app in words, safe to share: no log, no packet, no identifier, name or key.
struct MacDiagnosticsPane: View {
    @ObservedObject var model: MacAppModel
    let band: MacAppModel.SavedBand

    @State private var copied = false

    var body: some View {
        let lines = model.diagnostics(for: band.id)
        MacCard(title: "State", systemImage: "stethoscope",
                note: "Counts, codes, the model and the firmware. No identifier, name, key, packet or log line is in this text.") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.fb(MacType.subhead))
                        .foregroundStyle(MacColor.textBody)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: MacSpace.s) {
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
                    copied = true
                }
                .buttonStyle(.macSecondary)
                if copied {
                    Text("Copied")
                        .font(.fb(MacType.caption))
                        .foregroundStyle(MacColor.textSecondary)
                }
            }
        }
        .onChange(of: lines) { copied = false }
        MacCard(title: "Where things are kept", systemImage: "internaldrive",
                note: "All of it on this Mac. Freeband for Mac makes no network connection.") {
            MacText("Keys: the login Keychain, one entry for each band.")
            MacText("History: Library/Application Support/Freeband/History.store in your home folder. Export in History writes a JSON file where you choose.")
            MacText("The list of bands, their names and the identity this Mac uses in a pairing: this app's preferences.")
        }
    }
}
