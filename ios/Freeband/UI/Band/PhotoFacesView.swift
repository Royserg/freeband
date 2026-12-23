import PhotosUI
import SwiftUI

struct PhotoFacesView: View {
    let canApply: Bool
    let applying: WatchFaceInstall?
    let status: String?
    let percent: Int?
    let apply: (WatchFaceInstall) -> Void
    let stop: () -> Void

    @State private var pickerItem: PhotosPickerItem?
    @State private var editor: PhotoDesign?
    @State private var ids: [String] = []
    @State private var selection: String?
    @State private var selected: PhotoDesign?
    @State private var face: PhotoFace?
    @State private var removing = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: FBSpace.m) {
            if let applying {
                FaceActions(title: applying.title, canApply: false, applying: true, status: status,
                            percent: percent, apply: applySelected, stop: stop)
            } else {
                if let selected, let face, selected.id == selection {
                    PhotoDisplay(face: face).frame(maxWidth: 196)
                    if selected.settings.layout.hasReadings { ExampleReadings() }
                    FaceActions(title: selected.title, canApply: canApply, applying: false, status: status,
                                percent: nil, apply: applySelected, stop: stop)
                    HStack(spacing: FBSpace.s) {
                        Button("Edit a copy") { editor = selected }
                            .buttonStyle(.fbSecondary(fullWidth: true))
                        Button("Remove from iPhone") { removing = true }
                            .buttonStyle(.fbDestructive(fullWidth: true))
                    }
                    .pixelDialog(String(localized: "Remove this design?"), isPresented: $removing,
                                 message: String(localized: "The photo in Photos and the copy on the band will stay."),
                                 actions: [PixelDialogAction(String(localized: "Remove"), role: .destructive) {
                                     Task { await remove(selected.id) }
                                 }])
                } else if selection != nil && error == nil {
                    PixelSpinner(size: 24)
                } else if ids.isEmpty {
                    PixelIcon(.image, size: 48)
                        .foregroundStyle(.textSecondary).padding(.top, FBSpace.l)
                        .accessibilityHidden(true)
                    Text("Use just a photo, or add a clock and readings.")
                        .textStyle(.body).multilineTextAlignment(.center)
                }
                PhotosPicker(selection: $pickerItem, matching: .images, preferredItemEncoding: .current) {
                    Label {
                        Text("Choose photo")
                    } icon: {
                        PixelIcon(.plus)
                    }
                }
                .buttonStyle(.fbSecondary(fullWidth: true))
                .disabled(pickerItem != nil)
                if pickerItem != nil { PixelSpinner(size: 24) }
                if let error { Text(error).textStyle(.subhead).foregroundStyle(.textSecondary) }
                if !ids.isEmpty {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 8)], spacing: 12) {
                        ForEach(ids, id: \.self) { id in
                            Button { selection = id } label: {
                                PhotoThumbnail(id: id)
                                    .padding(6)
                                    .pixelFrame(.card, fill: id == selection ? PixelColor.action : nil,
                                                line: id == selection ? nil : PixelColor.line)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Photo \(String(id.suffix(4)))"))
                            .accessibilityAddTraits(id == selection ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .task {
            do {
                ids = try await PhotoLibrary.shared.designs()
                selection = ids.first { PhotoDesign.bandID($0) == applying?.id } ?? ids.first
            } catch { self.error = String(localized: "Could not open saved designs.") }
        }
        .task(id: selection) {
            guard let selection else { return }
            error = nil
            do {
                let design = try await PhotoLibrary.shared.read(selection)
                let rendered = try await design.settings.render(design.source)
                guard !Task.isCancelled else { return }
                selected = design
                face = rendered
            } catch {
                if !Task.isCancelled { self.error = String(localized: "Could not open this design.") }
            }
        }
        .task(id: pickerItem) {
            guard let pickerItem else { return }
            defer { if !Task.isCancelled { self.pickerItem = nil } }
            do {
                guard let data = try await pickerItem.loadTransferable(type: Data.self) else { throw CocoaError(.fileReadCorruptFile) }
                let design = try await PhotoLibrary.shared.create(data)
                guard !Task.isCancelled else { return }
                error = nil
                editor = design
            } catch {
                if !Task.isCancelled { self.error = String(localized: "Could not load this photo. Choose another image.") }
            }
        }
        .sheet(item: $editor) { design in
            PhotoEditor(design: design) { id in
                ids.insert(id, at: 0)
                selection = id
                editor = nil
            }.fbSheet(.form)
        }
    }

    private func applySelected() {
        guard canApply, let selected, selected.id == selection, let face else { return }
        apply(face.install(id: PhotoDesign.bandID(selected.id), title: selected.title))
    }

    private func remove(_ id: String) async {
        do {
            try await PhotoLibrary.shared.remove(id)
            ids.removeAll { $0 == id }
            selected = nil
            face = nil
            selection = ids.first
        } catch { self.error = String(localized: "Could not remove this design.") }
    }
}

private struct PhotoThumbnail: View {
    let id: String
    @State private var thumbnail: CGImage?

    var body: some View {
        Color.black.aspectRatio(0.7, contentMode: .fit)
            .overlay {
                if let thumbnail { Image(decorative: thumbnail, scale: 1).resizable() }
                else { PixelIcon(.image, size: 24).foregroundStyle(.white) }
            }
            .clipShape(PixelRectangle.card)
            .task(id: id) {
                guard let design = try? await PhotoLibrary.shared.read(id),
                      let face = try? await design.settings.render(design.source), !Task.isCancelled else { return }
                thumbnail = PhotoDesign.image(face, at: .now)
            }
    }
}

private struct PhotoDisplay: View {
    let face: PhotoFace

    var body: some View {
        TimelineView(.everyMinute) { clock in
            Color.black.aspectRatio(0.7, contentMode: .fit)
                .overlay {
                    if let image = PhotoDesign.image(face, at: clock.date) {
                        Image(decorative: image, scale: 1).resizable()
                    }
                }
                .clipShape(PixelRectangle(radius: 28))
                .overlay(PixelRectangle(radius: 28).border().fill(PixelColor.line, style: FillStyle(eoFill: true)))
        }
        .accessibilityLabel("Watch face preview")
    }
}

private struct ExampleReadings: View {
    var body: some View {
        Text("Steps, heart rate and battery are examples here. The watch face uses the band’s readings.")
            .textStyle(.subhead).foregroundStyle(.textSecondary).multilineTextAlignment(.center)
    }
}

private struct PhotoEditor: View {
    let design: PhotoDesign
    let saved: (String) -> Void
    @State private var settings: PhotoSettings
    @State private var rendered: PhotoSettings?
    @State private var background: PixelFaceFile.Image?
    @State private var lastPositions: [PhotoFace.Item: PhotoFace.Point] = [:]
    @GestureState private var moving: PhotoFace.Item?
    @State private var origin: PhotoFace.Point?
    @State private var saving = false
    @State private var error: String?
    @State private var startOffset: CGSize?
    @State private var startZoom: CGFloat?
    @Environment(\.dismiss) private var dismiss

    init(design: PhotoDesign, saved: @escaping (String) -> Void) {
        self.design = design
        self.saved = saved
        _settings = State(initialValue: design.settings)
    }

    var body: some View {
        VStack(spacing: FBSpace.xs) {
            SheetHeader(title: String(localized: "Photo face")) { dismiss() }
            GeometryReader { bounds in
                let width = min(bounds.size.width, bounds.size.height * 0.7)
                ZStack {
                    if let background {
                        PhotoDisplay(face: PhotoFace(background: background, layout: settings.layout))
                    } else { PixelSpinner(size: 24) }
                }
                .frame(width: width, height: width / 0.7)
                .contentShape(Rectangle())
                .gesture(drag(width: width).simultaneously(with: magnify))
                .overlay {
                    ForEach(PhotoFace.Item.allCases, id: \.self) { item in
                        if let point = settings.layout.centers[item] {
                            handle(item, point: point, scale: width / CGFloat(PixelFace.width))
                        }
                    }
                }
                .coordinateSpace(name: "faceCanvas")
                .onChange(of: moving) { _, item in
                    if item == nil { origin = nil }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(minHeight: 140, idealHeight: 260, maxHeight: 290)
            .layoutPriority(1)
            HStack(spacing: FBSpace.s) {
                PixelIcon(.zoomOut, size: 24)
                    .foregroundStyle(.textSecondary)
                    .accessibilityHidden(true)
                PixelZoomSlider(value: Binding(get: { settings.crop.zoom }, set: zoom), range: 1...4)
                Button("Reset") { settings.crop = PhotoCrop() }
                    .buttonStyle(.fbSecondary)
            }.padding(.horizontal, FBSpace.gutter)
            ScrollView {
                VStack(spacing: FBSpace.s) {
                    Text(settings.layout.centers.isEmpty
                         ? String(localized: "Drag the photo to frame it. Pinch to zoom.")
                         : String(localized: "Drag a handle to move its widget."))
                        .textStyle(.subhead).foregroundStyle(.textSecondary)
                    SegmentedPicker(String(localized: "Filter"), selection: $settings.filter,
                                    options: PhotoFace.Filter.allCases) { $0.label }
                    HStack {
                        Text("Widgets").textStyle(.headline)
                        Spacer()
                        Button("Photo only") {
                            lastPositions.merge(settings.layout.centers) { _, current in current }
                            settings.layout = PhotoFace.Layout()
                        }
                        .buttonStyle(.fbSecondary)
                        .disabled(settings.layout.centers.isEmpty)
                    }.padding(.top, FBSpace.xs)
                    ListCard {
                        ForEach(PhotoFace.Item.allCases, id: \.self) { item in
                            if item != .clock { PixelDivider() }
                            Toggle(isOn: enabled(item)) {
                                Label {
                                    Text(item.title).textStyle(.body)
                                } icon: {
                                    PixelIcon(item.symbol)
                                }
                                .foregroundStyle(.textPrimary)
                            }
                            .toggleStyle(.pixel)
                            .padding(.horizontal, FBSpace.m)
                            .frame(minHeight: 44)
                        }
                    }
                    if settings.layout.hasReadings { ExampleReadings() }
                }
                .padding(.horizontal, FBSpace.gutter)
                .padding(.bottom, FBSpace.m)
            }
            .frame(minHeight: 120)
            if let error { Text(error).textStyle(.subhead).foregroundStyle(.textSecondary) }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .fbPinnedPrimary(design.saved ? String(localized: "Save a copy") : String(localized: "Save"),
                         isEnabled: !saving && rendered == settings.framing && (!design.saved || settings != design.settings)) {
            saving = true
            Task {
                do { saved(try await PhotoLibrary.shared.save(design, settings: settings)) }
                catch {
                    saving = false
                    self.error = String(localized: "Could not save this design. Check free space on your iPhone.")
                }
            }
        }
        .task(id: settings.framing) {
            let current = settings.framing
            do {
                let image = try await current.background(design.source)
                guard !Task.isCancelled else { return }
                background = image
                rendered = current
                error = nil
            } catch {
                if !Task.isCancelled { self.error = String(localized: "Could not render this photo.") }
            }
        }
    }

    private func enabled(_ item: PhotoFace.Item) -> Binding<Bool> {
        Binding(get: { settings.layout.centers[item] != nil }, set: { on in
            if !on { lastPositions[item] = settings.layout.centers[item] }
            settings.layout.set(item, at: on ? lastPositions[item] ?? item.initial : nil)
        })
    }

    private func handle(_ item: PhotoFace.Item, point: PhotoFace.Point, scale: CGFloat) -> some View {
        let active = moving == item
        return Group {
            if active {
                PixelRectangle.control.border().fill(.white, style: FillStyle(eoFill: true))
            } else {
                Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 2, dash: [4, 4]))
            }
        }
            .frame(width: CGFloat(item.halfWidth * 2) * scale + 6, height: 60 * scale + 6)
            .overlay(alignment: .top) {
                Rectangle().fill(.white).frame(width: 22, height: 8)
                    .overlay(Rectangle().fill(.black).frame(width: 12, height: 2))
                    .offset(y: -4)
            }
            .shadow(color: .black, radius: 0, x: 2, y: 2)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("faceCanvas"))
                .updating($moving) { _, state, _ in state = item }
                .onChanged { value in
                    guard scale > 0 else { return }
                    let start = origin ?? point
                    origin = start
                    settings.layout.set(item, at: .init(
                        x: start.x + Int((value.translation.width / scale).rounded()),
                        y: start.y + Int((value.translation.height / scale).rounded())))
                })
            .accessibilityElement()
            .accessibilityLabel(item.title)
            .accessibilityIdentifier("move-\(item.rawValue)")
            .accessibilityAction(named: Text("Move up")) {
                settings.layout.set(item, at: .init(x: point.x, y: point.y - 10))
            }
            .accessibilityAction(named: Text("Move down")) {
                settings.layout.set(item, at: .init(x: point.x, y: point.y + 10))
            }
            .accessibilityAction(named: Text("Move left")) {
                settings.layout.set(item, at: .init(x: point.x - 10, y: point.y))
            }
            .accessibilityAction(named: Text("Move right")) {
                settings.layout.set(item, at: .init(x: point.x + 10, y: point.y))
            }
            .position(x: CGFloat(point.x) * scale, y: CGFloat(point.y) * scale)
    }

    private func zoom(_ value: CGFloat) {
        let next = min(4, max(1, value))
        let scale = next / settings.crop.zoom
        settings.crop.offset.width *= scale
        settings.crop.offset.height *= scale
        settings.crop.zoom = next
        settings.crop.constrain(design.source)
    }

    private var magnify: some Gesture {
        MagnifyGesture().onChanged { value in
            let start = startZoom ?? settings.crop.zoom
            startZoom = start
            zoom(start * value.magnification)
        }.onEnded { _ in startZoom = nil }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture().onChanged { value in
            let start = startOffset ?? settings.crop.offset
            startOffset = start
            let ratio = CGFloat(PixelFace.width) / max(1, width)
            settings.crop.offset = CGSize(width: start.width + value.translation.width * ratio,
                                          height: start.height + value.translation.height * ratio)
            settings.crop.constrain(design.source)
        }.onEnded { _ in startOffset = nil }
    }
}

private extension PhotoFace.Filter {
    var label: String {
        switch self {
        case .original: String(localized: "Original")
        case .grayscale: String(localized: "Grayscale")
        case .pixel: String(localized: "Pixel art")
        }
    }
}

private extension PhotoFace.Item {
    var title: String {
        switch self {
        case .clock: String(localized: "Clock")
        case .steps: String(localized: "Steps")
        case .heart: String(localized: "Heart rate")
        case .battery: String(localized: "Battery")
        }
    }

    var symbol: PixelSymbol {
        switch self {
        case .clock: .clock
        case .steps: .footprints
        case .heart: .heart
        case .battery: .batteryFull
        }
    }
}

/// A square thumb on a square track. VoiceOver gets the standard slider.
private struct PixelZoomSlider: View {
    @Binding var value: CGFloat
    let range: ClosedRange<CGFloat>

    private static let thumb: CGFloat = 20

    var body: some View {
        GeometryReader { geometry in
            let travel = max(1, geometry.size.width - Self.thumb)
            let x = travel * (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            ZStack(alignment: .leading) {
                Rectangle().fill(PixelColor.line).frame(height: 4)
                Rectangle().fill(PixelColor.ink).frame(width: x, height: 4)
                Rectangle()
                    .fill(PixelColor.ink)
                    .frame(width: Self.thumb, height: Self.thumb)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                let fraction = min(1, max(0, (drag.location.x - Self.thumb / 2) / travel))
                value = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
            })
        }
        .frame(height: FBSize.minTarget)
        .accessibilityRepresentation {
            Slider(value: $value, in: range)
                .accessibilityLabel("Zoom")
        }
    }
}
