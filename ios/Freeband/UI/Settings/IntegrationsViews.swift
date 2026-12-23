import AppIntents
import SwiftData
import SwiftUI
import UIKit

/// Up to five signed https endpoints that get each sync's data.
struct WebhooksView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.modelContext) private var context
    @Query(sort: \Webhook.createdAt) private var hooks: [Webhook]
    @State private var newURL = ""
    @State private var urlError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.l) {
                Text("After every sync Monoband sends that sync's data to these addresses as JSON. Requests are signed; check them with the secret on the receiving side.")
                    .textStyle(.subhead)
                    .foregroundStyle(.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(hooks) { hook in
                    card(hook)
                }
                VStack(alignment: .leading, spacing: FBSpace.xs) {
                    SectionHeader(title: String(localized: "New address"))
                    TextField("https://", text: $newURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .pixelField()
                    Button(String(localized: "Add webhook")) { add() }
                        .buttonStyle(.fbSecondary(fullWidth: true))
                        .disabled(newURL.isEmpty || hooks.count >= 5)
                    Footnote(urlError ?? String(localized: "Up to 5 addresses, https:// only. The signature format is in the API docs (Web access › Open API docs)."))
                }
            }
            .padding(.horizontal, FBSpace.gutter)
            .padding(.bottom, FBSpace.xl)
        }
        .fbScreen()
        .pixelNavigationBar(String(localized: "Webhooks"))
    }

    private func card(_ hook: Webhook) -> some View {
        ListCard {
            Toggle(isOn: Binding(get: { hook.enabled }, set: { hook.enabled = $0; try? context.save() })) {
                Text(hook.url).lineLimit(2).textStyle(.subhead).foregroundStyle(.textPrimary)
            }
            .toggleStyle(.pixel)
            .settingsRowPadding()
            PixelDivider()
            HStack(spacing: FBSpace.s) {
                Text("Secret")
                    .textStyle(.body)
                    .foregroundStyle(.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(String(localized: "Copy")) { UIPasteboard.general.string = hook.secret }
                    .buttonStyle(.pixel)
            }
            .settingsRowPadding()
            if let status = hook.lastStatus, let at = hook.lastAt {
                PixelDivider()
                LabeledContent(String(localized: "Last delivery"), value: "\(status), \(FBFormat.time(at))")
                    .labeledContentStyle(.settingsRow)
            }
            PixelDivider()
            VStack(spacing: FBSpace.xs) {
                Button(String(localized: "Send a test")) { Task { await model.ping(hook) } }
                    .buttonStyle(.pixel(.secondary, fullWidth: true))
                Button(String(localized: "Delete webhook"), role: .destructive) {
                    context.delete(hook)
                    try? context.save()
                }
                .buttonStyle(.pixel(.destructive, fullWidth: true))
            }
            .settingsRowPadding()
        }
    }

    private func add() {
        let trimmed = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), url.scheme == "https", url.host != nil else {
            urlError = String(localized: "The address must start with https:// and include a domain.")
            return
        }
        context.insert(Webhook(url: url.absoluteString, secret: WebhookSender.newSecret()))
        try? context.save()
        newURL = ""
        urlError = nil
    }
}

/// What Siri and Shortcuts can do with Freeband.
struct ShortcutsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.l) {
                ListCard {
                    ListRow(title: String(localized: "Find band"), subtitle: String(localized: "“Find my band with Monoband”"),
                            icon: .vibrate, accessory: .none)
                    ListRow(title: String(localized: "Send to band"), subtitle: String(localized: "“Send a message to my band with Monoband”"),
                            icon: .messageSquareText, accessory: .none)
                    ListRow(title: String(localized: "Sync band"), subtitle: String(localized: "“Sync my band with Monoband”"),
                            icon: .refreshCw, accessory: .none, showsDivider: false)
                }
                Footnote(String(localized: "Shortcuts open Monoband for a moment: the band only talks to the app while it runs."))
                ShortcutsLink()
                    .shortcutsLinkStyle(.automaticOutline)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, FBSpace.gutter)
            .padding(.bottom, FBSpace.xl)
        }
        .fbScreen()
        .pixelNavigationBar(String(localized: "Shortcuts & Siri"))
    }
}
