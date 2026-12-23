import SwiftUI

// MARK: Lines and bars

/// Parts one area from the next. The system's divider turns heavy on these surfaces.
struct Hairline: View {
    var body: some View { Rectangle().fill(Color.border).frame(height: 1).accessibilityHidden(true) }
}

/// The line between two groups of controls.
struct BarDivider: View {
    var body: some View { Rectangle().fill(Color.border).frame(width: 1, height: 16).padding(.horizontal, Space.xs).accessibilityHidden(true) }
}

/// Controls on the bar above a document.
struct ReaderBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            content.padding(.horizontal, Space.s).frame(height: ControlHeight.bar)
            Hairline()
        }
        .background(Color.panel)
    }
}

/// A strip along the bottom of a pane, for status and secondary actions.
struct BottomBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: Space.s) { content }
                .padding(.horizontal, Space.m)
                .frame(maxWidth: .infinity, minHeight: ControlHeight.statusBar, alignment: .leading)
        }
    }
}

// MARK: Tabs

/// Switches between the faces of a pane. Tab stops at the whole control, and the arrow keys move inside it, as in the
/// system's own.
struct PaneTabs<Value: Hashable>: View {
    struct Item {
        let value: Value
        let title: String
        init(_ title: String, _ value: Value) { self.title = title; self.value = value }
    }

    let label: String
    let items: [Item]
    @Binding var selection: Value

    var body: some View {
        TabRow {
            ForEach(items, id: \.value) { item in
                Button { selection = item.value } label: { Text(item.title).lineLimit(1).frame(maxWidth: .infinity) }
                    .buttonStyle(TabStyle(isSelected: item.value == selection))
                    .focusable(false)
            }
        }
        .padding(Space.xxs)
        .background(Color.quietFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
        .contentShape(.focusEffect, .rect(cornerRadius: Radius.control, style: .continuous))
        // Only with keyboard navigation on. A click leaves the keyboard where it was.
        .focusable(interactions: .activate)
        .onMoveCommand { direction in
            if direction == .left { move(-1) } else if direction == .right { move(1) }
        }
        // VoiceOver meets the system's own control: a group of tabs, one of them selected.
        .accessibilityRepresentation {
            Picker(label, selection: $selection) { ForEach(items, id: \.value) { Text($0.title).tag($0.value) } }.pickerStyle(.segmented).labelsHidden()
        }
    }

    private func move(_ step: Int) {
        guard let index = items.firstIndex(where: { $0.value == selection }), items.indices.contains(index + step) else { return }
        selection = items[index + step].value
    }
}

/// Fills the width. Each tab gets what its title needs and an equal share of the rest, so that a long title is cut last.
private struct TabRow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }, least = sizes.map(\.width).reduce(gaps(subviews), +)
        return CGSize(width: proposal.replacingUnspecifiedDimensions(by: CGSize(width: least, height: 0)).width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        let share = (bounds.width - widths.reduce(gaps(subviews), +)) / CGFloat(max(subviews.count, 1))
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths) {
            let width = max(width + share, 0)
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + Space.xxs
        }
    }

    private func gaps(_ subviews: Subviews) -> CGFloat { CGFloat(max(subviews.count - 1, 0)) * Space.xxs }
}

private struct TabStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, isSelected: isSelected) }

    private struct Face: View {
        let configuration: Configuration
        let isSelected: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovering = false

        var body: some View {
            // The corners of the tab and of its track share a centre.
            let shape = RoundedRectangle(cornerRadius: Radius.control - Space.xxs, style: .continuous)
            configuration.label
                .font(.buttonText)
                .foregroundStyle(!isEnabled ? Color.disabledText : isSelected || isHovering ? .primaryText : .secondaryText)
                .padding(.horizontal, Space.xs)
                .frame(minHeight: ControlHeight.regular - 2 * Space.xxs)
                .background {
                    if isSelected { shape.fill(Color.chosenTab).elevation(.low) } else if configuration.isPressed { shape.fill(Color.pressedFill) }
                }
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }
    }
}

// MARK: Nothing to show, and problems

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
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color.faintMark)
                .padding(.bottom, Space.xs)
                .accessibilityHidden(true)
            Text(title).font(.screenTitle)
            Text(detail).foregroundStyle(.secondary)
            actions.padding(.top, Space.s)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: 300)
        .padding(Space.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // A little above the middle, where the eye rests.
        .padding(.bottom, 48)
    }
}

/// A problem shown next to the control that caused it.
struct InlineError: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.meta)
            .foregroundStyle(ErrorText())
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: Fields

extension View {
    /// The box around something to type in or choose from.
    func fieldFrame(isFocused: Bool = false) -> some View { modifier(FieldFrame(isFocused: isFocused)) }

    /// A text field in the app's own box.
    func plainField() -> some View { modifier(PlainField()) }
}

private struct FieldFrame: ViewModifier {
    let isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        content
            .background(isEnabled ? Color.field : .quietFill, in: shape)
            .overlay {
                // The lines are for show, and must not take clicks from the text.
                ZStack {
                    if isHovering, isEnabled, !isFocused { shape.strokeBorder(Color.hoverFill, lineWidth: 3) }
                    shape.strokeBorder(isFocused ? Color.focusRing : isEnabled ? .controlBorder : .border, lineWidth: isFocused ? 2 : 1)
                }
                .allowsHitTesting(false)
            }
            .onHover { isHovering = $0 }
    }
}

private struct PlainField: ViewModifier {
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($isFocused).padding(.horizontal, 10).padding(.vertical, 7).fieldFrame(isFocused: isFocused)
    }
}
