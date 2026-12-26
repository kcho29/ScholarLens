import SwiftUI

/// A small control in a bar: quiet until the pointer is over it, tinted while it is on.
struct ToolButtonStyle: ButtonStyle {
    var isOn = false
    var minWidth = ControlHeight.regular

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isOn: isOn, minWidth: minWidth) }

    private struct Face: View {
        let configuration: Configuration
        let isOn: Bool
        let minWidth: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            configuration.label
                .foregroundStyle(!isEnabled ? Color.disabledText : .primaryText)
                .frame(minWidth: minWidth, minHeight: ControlHeight.regular)
                // Two fills, so that a tool that is on still answers to the pointer.
                .background(overlay, in: shape)
                .background(isOn && isEnabled ? Color.quietFill : .clear, in: shape)
                .overlay {
                    if isOn && isEnabled { shape.strokeBorder(Color.controlBorder).allowsHitTesting(false) }
                }
                .contentShape(.rect)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }

        private var overlay: Color { !isEnabled ? .clear : configuration.isPressed ? .pressedFill : isHovering ? .hoverFill : .clear }
    }
}

/// The one thing to do next. At most one in a view.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { CapsuleButton(configuration: configuration, isPrimary: true) }
}

/// Any other thing to do.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { CapsuleButton(configuration: configuration, isPrimary: false) }
}

/// Follows `controlSize`. It draws itself, since Astryx's Swift button does not react to the pointer on a Mac.
private struct CapsuleButton: View {
    let configuration: ButtonStyleConfiguration
    let isPrimary: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.controlSize) private var size
    @State private var isHovering = false

    var body: some View {
        // Circular, because the thin edge of a continuous capsule is drawn with stray lines at its ends in pictures.
        let shape = Capsule(style: .circular)
        configuration.label
            .font(isSmall ? .smallButtonText : .buttonText)
            .lineLimit(1)
            .foregroundStyle(isPrimary ? Color.onAction : isDestructive ? .error : .primaryText)
            .padding(.horizontal, isSmall ? Space.s + Space.xxs : isLarge ? Space.l : Space.m)
            .frame(minHeight: isSmall ? ControlHeight.small : isLarge ? ControlHeight.large : ControlHeight.regular)
            .background(fill, in: shape)
            .overlay { if !isPrimary { shape.strokeBorder(isDestructive ? Color.clear : .controlBorder) } }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(shape)
            .contentShape(.focusEffect, shape)
            .onHover { isHovering = $0 }
    }

    private var isSmall: Bool { size == .small || size == .mini }
    private var isLarge: Bool { size == .large || size == .extraLarge }
    private var isDestructive: Bool { !isPrimary && configuration.role == .destructive }

    private var fill: Color {
        let isPressed = configuration.isPressed && isEnabled, isHovering = isHovering && isEnabled
        if isPrimary { return isPressed ? .actionFillPressed : isHovering ? .actionFillHover : .actionFill }
        if isDestructive { return .errorFill.opacity(isPressed ? 0.7 : isHovering ? 0.85 : 1) }
        return isPressed ? .pressedFill : isHovering ? .hoverFill : .clear
    }
}

extension View {
    /// Looks like a link. `readableText()` would otherwise take away its colour.
    func linkStyle() -> some View { buttonStyle(.link).foregroundStyle(Color.linkText) }
}
