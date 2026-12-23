import SwiftUI

/// A 270° arc open at the bottom, as square blocks: it starts at 135° (lower left) and sweeps
/// clockwise to 45°. `fraction` of the blocks are drawn, from the start.
struct ArcShape: Shape {
    /// The side of one block, which is also the width of the ring.
    var block: CGFloat
    var fraction: Double = 1

    static let startAngle = Angle.degrees(135)
    static let sweep = 270.0

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius = (min(rect.width, rect.height) - block) / 2
        guard radius > 0, block > 0, fraction > 0 else { return path }
        // Far enough apart that two blocks never touch on the diagonals.
        let count = Int(radius * Self.sweep * .pi / 180 / (block * 1.45)) + 1
        let drawn = min(count, max(1, Int((fraction * Double(count)).rounded())))
        for index in 0 ..< drawn {
            let centre = Self.point(at: Double(index) / Double(max(count - 1, 1)), in: rect, inset: block / 2)
            path.addRect(CGRect(x: (centre.x - block / 2).rounded(), y: (centre.y - block / 2).rounded(),
                                width: block, height: block))
        }
        return path
    }

    /// The point on the arc's centre line at `fraction` (0...1) of the sweep.
    static func point(at fraction: Double, in rect: CGRect, inset: CGFloat = 0) -> CGPoint {
        let radius = min(rect.width, rect.height) / 2 - inset
        let angle = (startAngle.degrees + sweep * fraction) * .pi / 180
        return CGPoint(x: rect.midX + radius * cos(angle), y: rect.midY + radius * sin(angle))
    }
}

/// A score as an open gauge: dim blocks, lit up to the value in its band grey (Strain: ink),
/// a pixel inside the ring at each band threshold, the number inside and the band word in the gap.
/// No value draws the dim blocks only, with "–".
struct ScoreArc: View {
    enum Style {
        /// 104pt, 8pt blocks, figureM: the Home triad.
        case home
        /// 200pt, 12pt blocks, figureXL with the word in the gap: score detail.
        case detail
        /// 64pt, 6pt blocks, figureS: the Sleep and Strain cards on Home.
        case compact
        /// 148pt, 12pt blocks, figureL: the Recovery card on Home.
        case hero
    }

    let kind: ScoreKind
    let value: Double?
    var style: Style = .home
    /// Shows the band word in the gap. Defaults to on for `.detail`.
    var showsWord: Bool?

    @ScaledMetric(relativeTo: .title2) private var homeDiameter: CGFloat = 104
    @ScaledMetric(relativeTo: .largeTitle) private var detailDiameter: CGFloat = 200
    @ScaledMetric(relativeTo: .body) private var compactDiameter: CGFloat = FBSize.scoreArcCompact
    @ScaledMetric(relativeTo: .title2) private var heroDiameter: CGFloat = 148
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @State private var revealed = false

    private var diameter: CGFloat {
        // Scales with Dynamic Type, capped so three still fit a phone; at XXL and up Home
        // switches the triad to rows of compact arcs anyway.
        switch style {
        case .home: min(homeDiameter, 150)
        case .detail: min(detailDiameter, 280)
        case .compact: min(compactDiameter, 88)
        case .hero: min(heroDiameter, 180)
        }
    }

    private var stroke: CGFloat {
        switch style {
        case .home: FBStroke.arcHome
        case .detail: FBStroke.arcDetail
        case .compact: 6
        case .hero: 12
        }
    }

    private var fraction: Double? {
        guard let value else { return nil }
        return min(max(value / kind.maximum, 0), 1)
    }

    private var band: ScoreBand? { value.map(kind.band(for:)) }

    private var wordVisible: Bool { showsWord ?? (style == .detail) }

