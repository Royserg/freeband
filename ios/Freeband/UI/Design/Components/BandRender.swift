import SwiftUI

/// The band as pixel art: flat greys, stair-stepped corners, no gradients, no shadows. A pill
/// body with strap stubs (Band 10, Band 8); the 10 Pro has a lighter metal frame; the Redmi
/// Watch 5 Active is a rounded rectangle; the Watch S1 Active is round, with a wide bezel and two
/// buttons on the right. A live overlay on the screen shows the time, battery (with a bolt
/// while charging), live heart rate or "Not worn".
/// The screen is AMOLED black in both themes; the strap and frame follow the theme.
struct BandRender: View {
    enum Model: String, CaseIterable, Identifiable, Sendable {
        case band10, band10Pro, band8, redmiWatch5Active, watchS1Active

        var id: String { rawValue }

        var name: String {
            switch self {
            case .band10: "Band 10"
            case .band10Pro: "Band 10 Pro"
            case .band8: "Band 8"
            case .redmiWatch5Active: "Redmi Watch 5 Active"
            case .watchS1Active: "Watch S1 Active"
            }
        }
    }

    struct LiveState: Equatable, Sendable {
        var time: Date
        var battery: Int?
        var charging = false
        /// Live heart rate while a live session runs.
        var heartRate: Int?
        var worn = true
    }

    let model: Model
    var state: LiveState
    /// Overall height; the width follows the band's proportions.
    var height: CGFloat = 240

    @Environment(\.locale) private var locale

    // Proportions in body widths (Smart Band 10: about 22.6 × 48.3 mm, Band 8 about the same;
    // Redmi Watch 5 Active: about 38.3 × 45.6 mm; Watch S1 Active: a 46.5 mm round case with
    // 22 mm straps).
    private var isSquareWatch: Bool { model == .redmiWatch5Active }
    private var isRoundWatch: Bool { model == .watchS1Active }
    private var isWatch: Bool { isSquareWatch || isRoundWatch }
    private var bodyAspect: CGFloat { isSquareWatch ? 1.19 : isRoundWatch ? 1 : 2.14 }
    private var stub: CGFloat { isSquareWatch ? 0.5 : isRoundWatch ? 0.42 : 0.62 }

    private var w: CGFloat { height / (bodyAspect + 2 * stub) }
    private var bodyHeight: CGFloat { w * bodyAspect }
    private var stubLength: CGFloat { w * stub }
    /// The side of one pixel of the drawing; it grows with the render.
    private var cell: CGFloat { max(2, (w / 24).rounded()) }
    /// A part inset by `inset`: a pill on the bands, a circle on the round watch (its body is
    /// square), rounded corners on the square watch.
    private func outline(_ inset: CGFloat) -> PixelRectangle {
        PixelRectangle(radius: isSquareWatch ? max(w * 0.22 - inset, 0) : (w - 2 * inset) / 2, pixel: cell)
    }
    /// Frame ring around the glass: thicker, metal, on the Pro; a wide bezel on the round watch.
    private var frame: CGFloat { w * (model == .band10Pro ? 0.085 : isRoundWatch ? 0.1 : 0.06) }

