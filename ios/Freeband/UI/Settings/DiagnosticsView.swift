import SwiftData
import SwiftUI

/// A label with its value, inside a `ListCard`; stacks when both don't fit on a line.
struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: FBSpace.s) {
                configuration.label.foregroundStyle(.textPrimary)
                Spacer(minLength: 0)
                configuration.content.foregroundStyle(.textSecondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                configuration.label.foregroundStyle(.textPrimary)
                configuration.content.foregroundStyle(.textSecondary)
            }
        }
        .textStyle(.body)
        .settingsRowPadding()
        .accessibilityElement(children: .combine)
    }
}

extension LabeledContentStyle where Self == SettingsRowStyle {
    static var settingsRow: SettingsRowStyle { SettingsRowStyle() }
}

extension View {
    func settingsRowPadding() -> some View {
        padding(.horizontal, FBSpace.s)
            .padding(.vertical, FBSpace.xs)
            .frame(maxWidth: .infinity, minHeight: FBSize.row, alignment: .leading)
    }
}

/// Session state, the latest calibration report (with JSON export and parse-again), the band's
/// raw files (shareable) and the last session's log.
struct DiagnosticsView: View {
    @EnvironmentObject private var link: BandLink
    @State private var askingBind = false
    @State private var logLines: [String] = []
    @EnvironmentObject private var model: AppModel
    @Query(sort: \ActivityBlob.ts, order: .reverse) private var blobs: [ActivityBlob]
    @State private var share: ShareItem?
    @State private var exportError: String?