    var body: some View {
        ZStack {
            ArcShape(block: stroke)
                .fill(.hairline)
            if let fraction, let band {
                ArcShape(block: stroke, fraction: revealed ? fraction : 0)
                    .fill(band.color)
            }
            thresholdMarks
            number
            if wordVisible { gapWord }
        }
        .frame(width: diameter, height: diameter)
        .onAppear { FBMotion.reveal(reduceMotion: reduceMotion) { revealed = true } }
        .animation(FBMotion.arcReveal(reduceMotion: reduceMotion), value: fraction)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.name)
        .accessibilityValue(Self.accessibilityValue(kind: kind, value: value, locale: locale))
    }

    private var thresholdMarks: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)
            let side = FBStroke.notch
            for threshold in kind.thresholds {
                let centre = ArcShape.point(at: threshold / kind.maximum, in: rect, inset: stroke + side * 2)
                context.fill(Path(CGRect(x: (centre.x - side / 2).rounded(), y: (centre.y - side / 2).rounded(),
                                         width: side, height: side)),
                             with: .color(.textSecondary))
            }
        }
        .accessibilityHidden(true)
    }

    private var numberStyle: FBTextStyle {
        switch style {
        case .home: .figureM
        case .detail: .figureXL
        case .compact: .figureS
        case .hero: .figureL
        }
    }

    private var number: some View {
        let text = Text(value.map { kind.format($0, locale: locale) } ?? "–")
        return Group {
            if style == .compact {
                // The compact arc sits beside its scaled name and word; its number follows the arc.
                text.font(FBTextStyle.figureS.fixedFont(size: diameter * 0.28))
            } else {
                text.textStyle(numberStyle)
            }
        }
        .foregroundStyle(value == nil ? Color.textTertiary : Color.textPrimary)
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .padding(.horizontal, stroke + FBSpace.xs)
        .fbNumericTransition(value ?? 0)
    }

    private var gapWord: some View {
        Text(band?.word ?? String(localized: "No data"))
            .textStyle(style == .detail ? .headline : .caption)
            .foregroundStyle(value == nil ? Color.textTertiary : Color.textSecondary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: diameter * 0.6)
            .offset(y: diameter * 0.39)
    }

    /// "54 of 100, Fair" / "No data".
    static func accessibilityValue(kind: ScoreKind, value: Double?, locale: Locale = .current) -> String {
        guard let value else { return String(localized: "No data") }
        let number = kind.format(value, locale: locale)
        let maximum = kind.maximum.formatted(.number.precision(.fractionLength(0)).locale(locale))
        return String(localized: "\(number) of \(maximum), \(kind.band(for: value).word)",
                      comment: "Score accessibility value, e.g. 54 of 100, Fair")
    }
}

/// One score on Home: the arc, its name and its band word. At XXL and larger the triad switches
/// to rows (64pt arc on the left, name and word on the right).
struct ScoreTile: View {
    let kind: ScoreKind
    let value: Double?
    var layout: Layout = .column

    enum Layout { case column, row }

    @Environment(\.locale) private var locale

    var body: some View {
        Group {
            switch layout {
            case .column:
                VStack(spacing: FBSpace.xs) {
                    ScoreArc(kind: kind, value: value, style: .home)
                    labels(alignment: .center)
                }
            case .row:
                HStack(spacing: FBSpace.s) {
                    ScoreArc(kind: kind, value: value, style: .compact)
                    labels(alignment: .leading)
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(kind.name)
        .accessibilityValue(ScoreArc.accessibilityValue(kind: kind, value: value, locale: locale))
    }

    private func labels(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 0) {
            Text(kind.name)
                .textStyle(.body)
                .foregroundStyle(.textPrimary)
            Text(value.map { kind.band(for: $0).word } ?? String(localized: "No data"))
                .textStyle(.subhead)
                .foregroundStyle(value == nil ? Color.textTertiary : Color.textSecondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .multilineTextAlignment(alignment == .center ? .center : .leading)
    }
}

/// The Home focal object: Sleep, Recovery and Strain side by side; rows at XXL and up.
struct ScoreTriad: View {
    let sleep: Double?
    let recovery: Double?
    let strain: Double?

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        if dynamicTypeSize >= .xxLarge {
            VStack(alignment: .leading, spacing: FBSpace.s) {
                ScoreTile(kind: .sleep, value: sleep, layout: .row)
                ScoreTile(kind: .recovery, value: recovery, layout: .row)
                ScoreTile(kind: .strain, value: strain, layout: .row)
            }
        } else {
            HStack(alignment: .top, spacing: 0) {
                ScoreTile(kind: .sleep, value: sleep).frame(maxWidth: .infinity)
                ScoreTile(kind: .recovery, value: recovery).frame(maxWidth: .infinity)
                ScoreTile(kind: .strain, value: strain).frame(maxWidth: .infinity)
            }
        }
    }
}

#Preview("ScoreArc") {
    FBPreviewMatrix {
        ScoreTriad(sleep: 82, recovery: 54, strain: 11.2)
        ScoreTriad(sleep: nil, recovery: nil, strain: nil)
        HStack {
            Spacer()
            ScoreArc(kind: .recovery, value: 54, style: .detail)
            Spacer()
        }
    }
}
