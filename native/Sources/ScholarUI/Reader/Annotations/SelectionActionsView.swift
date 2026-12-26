import ScholarCore
import SwiftUI

/// Which face of the bar is showing, and what has been typed.
@MainActor @Observable
public final class SelectionActionsState {
    public var input: SelectionInput?
    public var text = ""
    /// Drops labels where the viewer is narrow.
    public var isCompact = false

    public init(input: SelectionInput? = nil) { self.input = input }
}

/// Actions for selected text. Any viewer can show it, most easily through `SelectionActionsPresenter`.
public struct SelectionActionsView: View {
    @Bindable private var state: SelectionActionsState
    private let perform: (SelectionAction) -> Void
    private let dismiss: () -> Void
    private let sizeChanged: (CGSize) -> Void

    /// `sizeChanged` lets the container move the bar when typing makes it larger.
    public init(state: SelectionActionsState, perform: @escaping (SelectionAction) -> Void, dismiss: @escaping () -> Void, sizeChanged: @escaping (CGSize) -> Void = { _ in }) {
        self.state = state
        self.perform = perform
        self.dismiss = dismiss
        self.sizeChanged = sizeChanged
    }

    public var body: some View {
        Group {
            if let input = state.input { inputRow(input) } else { actionRow }
        }
        .background(Color.raised, in: shape)
        .overlay { shape.strokeBorder(Color.border) }
        .background {
            // Escape closes the bar whichever control has focus.
            Button("Close", action: cancel).keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
        }
        .fixedSize()
        .onGeometryChange(for: CGSize.self, of: \.size, action: sizeChanged)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection actions")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Radius.container, style: .continuous) }

    private var actionRow: some View {
        HStack(spacing: Space.xs) {
            ForEach(Array(HighlightColor.allCases.enumerated()), id: \.element) { index, color in
                Button { perform(.highlight(color)) } label: { Swatch(color: color) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.control, .command])
                    .help("Highlight in \(color.rawValue) (⌃⌘\(index + 1))")
                    .accessibilityLabel("Highlight in \(color.rawValue)")
            }
            BarDivider()
            action("Comment", symbol: "text.bubble", key: "n", help: "Add a comment (⌃⌘N)") { state.input = .comment }
            action("Define", symbol: "character.book.closed", key: "l", help: "Define the selection (⌃⌘L)") { perform(.define) }
            action("Explain", symbol: "questionmark.circle", key: "e", help: "Explain the selection, with an optional question (⌃⌘E)") { state.input = .explain }
            action("Cross-reference", symbol: "doc.on.doc", key: "r", help: "Find the selection in this project’s other papers (⌃⌘R)") { perform(.crossReference) }
            BarDivider()
            Button("Copy", systemImage: "square.on.square") { perform(.copy) }
                .labelStyle(.iconOnly)
                .help("Copy (⌘C)")
                .frame(minWidth: 24, minHeight: 24)
        }
        .buttonStyle(BarButtonStyle())
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xs)
    }

    @ViewBuilder private func action(_ title: String, symbol: String, key: KeyEquivalent, help: String, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            if state.isCompact { Image(systemName: symbol) } else { Text(title) }
        }
        .keyboardShortcut(key, modifiers: [.control, .command])
        .help(help)
        .accessibilityLabel(title)
    }

    private func inputRow(_ input: SelectionInput) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            SubmitField(
                text: $state.text,
                placeholder: input == .comment ? "Write a comment" : "In simple terms, for a beginner…",
                label: input == .comment ? "Comment" : "Question",
                lines: input == .comment ? 2...6 : 1...4,
                submit: submit,
                cancel: cancel
            )
            HStack(spacing: Space.s) {
                if input == .explain {
                    Text("Leave empty for a general explanation.").font(.meta).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel).buttonStyle(SecondaryButtonStyle())
                Button(input == .comment ? "Add Comment" : "Explain", action: submit)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(input == .comment && isBlank)
            }
            .controlSize(.small)
        }
        .padding(Space.m)
        .frame(width: state.isCompact ? 280 : 360)
    }

    private var isBlank: Bool { state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func submit() {
        switch state.input {
        case .comment where !isBlank: perform(.comment(state.text))
        case .explain: perform(.explain(isBlank ? nil : state.text))
        default: break
        }
    }

    /// Steps back from typing to the actions first, then closes.
    private func cancel() {
        guard state.input != nil else { return dismiss() }
        state.input = nil
        state.text = ""
    }
}

/// The initial means the colours can be told apart without seeing colour.
private struct Swatch: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var needsLetters
    let color: HighlightColor

    var body: some View {
        Circle()
            .fill(Color(nsColor: HighlightPalette.fill(color)))
            .strokeBorder(Color(nsColor: HighlightPalette.outline(HighlightPalette.fill(color))))
            .overlay {
                if needsLetters { Text(color.label.prefix(1)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.black.opacity(0.75)) }
            }
            .frame(width: 16, height: 16)
            .frame(width: 18, height: 24)
    }
}

private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .font(.buttonText)
                .foregroundStyle(Color.primaryText)
                .padding(.horizontal, 7)
                .frame(minHeight: ControlHeight.regular)
                .background(configuration.isPressed ? Color.pressedFill : isHovering ? .hoverFill : .clear, in: .rect(cornerRadius: Radius.control, style: .continuous))
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }
    }
}

/// A wrapping field that grows with its text. Return submits and Shift-Return adds a line.
///
/// AppKit's command hook is used rather than SwiftUI's key presses because it stays quiet while
/// an input method is composing: Return then finishes the syllable instead of the comment.
private struct SubmitField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let label: String
    let lines: ClosedRange<Int>
    let submit: () -> Void
    let cancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusedField(wrappingLabelWithString: "")
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.drawsBackground = true
        field.backgroundColor = .field
        field.font = .systemFont(ofSize: NSFont.systemFontSize)
        field.delegate = context.coordinator
        // The cell is what VoiceOver reads.
        field.cell?.setAccessibilityLabel(label)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        field.placeholderString = placeholder
        if field.stringValue != text { field.stringValue = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView field: NSTextField, context: Context) -> CGSize? {
        guard let cell = field.cell, let width = proposal.width, width.isFinite else { return nil }
        let line = ceil(NSLayoutManager().defaultLineHeight(for: field.font ?? .systemFont(ofSize: NSFont.systemFontSize)))
        let padding = cell.cellSize(forBounds: CGRect(x: 0, y: 0, width: 10_000, height: 10_000)).height - line * CGFloat(max(1, field.stringValue.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count))
        let wanted = cell.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 10_000)).height
        return CGSize(width: width, height: max(line * CGFloat(lines.lowerBound) + padding, min(wanted, line * CGFloat(lines.upperBound) + padding)))
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SubmitField
        init(_ parent: SubmitField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
            field.invalidateIntrinsicContentSize()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline):
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    textView.insertNewlineIgnoringFieldEditor(nil)
                } else {
                    parent.text = textView.string
                    parent.submit()
                }
                return true
            case #selector(NSResponder.cancelOperation):
                parent.cancel()
                return true
            default:
                return false
            }
        }
    }

    private final class FocusedField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            // Not during SwiftUI's update.
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                window?.makeFirstResponder(self)
            }
        }
    }
}
