import AppKit
import SwiftUI

// The app's own look: library green for what can be acted on, a serif for the names and words of papers, and a desk
// that is darker than the page, so that the page is always the brightest thing in the window.

extension NSColor {
    private static func adaptive(_ name: String, light: (CGFloat, CGFloat, CGFloat), dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
        NSColor(name: name) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
                .map { $0 == .darkAqua || $0 == .accessibilityHighContrastDarkAqua } ?? false
            let (red, green, blue) = isDark ? dark : light
            return NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
        }
    }

    /// The green of old library bindings. Dark enough on white, and light enough on black, to be read as text.
    static let brand = adaptive("brand", light: (24, 96, 80), dark: (116, 198, 172))
    /// A filled button: white text stays readable on it in both looks.
    static let brandFill = adaptive("brandFill", light: (24, 96, 80), dark: (36, 118, 98))
    /// What pages lie on.
    static let desk = adaptive("desk", light: (228, 231, 230), dark: (24, 27, 26))
    /// The side panel and other surfaces beside the page.
    static let panel = adaptive("panel", light: (250, 251, 251), dark: (33, 36, 35))
    /// The list of documents: white, like the pages in it.
    static let sheet = adaptive("sheet", light: (255, 255, 255), dark: (28, 31, 30))
    static let sidebar = adaptive("sidebar", light: (240, 243, 242), dark: (38, 42, 41))
}

extension Color {
    static let brand = Color(nsColor: .brand)
    static let brandFill = Color(nsColor: .brandFill)
    static let desk = Color(nsColor: .desk)
    static let panel = Color(nsColor: .panel)
    static let sheet = Color(nsColor: .sheet)
    static let sidebar = Color(nsColor: .sidebar)
}

extension Font {
    /// The name of a document.
    static let documentTitle = Font.system(.body, design: .serif, weight: .medium)
    /// Words quoted from a document.
    static let passage = Font.system(.body, design: .serif)
    /// Names a screen or an empty pane.
    static let screenTitle = Font.system(.title2, design: .serif, weight: .medium)
}

/// A small control in a bar: quiet until the pointer is over it, tinted while it is on.
struct ToolButtonStyle: ButtonStyle {
    var isOn = false
    var minWidth: CGFloat = 28

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isOn: isOn, minWidth: minWidth) }

    private struct Face: View {
        let configuration: Configuration
        let isOn: Bool
        let minWidth: CGFloat
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(isOn ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.primary.opacity(isEnabled ? 0.78 : 0.28)))
                .frame(minWidth: minWidth, minHeight: 28)
                .background(fill, in: .rect(cornerRadius: 7, style: .continuous))
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }

        private var fill: Color {
            if isOn { return .brand.opacity(configuration.isPressed ? 0.24 : 0.14) }
            guard isEnabled else { return .clear }
            return .primary.opacity(configuration.isPressed ? 0.14 : isHovering ? 0.07 : 0)
        }
    }
}

/// Controls on the bar above a document.
struct ReaderBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content.padding(.horizontal, Space.s).frame(height: 44)
            Hairline()
        }
        .background(Color.panel)
    }
}

/// Parts one area from the next. The system's divider turns heavy on these surfaces.
struct Hairline: View {
    @Environment(\.colorSchemeContrast) private var contrast
    var body: some View { Rectangle().fill(.primary.opacity(contrast == .increased ? 0.4 : 0.1)).frame(height: 1).accessibilityHidden(true) }
}

/// The line between two groups of controls.
struct BarDivider: View {
    var body: some View { Divider().frame(height: 16).padding(.horizontal, Space.xs) }
}

/// Switches between the faces of a pane. All are the same width, so that none moves when another is chosen.
struct PaneTabs<Value: Hashable>: View {
    struct Item {
        let value: Value
        let title: String
        init(_ title: String, _ value: Value) { self.title = title; self.value = value }
    }

    let label: String
    let items: [Item]
    @Binding var selection: Value
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.value) { item in
                let isChosen = item.value == selection
                Button { selection = item.value } label: {
                    Text(item.title)
                        .font(.callout.weight(isChosen ? .semibold : .regular))
                        .foregroundStyle(isChosen ? AnyShapeStyle(Color.brand) : AnyShapeStyle(SecondaryText()))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background {
                            if isChosen {
                                RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.brand.opacity(0.13))
                                    .matchedGeometryEffect(id: "chosen", in: space)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// What a pane says while it has nothing to show, and what to do about it.
struct EmptyPane<Actions: View>: View {
    let title: String
    let detail: String
    let symbol: String
    @ViewBuilder let actions: Actions

    init(_ title: String, symbol: String, detail: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.title = title
        self.symbol = symbol
        self.detail = detail
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: Space.s) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(Color.brand)
                .frame(width: 52, height: 52)
                .background(Color.brand.opacity(0.1), in: .circle)
                .padding(.bottom, Space.xs)
                .accessibilityHidden(true)
            Text(title).font(.screenTitle)
            Text(detail).foregroundStyle(.secondary)
            actions.padding(.top, Space.s)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 380)
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The one thing to do next.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.controlSize) private var size
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .fontWeight(.medium)
                .foregroundStyle(.white)
                .padding(.horizontal, size == .large ? 18 : 14)
                .frame(minHeight: size == .large ? 34 : 28)
                .background(Color.brandFill, in: shape)
                .overlay { shape.fill(.white.opacity(configuration.isPressed ? 0 : isHovering ? 0.1 : 0)) }
                .overlay { shape.fill(.black.opacity(configuration.isPressed ? 0.18 : 0)) }
                .contentShape(shape)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { isHovering = $0 }
        }

        private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 8, style: .continuous) }
    }
}

/// Any other thing to do.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .foregroundStyle(.primary)
                .padding(.horizontal, Space.m)
                .frame(minHeight: 28)
                .background(.primary.opacity(configuration.isPressed ? 0.16 : isHovering ? 0.1 : 0.06), in: .rect(cornerRadius: 8, style: .continuous))
                .contentShape(.rect)
                .opacity(isEnabled ? 1 : 0.45)
                .onHover { isHovering = $0 }
        }
    }
}

extension View {
    /// The box around something to type in or choose from.
    func fieldFrame(isFocused: Bool = false) -> some View {
        background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 8, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(isFocused ? AnyShapeStyle(Color.brand.opacity(0.7)) : AnyShapeStyle(.primary.opacity(0.16))) }
    }
}

/// A text field in the app's own box.
private struct PlainField: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($isFocused).padding(.horizontal, 10).padding(.vertical, 7).fieldFrame(isFocused: isFocused)
    }
}

extension View {
    func plainField() -> some View { modifier(PlainField()) }
}
