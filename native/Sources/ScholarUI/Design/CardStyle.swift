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

/// A line on the sidebar. Follows light and dark mode with Astryx Stone's inverted action pill when chosen.
struct SidebarItemStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isSelected: isSelected) }

    private struct Face: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.colorSchemeContrast) private var contrast
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            configuration.label
                .foregroundStyle(!isEnabled ? Color.disabledText : isSelected ? .onAction : .primaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(fill, in: shape)
                .overlay {
                    if isSelected, contrast == .increased {
                        shape.strokeBorder(Color.focusRing, lineWidth: 1).allowsHitTesting(false)
                    }
                }
                .contentShape(.rect)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }

        private var fill: Color {
            if !isEnabled { return .clear }
            if isSelected { return Color.actionFill }
            if configuration.isPressed { return Color.pressedFill }
            if isHovering { return Color.hoverFill }
            return .clear
        }
    }
}

/// A section row in the reader's outline: calm beside the paper, with a crisp Stone reading bar when active.
struct ReadingSectionRowStyle: ButtonStyle {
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
                .background {
                    if isCurrent {
                        shape.fill(Color.raised).elevation(.low)
                    } else if configuration.isPressed {
                        shape.fill(Color.pressedFill)
                    } else if isHovering {
                        shape.fill(Color.hoverFill)
                    }
                }
                .overlay {
                    if isCurrent {
                        shape.strokeBorder(Color.border).allowsHitTesting(false)
                    }
                }
                .overlay(alignment: .leading) {
                    if isCurrent {
                        Capsule()
                            .fill(Color.actionFill)
                            .frame(width: 3)
                            .padding(.vertical, Space.xs + Space.xxs)
                            .padding(.leading, Space.xs)
                            .allowsHitTesting(false)
                    }
                }
                .contentShape(.rect)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}

/// A line of a list that takes you somewhere. The one you are at rises softly off the surface.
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
                .background {
                    if isCurrent {
                        shape.fill(Color.raised).elevation(.low)
                    } else if configuration.isPressed {
                        shape.fill(Color.pressedFill)
                    } else if isHovering {
                        shape.fill(Color.hoverFill)
                    }
                }
                .contentShape(.rect)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}