    private var busy: Bool { model.ingestBusy || link.phase.isBusy }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.l) {
                ListCard {
                    LabeledContent(String(localized: "State"), value: link.phase.label.isEmpty ? String(localized: "Idle") : link.phase.label)
                    if let outcome = link.lastOutcome {
                        PixelDivider()
                        LabeledContent(String(localized: "Last session"), value: outcome.label)
                    }
                }
                calibration
                files
                log
            }
            .labeledContentStyle(.settingsRow)
            .padding(.horizontal, FBSpace.gutter)
            .padding(.bottom, FBSpace.xl)
        }
        .fbScreen()
        .pixelNavigationBar(String(localized: "Diagnostics")) {
            if !logLines.isEmpty {
                ShareLink(item: logLines.joined(separator: "\n")) {
                    PixelIcon(.share, size: 24)
                        .frame(width: FBTokenTable.Size.minTarget, height: FBTokenTable.Size.minTarget)
                        .pixelFrame(.control)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Share log"))
            }
        }
        .onAppear { logLines = link.log.lines }
        .onReceive(link.log.$lines) { logLines = $0 }
        .sheet(item: $share) { ActivitySheet(items: $0.urls) }
        .pixelDialog(String(localized: "Ask the band how it pairs?"), isPresented: $askingBind,
                     message: String(localized: "Monoband sends the first step of pairing and stops. The answer shows in the log. On a band that is already paired this has not been tried: it should only be refused, but the band may show a pairing screen."),
                     actions: [PixelDialogAction(String(localized: "Ask")) { model.probeBindSelectedBand() }])
    }

    /// Phase 0 calibration (plan section 4): the latest per-sync report.
    private var calibration: some View {
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            SectionHeader(title: String(localized: "Calibration"))
            if let report = model.calibration {
                ListCard {
                    LabeledContent(String(localized: "Report"), value: report.generatedAt.formatted(date: .abbreviated, time: .shortened))
                    PixelDivider()
                    if let outcome = report.outcome {
                        LabeledContent(String(localized: "Outcome"), value: outcome)
                        PixelDivider()
                    }
                    LabeledContent(String(localized: "Files"), value: FBFormat.number(report.files.count))
                    PixelDivider()
                    LabeledContent(String(localized: "Checks"), value: ["pass", "warn", "fail", "skip"]
                        .compactMap { k in report.counts[k].map { "\(k) \($0)" } }.joined(separator: " · "))
                    ForEach(Array(report.checks.enumerated()), id: \.offset) { _, check in
                        PixelDivider()
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: FBSpace.xs) {
                                if check.status == .fail {
                                    PixelIcon(.circleAlert).foregroundStyle(.low).accessibilityHidden(true)
                                }
                                Text(verbatim: "\(check.status.rawValue) · \(check.name)\(check.subject.map { " \($0)" } ?? "")")
                                    .textStyle(.subhead)
                                    .foregroundStyle(.textPrimary)
                            }
                            Text(verbatim: check.detail).textStyle(.caption).foregroundStyle(.textSecondary)
                        }
                        .settingsRowPadding()
                        .accessibilityElement(children: .combine)
                    }
                }
                Button(String(localized: "Share report as JSON"), action: exportReport)
                    .buttonStyle(.fbSecondary(fullWidth: true))
            } else {
                Card {
                    Text("No report yet. After a sync, every file and its sanity checks show up here.")
                        .textStyle(.body)
                        .foregroundStyle(.textSecondary)
                }
            }
            Button(busy ? String(localized: "Working…") : String(localized: "Parse all files again")) {
                Task { await model.reparseAll() }
            }
            .buttonStyle(.fbSecondary(fullWidth: true))
            .disabled(busy)
            Button(String(localized: "Probe the band")) { model.probeSelectedBand() }
                .buttonStyle(.fbSecondary(fullWidth: true))
                .disabled(link.phase.isBusy)
            Button(String(localized: "Ask the band how it pairs")) { askingBind = true }
                .buttonStyle(.fbSecondary(fullWidth: true))
                .disabled(link.phase.isBusy)
            Footnote(exportError ?? String(localized: "Parsing again rebuilds sleep, minute data and scores from the stored raw files."))
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            SectionHeader(title: String(localized: "The band's files"))
            if blobs.isEmpty {
                Card {
                    Text("No files yet. After a sync the band's records are listed here.")
                        .textStyle(.body)
                        .foregroundStyle(.textSecondary)
                }
            } else {
                Button(String(localized: "Share raw files (\(blobs.count))")) { shareRaw() }
                    .buttonStyle(.fbSecondary(fullWidth: true))
                ListCard {
                    ForEach(Array(blobs.prefix(60).enumerated()), id: \.element.id) { i, blob in
                        if i > 0 { PixelDivider() }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(blob.kindLabel).textStyle(.body).foregroundStyle(.textPrimary)
                            Text(verbatim: "\(blob.ts.formatted(date: .abbreviated, time: .shortened)) · \(blob.data.count.formatted(.byteCount(style: .file))) · \(blob.parseStatus)\(blob.parseNote.map { " · \($0)" } ?? "")")
                                .textStyle(.caption)
                                .foregroundStyle(.textSecondary)
                        }
                        .settingsRowPadding()
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            Footnote(String(localized: "Raw files can be shared to check the file formats. They contain your health data."))
        }
    }

    private var log: some View {
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            SectionHeader(title: String(localized: "Log"))
            Card {
                if logLines.isEmpty {
                    Text("No session yet.").textStyle(.body).foregroundStyle(.textSecondary)
                } else {
                    LazyVStack(alignment: .leading, spacing: FBSpace.xs) {
                        ForEach(Array(logLines.enumerated()), id: \.offset) { entry in
                            Text(verbatim: entry.element)
                                .textStyle(.caption)
                                .foregroundStyle(.textBody)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func exportReport() {
        do {
            if let url = try model.exportCalibration() { share = ShareItem(urls: [url]) }
            exportError = nil
        } catch {
            exportError = String(localized: "Couldn't write the report: \(error.localizedDescription)")
        }
    }

    /// Writes every stored file as <type-subtype-detail-vN>_<id>.bin into a temporary folder.
    private func shareRaw() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("monoband-raw", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let urls = blobs.compactMap { blob -> URL? in
            let url = folder.appendingPathComponent("\(blob.type)-\(blob.subtype)-\(blob.detailType)-v\(blob.version)_\(blob.fileID).bin")
            return (try? blob.data.write(to: url, options: .completeFileProtection)) != nil ? url : nil
        }
        if !urls.isEmpty { share = ShareItem(urls: urls) }
    }
}

/// Version, privacy, the first-run again, and the trademark note.
struct AboutView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("onboarded") private var onboarded = true
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: FBSpace.l) {
                ListCard {
                    ListRow(title: String(localized: "Version"), value: Payload.appVersion, accessory: .none)
                    Button { openURL(AppModel.siteURL.appendingPathComponent("privacy")) } label: {
                        ListRow(title: String(localized: "Privacy"), icon: nil)
                    }
                    .buttonStyle(.fbRow)
                    Button { onboarded = false } label: {
                        ListRow(title: String(localized: "Show the first-run steps again"), showsDivider: false)
                    }
                    .buttonStyle(.fbRow)
                }
                Footnote(String(localized: "Monoband is an independent project, not affiliated with Xiaomi. Xiaomi, Mi Band and Mi Fitness are trademarks of Xiaomi Inc."))
            }
            .padding(.horizontal, FBSpace.gutter)
            .padding(.bottom, FBSpace.xl)
        }
        .fbScreen()
        .pixelNavigationBar(String(localized: "About"))
    }
}
