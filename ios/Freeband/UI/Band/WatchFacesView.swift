import SwiftData
import SwiftUI

struct WatchFacesView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var link: BandLink
    @Query private var matches: [Band]
    let bandID: UUID
    @State private var photos = false

    init(bandID: UUID) {
        self.bandID = bandID
        _matches = Query(filter: #Predicate<Band> { $0.id == bandID })
    }

    private var applying: WatchFaceInstall? {
        link.bandID == bandID && link.phase.isBusy ? link.purpose.face : nil
    }

    private var status: String? {
        if applying != nil { return link.faceProgress?.status ?? link.phase.label }
        if model.isDemo { return String(localized: "Preview only in demo mode.") }
        return model.watchFaceResult[bandID]
    }

    var body: some View {
        ScrollView {
            if let band = matches.first {
                VStack(spacing: FBSpace.m) {
                    Text("Band 10 Pro · 336 × 480")
                        .textStyle(.subhead)
                        .foregroundStyle(.textSecondary)
                    SegmentedPicker(String(localized: "Watch faces"), selection: $photos, options: [false, true]) {
                        $0 ? String(localized: "My photos") : String(localized: "Built-in")
                    }
                    .disabled(applying != nil)
                    let canApply = !model.isDemo && !model.settingUpBand && !link.phase.isBusy
                    if photos {
                        PhotoFacesView(canApply: canApply, applying: applying, status: status,
                                       percent: link.faceProgress?.percent,
                                       apply: { model.start(band, .watchFace($0)) }, stop: model.stop)
                    } else {
                        FaceGallery(canApply: canApply,
                                    applying: PixelFace.allCases.first { $0.id == applying?.id },
                                    status: status, percent: link.faceProgress?.percent,
                                    apply: { model.start(band, .watchFace($0.install)) }, stop: model.stop)
                    }
                }
                .padding(.horizontal, FBSpace.gutter)
                .padding(.vertical, FBSpace.m)
                .containerRelativeFrame(.horizontal)
            }
        }
        .fbScreen()
        .onChange(of: applying?.id, initial: true) { _, id in
            if let id { photos = !PixelFace.allCases.contains { $0.id == id } }
        }
        .navigationTitle(String(localized: "Watch faces"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
