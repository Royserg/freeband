import SwiftUI

/// A stepped arrow on a ten-by-ten grid, after qNotes. A frame of 30 points gives 3pt pixels.
struct PixelArrow: Shape {
    enum Direction { case back, forward }

    let direction: Direction

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let pixel = floor(min(rect.width, rect.height) / 10)
        guard pixel > 0 else { return path }
        let origin = CGPoint(x: rect.midX - pixel * 5, y: rect.midY - pixel * 5)
        // Row, first column and width of the back arrow; forward is its mirror.
        let rows: [(Int, Int, Int)] = [(2, 3, 2), (3, 2, 2), (4, 1, 8), (5, 1, 8), (6, 2, 2), (7, 3, 2)]
        for (row, column, width) in rows {
            let x = direction == .back ? column : 10 - column - width
            path.addRect(CGRect(x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(row) * pixel,
                                width: CGFloat(width) * pixel, height: pixel))
        }
        return path
    }
}

/// Back or forward between pages: the arrow alone, without a frame, in a 44pt target.
struct PixelArrowButton: View {
    let direction: PixelArrow.Direction
    let label: String
    var size: CGFloat = 30
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            PixelArrow(direction: direction)
                .fill(isEnabled ? PixelColor.ink : PixelColor.ghost)
                .frame(width: size, height: size)
                // The arrow sits on the outer edge, so it lines up with the page margin.
                .frame(minWidth: FBTokenTable.Size.minTarget, minHeight: FBTokenTable.Size.minTarget,
                       alignment: direction == .back ? .leading : .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}
