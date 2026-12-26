import SwiftUI

extension View {
    /// Marks where a drop would land.
    func dropHighlight(_ isTarget: Bool, radius: CGFloat = Radius.control) -> some View {
        overlay {
            if isTarget {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                shape.fill(Color.selectionTint).overlay { shape.strokeBorder(Color.focusRing, lineWidth: 2) }.allowsHitTesting(false)
            }
        }
    }
}
