import SwiftUI

/// A whole card that opens something. It lies flat: a fill, no edge and no shadow.
struct CardStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.container, style: .continuous)
            configuration.label
                .background(configuration.isPressed ? Color.pressedFill : isHovering ? .hoverFill : .clear, in: shape)
                .background(Color.quietFill, in: shape)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}

/// A line of a list that takes you somewhere. The one you are at has a fill.
struct RowButtonStyle: ButtonStyle {
    var isCurrent = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isCurrent: isCurrent) }

    private struct Face: View {
        let configuration: Configuration
        let isCurrent: Bool
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(configuration.isPressed || isCurrent ? Color.pressedFill : isHovering ? .hoverFill : .clear, in: shape)
                .contentShape(.rect)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}
