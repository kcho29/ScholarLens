import SwiftUI

// Pieces that every chat shares: how wide it gets, its small buttons, and the frame around code and tables.

enum ChatMetrics {
    /// About 85 letters to a line. A wider panel leaves room at the sides instead.
    static let measure: CGFloat = 540
    /// From a question to its answer, and from there to the next question. The second also holds the answer's buttons.
    static let answerGap = Space.m, questionGap = Space.l + Space.m
}

extension View {
    /// Keeps something in the column of the messages.
    func chatColumn() -> some View { frame(maxWidth: ChatMetrics.measure).padding(.horizontal, Space.m).frame(maxWidth: .infinity) }

    /// The frame of code and tables. Their first line is a header on `quietFill`.
    func contentBlock() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        return background(Color.raised).clipShape(shape).overlay { shape.strokeBorder(Color.border).allowsHitTesting(false) }
    }
}

/// Send, or Stop in its place.
struct SendButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.buttonText.weight(.semibold))
                .foregroundStyle(isEnabled ? Color.onAction : .disabledText)
                .frame(width: ControlHeight.regular, height: ControlHeight.regular)
                .background(!isEnabled ? Color.quietFill : configuration.isPressed ? .actionFillPressed : isHovering ? .actionFillHover : .actionFill, in: .circle)
                .contentShape(.circle)
                .contentShape(.focusEffect, .circle)
                .onHover { isHovering = $0 }
        }
    }
}

/// A small symbol beside content, such as Copy. Grey until the pointer is over it.
struct QuietIconStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
            configuration.label
                .labelStyle(.iconOnly)
                .font(.meta)
                .foregroundStyle(!isEnabled ? Color.disabledText : isHovering ? .primaryText : .secondaryText)
                .frame(width: ControlHeight.small, height: ControlHeight.small)
                .background(configuration.isPressed ? Color.pressedFill : isHovering ? .hoverFill : .clear, in: shape)
                .contentShape(.rect)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}

/// A button that lies over the messages.
struct FloatingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            let shape = Capsule(style: .circular)
            configuration.label
                .font(.smallButtonText)
                .foregroundStyle(Color.primaryText)
                .frame(minWidth: ControlHeight.regular, minHeight: ControlHeight.regular)
                .background(configuration.isPressed ? Color.pressedFill : isHovering ? .hoverFill : .clear, in: shape)
                .background { shape.fill(Color.raised).elevation(.medium) }
                .overlay { shape.strokeBorder(Color.border).allowsHitTesting(false) }
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}

/// A question to begin with. Paler than a button, since there are several and none of them is needed.
struct SuggestionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            let shape = Capsule(style: .circular)
            configuration.label
                .lineLimit(1)
                .foregroundStyle(Color.primaryText)
                .padding(.horizontal, Space.m)
                .frame(minHeight: ControlHeight.regular)
                .background(configuration.isPressed ? Color.pressedFill : isHovering ? .hoverFill : .clear, in: shape)
                .background(Color.quietFill, in: shape)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}

/// The field of a chat, drawn as one surface around everything in it. Its edge is pale because its fill and shadow already
/// set it apart, and grows strong with Increase Contrast.
struct ComposerSurface: ViewModifier {
    let isFocused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.container, style: .continuous)
        content
            // The shadow belongs to the shape alone, so that typing does not draw it again.
            .background { shape.fill(Color.field).elevation(.low) }
            .overlay { shape.strokeBorder(isFocused ? Color.focusRing : .border, lineWidth: isFocused && contrast == .increased ? 2 : 1).allowsHitTesting(false) }
    }
}

/// The bar beside words that are quoted.
struct QuoteBar: View {
    nonisolated static let width: CGFloat = 2

    var body: some View { Capsule().fill(Color.faintMark).frame(width: Self.width).accessibilityHidden(true) }
}
