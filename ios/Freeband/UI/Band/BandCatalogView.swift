import SwiftData
import SwiftUI

struct BandCatalogView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var link: BandLink
    @Query private var matches: [Band]
    let bandID: UUID
    let catalog: BandCatalog
    @State private var photos = false
    @State private var confirmingSetup = false
    @State private var diagnostics = false
    @State private var confirmingRestore = false
    private static let setup: WatchFaceInstall? = {
        guard let url = Bundle.main.url(forResource: "MinutapeSetup", withExtension: "face"),
              let data = try? Data(contentsOf: url) else { return nil }
        return TimerSetup.bundled(data)
    }()

    init(bandID: UUID, catalog: BandCatalog) {
        self.catalog = catalog
        self.bandID = bandID
        _matches = Query(filter: #Predicate<Band> { $0.id == bandID })
    }

    private var applying: WatchFaceInstall? {
        guard link.bandID == bandID, link.phase.isBusy, let face = link.purpose.face,
              link.purpose.catalog == catalog else { return nil }
        return face
    }

    private var managing: Bool {
        guard catalog == .nativeApps, link.bandID == bandID, link.phase.isBusy,
              case .inventory = link.purpose else { return false }
        return true
    }

    private var status: String? {
        if applying != nil || managing { return link.faceProgress?.status ?? link.phase.label }
        if model.isDemo { return String(localized: "Preview only in demo mode.") }
        return catalog == .watchFaces ? model.faceResults[bandID] : model.inventoryResults[bandID]
    }

    var body: some View {
        ScrollView {
            if let band = matches.first {
                VStack(spacing: FBSpace.m) {
                    Text("Band 10 Pro · 336 × 480")
                        .textStyle(.subhead)
                        .foregroundStyle(.textSecondary)
                    if catalog == .watchFaces {
                        SegmentedPicker(String(localized: "Watch faces"), selection: $photos, options: [false, true]) {
                            $0 ? String(localized: "My photos") : String(localized: "Built-in")
                        }
                        .disabled(applying != nil)
                    }
                    let canApply = !model.isDemo && !model.settingUpBand && !link.phase.isBusy
                    if catalog == .nativeApps {
                        if let package = Self.setup, let timer = package.setup {
                            let inventory = model.inventories[bandID]
                            Text("Minutape · \(TimerSetup.minutapeVersion)").textStyle(.headline)
                            Footnote(String(localized: "Global 3.201.026 only. Open the 25 icon from Apps. The finish alert can vibrate in Quiet, Sleep or Mute mode."))
                            if inventory == nil && model.pendingSetup[bandID] == nil && !managing && applying == nil {
                                Footnote(String(localized: "After a reboot, refresh the list to restore Minutape from the saved installer."))
                            }
                            if applying != nil {
                                if let percent = link.faceProgress?.percent, percent > 0 {
                                    PixelProgressBar(value: Double(percent) / 100)
                                }
                            } else if !managing, let receipt = model.pendingSetup[bandID] {
                                Footnote(String(localized: "Once the app opens, return to \(receipt.clock.name). Keep the installer in one clock slot for the next reboot."))
                                Button("Finish setup and keep installer") {
                                    model.start(band, .inventory(.finishSetup(receipt)))
                                }
                                .buttonStyle(.fbPrimary)
                                .disabled(!canApply)
                            } else if !managing, let pair = inventory?.savedSetup(for: timer) {
                                Footnote(String(localized: "The installer is saved, not the running app. After a reboot, reopen it here or hold the clock on the band and select Minutape Installer."))
                                Button("Restore Minutape") { confirmingRestore = true }
                                    .buttonStyle(.fbPrimary)
                                    .disabled(!canApply)
                                    .pixelDialog(String(localized: "Restore Minutape?"), isPresented: $confirmingRestore,
                                                 message: String(localized: "Only after a reboot. This opens the saved installer without an upload. Tap Install once on the band. Loading twice can crash it."),
                                                 actions: [PixelDialogAction(String(localized: "I rebooted the band · Continue")) {
                                                     if canApply { model.start(band, .inventory(.reopenSetup(pair))) }
                                                 }])
                            } else if !managing, inventory?.installerActive == true {
                                Footnote(String(localized: "An installer is open. Check Apps on the band before returning to your clock. Do not load twice."))
                            } else if !managing {
                                Button("Set up \(timer.appName)") { confirmingSetup = true }
                                    .buttonStyle(.fbPrimary)
                                    .disabled(!canApply)
                                    .pixelDialog(String(localized: "Set up \(timer.appName)?"), isPresented: $confirmingSetup,
                                                 message: String(localized: "Switch to a regular clock and reboot the band first. Loading twice can crash it. Tap Install on the band only once. After a reboot you may need to load the app again."),
                                                 actions: [PixelDialogAction(String(localized: "I rebooted the band · Continue")) {
                                                     if canApply { model.start(band, .watchFace(package)) }
                                                 }])
                            }
                        } else {
                            Footnote(String(localized: "App setup is unavailable in this build."))
                        }
                        BandInventoryView(
                            inventory: model.inventories[bandID], canManage: canApply, busy: managing || applying != nil,
                            status: status, request: { model.start(band, .inventory($0)) }, stop: model.stop
                        )
                        if !managing && applying == nil {
                            diagnosticsSection(band, canApply: canApply)
                        }
                    } else if photos {
                        PhotoFacesView(canApply: canApply, applying: applying, status: status,
                                       percent: link.faceProgress?.percent,
                                       apply: { model.start(band, .watchFace($0)) }, stop: model.stop)
                    } else {
                        FaceGallery(canApply: canApply,
                                    applying: applying?.builtIn,
                                    status: status, percent: link.faceProgress?.percent,
                                    apply: { model.start(band, .watchFace($0)) }, stop: model.stop)
                    }
                }
                .padding(.horizontal, FBSpace.gutter)
                .padding(.vertical, FBSpace.m)
                .containerRelativeFrame(.horizontal)
            }
        }
        .fbScreen()
        .onChange(of: applying?.id, initial: true) { _, _ in
            if catalog == .watchFaces, let applying {
                photos = applying.builtIn == nil
            }
        }
        .pixelNavigationBar(catalog == .nativeApps ? String(localized: "Native apps") : String(localized: "Watch faces"))
    }

    private func diagnosticsSection(_ band: Band, canApply: Bool) -> some View {
        VStack(alignment: .leading, spacing: FBSpace.xs) {
            Button { diagnostics.toggle() } label: {
                HStack(spacing: FBSpace.s) {
                    Text("Quick App diagnostics")
                        .textStyle(.body)
                        .foregroundStyle(.textPrimary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    PixelIcon(diagnostics ? .chevronUp : .chevronDown)
                        .foregroundStyle(.textSecondary)
                }
                .frame(minHeight: FBSize.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(diagnostics ? String(localized: "Shown") : String(localized: "Hidden"))
            if diagnostics {
                Button("Check Quick Apps") { model.start(band, .inventory(.checkQuickApps)) }
                    .buttonStyle(.fbSecondary(fullWidth: true))
                    .disabled(!canApply)
            }
        }
    }
}
