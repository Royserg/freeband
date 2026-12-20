import SwiftUI

/// The preview uses the native face's grayscale pixels, not a second drawing of the design.
struct FaceGallery: View {
    let canApply: Bool
    let applying: PixelFace?
    let status: String?
    let percent: Int?
    let apply: (WatchFaceInstall) -> Void
    let stop: () -> Void

    @State private var selection = PixelFace.plus
    @State private var images: [PixelFace: CGImage] = [:]
    private var face: PixelFace { applying ?? selection }

    var body: some View {
        VStack(spacing: 16) {
            TimelineView(.everyMinute) { clock in
                previews.task(id: Int(clock.date.timeIntervalSince1970 / 60)) { await renderFaces(clock.date) }
            }
            if face == .plus {
                Text("Steps, heart rate and battery are examples here. The watch face uses the band’s readings.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FaceActions(title: face.title, canApply: canApply, applying: applying != nil,
                        status: status, percent: percent, apply: { apply(selection.install) }, stop: stop)
        }
        .frame(maxWidth: .infinity)
    }

    private var largePreview: some View {
        screen(face, radius: 42)
            .frame(maxWidth: 196)
            .padding(7)
            .background(.black, in: RoundedRectangle(cornerRadius: 48, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 48, style: .continuous)
                .strokeBorder(.linearGradient(colors: [.gray, .black, .gray], startPoint: .topLeading,
                                              endPoint: .bottomTrailing), lineWidth: 2))
            .accessibilityLabel(Text(face.title))
    }

    private var previews: some View {
        VStack(spacing: 20) {
            #if os(iOS)
            largePreview
            #endif
            HStack(alignment: .top, spacing: 8) {
                ForEach(PixelFace.allCases) { item in
                    let selected = face == item
                    Button { selection = item } label: {
                        VStack(spacing: 8) {
                            #if os(macOS)
                            screen(item, radius: 24).frame(maxWidth: 156)
                            #else
                            screen(item, radius: 14).frame(maxWidth: 70)
                            #endif
                            Text(item.title)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? Color.primary : Color.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .contentShape(Rectangle())
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(selected ? Color.primary : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .disabled(applying != nil)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    private func screen(_ item: PixelFace, radius: CGFloat) -> some View {
        Color.black.aspectRatio(CGFloat(PixelFace.width) / CGFloat(PixelFace.height), contentMode: .fit)
            .overlay {
                if let image = images[item] {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private func renderFaces(_ date: Date) async {
        let time = Calendar.current.dateComponents([.hour, .minute], from: date)
        guard var hour = time.hour, let minute = time.minute else { return }
        if !MiAuth.phoneUses24Hour { hour = (hour + 11) % 12 + 1 }
        let frames = await Task.detached(priority: .userInitiated) { [hour] in
            PixelFace.allCases.map { ($0, $0.preview(hour: hour, minute: minute)) }
        }.value
        guard !Task.isCancelled else { return }
        let space = CGColorSpaceCreateDeviceGray()
        var rendered: [PixelFace: CGImage] = [:]
        for (item, pixels) in frames {
            guard let provider = CGDataProvider(data: pixels as CFData) else { continue }
            rendered[item] = CGImage(width: PixelFace.width, height: PixelFace.height, bitsPerComponent: 8,
                                     bitsPerPixel: 8, bytesPerRow: PixelFace.width,
                                     space: space, bitmapInfo: [], provider: provider, decode: nil,
                                     shouldInterpolate: false, intent: .defaultIntent)
        }
        images = rendered
    }
}

struct FaceActions: View {
    let title: String
    let canApply: Bool
    let applying: Bool
    let status: String?
    let percent: Int?
    let apply: () -> Void
    let stop: () -> Void
    @State private var confirming = false

    var body: some View {
        Group {
            if applying {
                VStack(spacing: 8) {
                    if let percent, percent > 0 {
                        ProgressView(value: Double(percent), total: 100)
                    }
                    Text(title).font(.headline)
                    Text(status ?? String(localized: "Connecting…"))
                        .font(.subheadline).multilineTextAlignment(.center)
                    Button("Stop", action: stop)
                    #if os(macOS)
                        .buttonStyle(.macDestructive)
                    #else
                        .buttonStyle(FBSecondaryButtonStyle(fullWidth: true))
                    #endif
                }
            } else {
                if let status {
                    Text(status)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Apply \(title)") { confirming = true }
                    #if os(macOS)
                    .buttonStyle(.macPrimary)
                    #else
                    .buttonStyle(FBPrimaryButtonStyle())
                    #endif
                    .disabled(!canApply)
                    .alert(String(localized: "Apply \(title) to the band?"), isPresented: $confirming) {
                        Button("Apply") { if canApply { apply() } }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Experimental. Freeband installs this face if needed and switches the clock. Keep the app open and the band close. No other face will be deleted.")
                    }
            }
        }
    }
}
