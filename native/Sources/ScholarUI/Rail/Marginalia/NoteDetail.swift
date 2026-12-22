import AppKit
import ScholarCore
import SwiftUI

/// The note of a highlight, comment or note box. Click it to edit.
struct NoteDetail: View {
    let annotation: Annotation
    let edit: NoteEdit?
    let begin: () -> Void
    let end: (_ saving: Bool) -> Void

    var body: some View {
        ScrollView {
            Group {
                if let edit { editor(edit) } else { reader }
            }
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
        .onChange(of: annotation.note) { _, note in edit?.noteChanged(to: note) }
    }

    @ViewBuilder private var reader: some View {
        if annotation.note.isEmpty {
            Button("Add a note", systemImage: "pencil", action: begin).buttonStyle(SecondaryButtonStyle()).help("Write a note for this passage")
        } else {
            VStack(alignment: .leading, spacing: Space.m) {
                Text(annotation.note)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture(perform: begin)
                Button("Edit note", action: begin).buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func editor(_ edit: NoteEdit) -> some View {
        @Bindable var edit = edit
        return VStack(alignment: .leading, spacing: Space.s) {
            NoteField(text: $edit.text, finish: end)
                .frame(minHeight: 84, alignment: .top)
                .overlay(alignment: .topLeading) {
                    if edit.text.isEmpty { Text("Write your note…").foregroundStyle(.secondary).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .padding(Space.s)
                .fieldFrame(isFocused: true)
            HStack {
                Spacer()
                Button("Cancel") { end(false) }.buttonStyle(SecondaryButtonStyle()).help("Keep the note as it was (Esc)")
                Button("Save") { end(true) }.buttonStyle(PrimaryButtonStyle()).help("Save the note (⌘Return)")
            }
        }
    }
}

/// A text field as tall as its text, focused when it appears. Typing has its own undo history, so that Undo after
/// saving reaches the annotations and not a field that is gone.
struct NoteField: NSViewRepresentable {
    @Binding var text: String
    let finish: (_ saving: Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NoteFieldView {
        let view = NoteFieldView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.string = text
        view.font = MarkdownStyle.body
        view.textColor = .labelColor
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isContinuousSpellCheckingEnabled = true
        view.setAccessibilityLabel("Note")
        view.finish = { [coordinator = context.coordinator] in coordinator.parent.finish($0) }
        view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        return view
    }

    func updateNSView(_ view: NoteFieldView, context: Context) {
        context.coordinator.parent = self
        // An unfinished Korean or Japanese syllable must not be overwritten with its own echo.
        if view.string != text, !view.hasMarkedText() { view.string = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NoteFieldView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: NoteField
        private let history = UndoManager()
        init(_ parent: NoteField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { parent.text = view.string }
        }
        func undoManager(for view: NSTextView) -> UndoManager? { history }
    }
}

final class NoteFieldView: NSTextView {
    var finish: (_ saving: Bool) -> Void = { _ in }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // On the next turn, when SwiftUI has finished placing it.
        if window != nil { Task { [weak self] in self?.window?.makeFirstResponder(self) } }
    }

    override func cancelOperation(_ sender: Any?) { finish(false) }

    override func keyDown(with event: NSEvent) {
        if Self.isSave(event) { finish(true) } else { super.keyDown(with: event) }
    }

    // Command-Return arrives here first when no menu item uses it.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, Self.isSave(event) else { return super.performKeyEquivalent(with: event) }
        finish(true)
        return true
    }

    private static func isSave(_ event: NSEvent) -> Bool {
        (event.keyCode == 36 || event.keyCode == 76) && !event.modifierFlags.isDisjoint(with: [.command, .control])
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 16 }
        if textContainer.size.width != width { textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude) }
        layoutManager.ensureLayout(for: textContainer)
        return max(layoutManager.usedRect(for: textContainer).height, layoutManager.extraLineFragmentRect.maxY, 16).rounded(.up)
    }
}
