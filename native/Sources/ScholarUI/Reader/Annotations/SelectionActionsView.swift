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
    @FocusState private var isTyping: Bool

    public init(state: SelectionActionsState, perform: @escaping (SelectionAction) -> Void, dismiss: @escaping () -> Void) {
        self.state = state
        self.perform = perform
        self.dismiss = dismiss
    }

    public var body: some View {
        Group {
            if let input = state.input { inputRow(input) } else { actionRow }
        }
        .background(.regularMaterial, in: shape)
        .overlay { shape.strokeBorder(.separator) }
        .background {
            // Escape closes the bar whichever control has focus.
            Button("Close", action: cancel).keyboardShortcut(.cancelAction).hidden().accessibilityHidden(true)
        }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Selection actions")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 9, style: .continuous) }

    private var actionRow: some View {
        HStack(spacing: Space.xs) {
            ForEach(Array(HighlightColor.allCases.enumerated()), id: \.element) { index, color in
                Button { perform(.highlight(color)) } label: { Swatch(color: color) }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.control, .command])
                    .help("Highlight in \(color.rawValue) (⌃⌘\(index + 1))")
                    .accessibilityLabel("Highlight in \(color.rawValue)")
            }
            Divider().frame(height: 18).padding(.horizontal, 2)
            action("Comment", symbol: "text.bubble", key: "n", help: "Add a comment (⌃⌘N)") { state.input = .comment }
            action("Define", symbol: "character.book.closed", key: "l", help: "Define the selection (⌃⌘L)") { perform(.define) }
            action("Explain", symbol: "questionmark.circle", key: "e", help: "Explain the selection, with an optional question (⌃⌘E)") { state.input = .explain }
            action("Cross-reference", symbol: "doc.on.doc", key: "r", help: "Find the selection in this project’s other papers (⌃⌘R)") { perform(.crossReference) }
            Divider().frame(height: 18).padding(.horizontal, 2)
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
            TextField(
                input == .comment ? "Comment" : "Question",
                text: $state.text,
                prompt: Text(input == .comment ? "Write a comment" : "In simple terms, for a beginner…"),
                axis: .vertical
            )
            .lineLimit(input == .comment ? 2...6 : 1...4)
            .textFieldStyle(.roundedBorder)
            .focused($isTyping)
            .onKeyPress(keys: [.return], phases: .down) { press in
                if press.modifiers.contains(.shift) {
                    // The field ends editing on Return, so ask its editor for the line break directly.
                    NSApp.sendAction(#selector(NSTextView.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                } else {
                    submit()
                }
                return .handled
            }
            HStack(spacing: Space.s) {
                if input == .explain {
                    Text("Leave empty for a general explanation.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel", action: cancel)
                Button(input == .comment ? "Add Comment" : "Explain", action: submit)
                    .buttonStyle(.borderedProminent)
                    .disabled(input == .comment && isBlank)
            }
            .controlSize(.small)
        }
        .padding(Space.m)
        .frame(width: state.isCompact ? 280 : 360)
        .onAppear { isTyping = true }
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
    let color: HighlightColor

    var body: some View {
        Circle()
            .fill(Color(nsColor: HighlightPalette.fill(color)))
            .strokeBorder(Color(nsColor: HighlightPalette.outline(HighlightPalette.fill(color))).opacity(0.6))
            .overlay {
                Text(color.label.prefix(1)).font(.system(size: 10, weight: .semibold)).foregroundStyle(.black.opacity(0.75))
            }
            .frame(width: 18, height: 18)
            .frame(width: 24, height: 24)
    }
}

private struct BarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Label(configuration: configuration) }

    private struct Label: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 5)
                .frame(minHeight: 24)
                .background(.primary.opacity(configuration.isPressed ? 0.14 : isHovering ? 0.07 : 0), in: .rect(cornerRadius: 5))
                .contentShape(.rect)
                .onHover { isHovering = $0 }
        }
    }
}
