import SwiftUI

/// Chooses a whole number by dragging. The bar fills from `origin`, which it catches on.
struct ValueSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let origin: Double
    @State private var isDragging = false

    private static let knob: CGFloat = 18

    var body: some View {
        GeometryReader { geometry in
            let room = geometry.size.width - Self.knob
            let x = room * share(value), start = room * share(origin)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.progressTrack).frame(height: 4)
                Capsule().fill(Color.actionFill).frame(width: abs(x - start), height: 4).offset(x: min(x, start) + Self.knob / 2)
                if origin > range.lowerBound { Capsule().fill(Color.controlBorder).frame(width: 2, height: 10).offset(x: start + Self.knob / 2 - 1) }
                Circle().fill(Color.white).overlay { Circle().strokeBorder(Color.controlBorder) }.elevation(.low)
                    .frame(width: Self.knob, height: Self.knob).scaleEffect(isDragging ? 1.1 : 1).offset(x: x)
            }
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                isDragging = true
                let wanted = range.lowerBound + (range.upperBound - range.lowerBound) * min(max((drag.location.x - Self.knob / 2) / max(room, 1), 0), 1)
                value = abs(wanted - origin) < (range.upperBound - range.lowerBound) * 0.02 ? origin : wanted.rounded()
            }.onEnded { _ in isDragging = false })
        }
        .frame(height: 24)
        .focusable(interactions: .activate)
        .onMoveCommand { direction in
            if direction == .left { value = max(value - 1, range.lowerBound) } else if direction == .right { value = min(value + 1, range.upperBound) }
        }
        .accessibilityRepresentation { Slider(value: $value, in: range, step: 1) { Text(label) } }
    }

    private func share(_ value: Double) -> Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }
}
