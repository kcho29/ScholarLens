import SwiftUI

/// How far something has come, from 0 to 1. White on a selected row.
struct ProgressBar: View {
    let value: Double
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let isSelected = prominence == .increased
        Bar(value: value).fill(isSelected ? Color.onSelection : .progressFill)
            .background { Capsule().fill(isSelected ? Color.onSelection.opacity(0.35) : .progressTrack) }
            .frame(height: 4)
            .accessibilityHidden(true)
    }

    /// One shape rather than a view that measures itself: a table makes one of these for every row it scrolls to.
    private struct Bar: Shape {
        let value: Double
        func path(in rect: CGRect) -> Path {
            Capsule().path(in: CGRect(x: rect.minX, y: rect.minY, width: min(max(rect.height, rect.width * value), rect.width), height: rect.height))
        }
    }
}
