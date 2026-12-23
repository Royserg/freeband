import SwiftUI

/// Full screen while the phone rings for the band's Find Phone (docs/STAY-CONNECTED.md section 4).
struct FindPhoneView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: FBSpace.xl) {
            Spacer()
            RingingPhone()
            Text("\(model.ringingFor ?? "") is looking for this phone")
                .textStyle(.title)
                .foregroundStyle(.textPrimary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(.horizontal, FBSpace.gutter)
        .frame(maxWidth: .infinity)
        .fbPinnedPrimary(String(localized: "Stop ringing"), background: .canvas) { model.stopFindPhone() }
        .fbScreen()
    }
}

/// A phone on a raised ink block, with pixel rings that light up outwards. Under Reduce Motion
/// all rings stay lit.
private struct RingingPhone: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.35)) { context in
            let lit = Int(context.date.timeIntervalSinceReferenceDate / 0.35) % 3
            ZStack {
                ForEach(0..<3, id: \.self) { ring in
                    let side = CGFloat(168 + ring * 48)
                    PixelRectangle.full.border(cells: 2)
                        .fill(reduceMotion || ring == lit ? PixelColor.ink : PixelColor.faint,
                              style: FillStyle(eoFill: true))
                        .frame(width: side, height: side)
                }
                PixelIcon(.smartphoneNfc, size: 48)
                    .foregroundStyle(PixelColor.onInk)
                    .frame(width: 112, height: 112)
                    .pixelFrame(.card, fill: PixelColor.action, line: nil)
                    .pixelShadow(.card)
            }
        }
        .accessibilityHidden(true)
    }
}
