import ScholarCore
import SwiftUI

/// The document's annotations, or the one that is open.
struct MarginaliaPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession
    @State private var showsPassage = false
    @State private var lastOpened: String?

    var body: some View {
        let annotations = model.annotations(for: session.document.id)
        Group {
            if let active = annotations.first(where: { $0.id == session.activeAnnotationID }) {
                VStack(spacing: 0) {
                    header(active)
                    if !active.passage.isEmpty { passage(active) }
                    Hairline()
                    if active.kind.isAssistant {
                        ThreadDetail(annotation: active, session: session)
                    } else {
                        note(active)
                    }
                }
                .id(active.id)
            } else if annotations.isEmpty, session.document.kind == .pptx {
                EmptyPane("No notes on presentations", symbol: "highlighter", detail: "Highlights and notes work in PDFs and articles. Ask about these slides under Document.")
            } else if annotations.isEmpty {
                EmptyPane("No annotations yet", symbol: "highlighter", detail: "Select text in the document to highlight it, add a note or ask about it.")
            } else {
                AnnotationList(
                    annotations: annotations, lastOpened: lastOpened,
                    conversation: { model.marginalia.conversation($0, in: session.document.id) },
                    open: session.showAnnotation, delete: { editor.delete($0) }, deleteAll: { editor.deleteAll() }
                )
            }
        }
        .background(WindowReader { window in model.marginalia.undoManager = { [weak window] in window?.undoManager } })
        .onChange(of: session.activeAnnotationID, initial: true) { old, new in
            if let new { lastOpened = new }
            // A quote belongs to the thread it was made in.
            if old != new { session.pendingQuote = nil }
        }
    }

    private var editor: AnnotationEditor { model.marginalia.editor(for: session) }

    private func header(_ annotation: Annotation) -> some View {
        HStack(spacing: Space.s) {
            Button { session.activeAnnotationID = nil } label: { Label("Back to list", systemImage: "chevron.left").labelStyle(.iconOnly) }
                .keyboardShortcut("[", modifiers: [.command, .option])
                .help("Back to list (⌥⌘[)")
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(annotation.kind.title).font(.paneTitle).lineLimit(1)
                Text("Page \(annotation.page)").font(.meta).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { session.showAnnotation(annotation) } label: { Label("Show on page", systemImage: "text.viewfinder").labelStyle(.iconOnly) }
                .keyboardShortcut("j", modifiers: .command)
                .help("Show on page (⌘J)")
            Button { editor.delete(annotation.id) } label: { Label("Delete", systemImage: "trash").labelStyle(.iconOnly) }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .help("Delete this annotation (⌥⌘⌫)")
        }
        .buttonStyle(ToolButtonStyle())
        .padding(.horizontal, Space.s)
        .frame(height: 40)
    }

    /// The words this is about: two lines of them, or all after a click.
    private func passage(_ annotation: Annotation) -> some View {
        HStack(alignment: .top, spacing: Space.xs) {
            Group {
                if showsPassage {
                    PassageText(text: annotation.passage)
                } else {
                    Text(annotation.passage).font(.passage).lineSpacing(2).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.leading, 11)
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(annotation.markColor ?? Color.primary.opacity(0.25)).frame(width: 3) }
            .contentShape(.rect)
            .onTapGesture { if !showsPassage { showsPassage = true } }
            Button { showsPassage.toggle() } label: {
                Label(showsPassage ? "Hide selection" : "Show selection", systemImage: showsPassage ? "chevron.up" : "chevron.down")
                    .labelStyle(.iconOnly)
                    .font(.caption)
            }
            .buttonStyle(ToolButtonStyle(minWidth: 24))
            .help(showsPassage ? "Show less of the passage" : "Show the whole passage")
        }
        .padding(.leading, Space.l)
        .padding(.trailing, Space.s)
        .padding(.bottom, Space.m)
    }

    private func note(_ annotation: Annotation) -> some View {
        let threads = model.marginalia
        return NoteDetail(
            annotation: annotation, edit: threads.noteEdit.flatMap { $0.id == annotation.id ? $0 : nil },
            begin: { threads.beginNoteEdit(of: annotation, with: editor) }, end: { threads.endNoteEdit(saving: $0) }
        )
        .onDisappear { if threads.noteEdit?.id == annotation.id { threads.endNoteEdit(saving: true) } }
    }
}

/// Short passages take their own height; long ones scroll.
struct PassageText: View {
    let text: String
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            Text(text)
                .font(.passage)
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .frame(height: min(height, 160))
    }
}

/// Reports the window it is placed in.
private struct WindowReader: NSViewRepresentable {
    let found: @MainActor (NSWindow) -> Void

    final class Probe: NSView {
        var found: @MainActor (NSWindow) -> Void = { _ in }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let window { found(window) }
        }
    }

    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = found
        return probe
    }
    func updateNSView(_ probe: Probe, context: Context) {}
}