    var body: some View {
        ZStack(alignment: .top) {
            straps
            if isRoundWatch { buttons }
            Color.clear
                .frame(width: w, height: bodyHeight)
                .pixelFrame(outline(0), fill: Color(uiColor: model == .band10Pro ? FBUIColor.bandFramePro : FBUIColor.bandBody))
                .offset(y: stubLength)
            if model == .band10Pro {
                // A dark lip between the metal and the glass, so the frame reads as a separate part.
                outline(frame)
                    .fill(Color(uiColor: FBUIColor.bandBody))
                    .frame(width: w - 2 * frame, height: bodyHeight - 2 * frame)
                    .offset(y: stubLength + frame)
            }
            outline(frame + lip)
                .fill(Color(uiColor: FBUIColor.bandScreen))
                .frame(width: w - 2 * frame - lip * 2, height: bodyHeight - 2 * frame - lip * 2)
                .offset(y: stubLength + frame + lip)
            // The round screen narrows towards the top and bottom, so its overlay sits further in.
            screen
                .frame(width: w * (isRoundWatch ? 0.6 : 0.72), height: bodyHeight * (isRoundWatch ? 0.68 : 0.76))
                .offset(y: stubLength + bodyHeight * (isRoundWatch ? 0.16 : 0.12))
        }
        .frame(width: w, height: height, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(model.name)
        .accessibilityValue(accessibilityValue)
        .accessibilityIgnoresInvertColors()
    }

    private var lip: CGFloat { model == .band10Pro ? w * 0.025 : 0 }

    /// The round watch's two buttons, at about 2 and 4 o'clock, standing out of the case's edge.
    private var buttons: some View {
        let length = w * 0.12
        let thickness = w * 0.1
        let reach = w * 0.47
        return ZStack {
            ForEach([-28.0, 28.0], id: \.self) { degrees in
                let angle = Angle.degrees(degrees)
                PixelRectangle.tiny
                    .fill(Color(uiColor: FBUIColor.bandBody))
                    .frame(width: thickness, height: length)
                    .offset(x: reach * cos(angle.radians), y: reach * sin(angle.radians))
            }
        }
        .frame(width: w, height: w)
        .offset(y: stubLength)
    }

    private var straps: some View {
        let width = w * (isSquareWatch ? 0.6 : isRoundWatch ? 0.47 : 0.8)
        let overlap = w * 0.5
        // The body covers each strap's inner end, so only the outer corners show.
        let strap = Color.clear
            .frame(width: width, height: stubLength + overlap)
            .pixelFrame(PixelRectangle(radius: w * 0.16, pixel: cell), fill: Color(uiColor: FBUIColor.bandStrap))
        return ZStack(alignment: .top) {
            strap
            strap.offset(y: height - stubLength - overlap)
        }
    }

    // MARK: screen

    private var screen: some View {
        // Hour stacks over minute, so the height bounds the type on the wide watch screen; on the
        // narrow band the width does.
        let s = isWatch ? bodyHeight * 0.45 : w * 0.72
        let text = Color(uiColor: FBUIColor.bandScreenText)
        let dim = Color(uiColor: FBUIColor.bandScreenDim)
        return VStack(spacing: 0) {
            if let battery = state.battery {
                HStack(spacing: s * 0.03) {
                    PixelIcon(state.charging ? .zap : batterySymbol(battery), size: s * 0.12)
                        .foregroundStyle(state.charging ? Color(hex: FBTokenTable.Colors.good.dark) : dim)
                    Text(verbatim: battery.percentText(locale: locale))
                        .font(FBTextStyle.figureS.fixedFont(size: s * 0.13))
                        .foregroundStyle(dim)
                }
                .padding(.top, s * 0.06)
            }
            Spacer(minLength: 0)
            VStack(spacing: -s * 0.07) {
                Text(state.time.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).locale(locale)))
                Text(state.time.formatted(.dateTime.minute(.twoDigits).locale(locale)))
            }
            .font(FBTextStyle.figureXL.fixedFont(size: s * 0.46))
            .foregroundStyle(state.worn ? text : dim)
            Text(state.time.formatted(.dateTime.weekday(.abbreviated).day().locale(locale)))
                .font(FBTextStyle.caption.fixedFont(size: s * 0.12))
                .foregroundStyle(dim)
                .padding(.top, s * 0.04)
            Spacer(minLength: 0)
            Group {
                if let bpm = state.heartRate, state.worn {
                    HStack(spacing: s * 0.04) {
                        PixelIcon(.heart, size: s * 0.12)
                            .foregroundStyle(Color(hex: FBTokenTable.Colors.heart.dark))
                        Text("\(bpm)")
                            .font(FBTextStyle.figureS.fixedFont(size: s * 0.17))
                            .foregroundStyle(text)
                    }
                } else if !state.worn {
                    Text("Not worn")
                        .font(FBTextStyle.caption.fixedFont(size: s * 0.12))
                        .foregroundStyle(dim)
                } else {
                    Color.clear
                }
            }
            .frame(height: s * 0.2)
            .padding(.bottom, s * 0.06)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
    }

    private func batterySymbol(_ battery: Int) -> PixelSymbol {
        switch battery {
        case ..<13: .battery
        case ..<38: .batteryLow
        case ..<88: .batteryMedium
        default: .batteryFull
        }
    }

    private var accessibilityValue: String {
        var parts = [state.time.formatted(.dateTime.hour().minute().locale(locale))]
        if let battery = state.battery { parts.append(String(localized: "\(battery)% battery")) }
        if state.charging { parts.append(String(localized: "Charging")) }
        if !state.worn {
            parts.append(String(localized: "Not worn"))
        } else if let bpm = state.heartRate {
            parts.append(String(localized: "Live heart rate \(bpm) bpm"))
        }
        return parts.joined(separator: ", ")
    }
}

/// The band's outline (body and strap stubs) as one shape, for icons and masks.
struct BandSilhouette: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.height / (2.14 + 1.24)
        let cell = max(1, (w / 24).rounded())
        let strap = w * 0.8
        var path = PixelRectangle(radius: w * 0.16, pixel: cell)
            .path(in: CGRect(x: rect.midX - strap / 2, y: rect.minY, width: strap, height: rect.height))
        path.addPath(PixelRectangle(radius: w / 2, pixel: cell)
            .path(in: CGRect(x: rect.midX - w / 2, y: rect.minY + w * 0.62, width: w, height: w * 2.14)))
        return path
    }
}

#Preview("BandRender") {
    FBPreviewMatrix {
        HStack(spacing: FBSpace.xl) {
            BandRender(model: .band10Pro, state: .init(time: .now, battery: 82, charging: true, heartRate: 72))
            BandRender(model: .band10, state: .init(time: .now, battery: 41, worn: false))
            BandRender(model: .redmiWatch5Active, state: .init(time: .now, battery: 39, heartRate: 64))
            BandRender(model: .watchS1Active, state: .init(time: .now, battery: 30, heartRate: 52))
        }
        .frame(maxWidth: .infinity)
    }
}
