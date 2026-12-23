import Charts
import SwiftUI

extension View {
    /// Use the plot's coordinates, excluding the axis labels.
    func inspectDates(_ enabled: Bool = true, select: @escaping (Date) -> Void) -> some View {
        chartOverlay { proxy in
            GeometryReader { geometry in
                if enabled, let plot = proxy.plotFrame {
                    let rect = geometry[plot]
                    InspectionArea(width: rect.width) { x in
                        if let date: Date = proxy.value(atX: x) { select(date) }
                    }
                    .frame(width: rect.width, height: rect.height)
                    .position(x: rect.midX, y: rect.midY)
                }
            }
        }
    }

    /// A Canvas draws its time domain across the full width.
    func inspectDates(_ enabled: Bool = true, domain: ClosedRange<Date>, select: @escaping (Date) -> Void) -> some View {
        overlay {
            if enabled {
                GeometryReader { geometry in
                    let width = geometry.size.width
                    let duration = domain.upperBound.timeIntervalSince(domain.lowerBound)
                    InspectionArea(width: width) { x in
                        select(domain.lowerBound.addingTimeInterval(duration * Double(x / width)))
                    }
                }
            }
        }
    }
}

private struct InspectionArea: View {
    let width: CGFloat
    let select: (CGFloat) -> Void

    private func inspect(_ x: CGFloat) {
        guard width > 0 else { return }
        select(min(max(0, x), width.nextDown))
    }

    var body: some View {
        Rectangle().fill(Color.clear).contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { inspect($0.x) }
            .simultaneousGesture(DragGesture(minimumDistance: 10).onChanged { event in
                if abs(event.translation.width) > abs(event.translation.height) * 1.5 {
                    inspect(event.location.x)
                }
            })
            .accessibilityHidden(true)
    }
}
