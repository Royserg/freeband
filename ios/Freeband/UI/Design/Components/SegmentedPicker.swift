import SwiftUI

/// Pixel segments, the selected one inverted. VoiceOver sees a standard segmented `Picker`.
/// When the labels do not fit (large text) it becomes a pixel list.
struct SegmentedPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String
    /// Segments share the full width; turn off for a compact control in a header ("7d 30d 90d").
    var fillsWidth = true

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, selection: Binding<Value>, options: [Value], fillsWidth: Bool = true,
         label: @escaping (Value) -> String) {
        self.title = title
        _selection = selection
        self.options = options
        self.fillsWidth = fillsWidth
        self.label = label
    }

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                list
            } else {
                ViewThatFits(in: .horizontal) {
                    segments
                    list
                }
            }
        }
    }

    private var segments: some View {
        PixelSegmented(title: title, selection: $selection, options: options, fillsWidth: fillsWidth, label: label)
            .fbStateAnimation(selection)
            .sensoryFeedback(.selection, trigger: selection)
            .accessibilityRepresentation {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.self) { Text(label($0)).tag($0) }
                }
                .pickerStyle(.segmented)
            }
    }

    private var list: some View {
        PixelSelect(title: title, selection: $selection, options: options, label: label)
            .padding(.horizontal, FBSpace.s)
            .pixelFrame(.control)
            .sensoryFeedback(.selection, trigger: selection)
    }
}

#Preview("SegmentedPicker") {
    FBPreviewMatrix {
        SegmentedPicker("Range", selection: .constant(7), options: [7, 30, 90]) { "\($0) days" }
        SegmentedPicker("Measure every", selection: .constant("Smart"),
                        options: ["Off", "Smart", "1 min", "10 min", "30 min"]) { $0 }
    }
}
