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
                    Hairline()
                    if !active.passage.isEmpty {
                        passage(active)
                        Hairline()
                    }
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
            Button { session.activeAnnotationID = nil } label: { Label("Back to list", systemImage: "chevron.left").labelStyle(.iconOnly).frame(width: 20, height: 20) }
                .keyboardShortcut("[", modifiers: [.command, .option])
                .help("Back to list (⌥⌘[)")
            VStack(alignment: .leading, spacing: 0) {
                Text(annotation.kind.title).font(.paneTitle).lineLimit(1)
                Text("Page \(annotation.page)").font(.meta).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button { session.showAnnotation(annotation) } label: { Text("Show on page").padding(.horizontal, Space.s) }
                .keyboardShortcut("j", modifiers: .command)
                .help("Go to this passage in the document (⌘J)")
            Button { editor.delete(annotation.id) } label: { Label("Delete", systemImage: "trash").labelStyle(.iconOnly).frame(width: 20, height: 20) }
                .keyboardShortcut(.delete, modifiers: [.command, .option])
                .help("Delete this annotation (⌥⌘⌫)")
        }
        .buttonStyle(ToolButtonStyle())
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.s)
    }

    private func passage(_ annotation: Annotation) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Button { showsPassage.toggle() } label: {
                HStack {
                    Text(showsPassage ? "Hide selection" : "Show selection")
                    Spacer()
                    Image(systemName: showsPassage ? "chevron.up" : "chevron.down").accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if showsPassage { PassageText(text: annotation.passage) }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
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
