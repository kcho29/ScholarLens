import AppKit
import ScholarCore

/// Changes to one document's annotations, each undoable through the window's undo manager.
/// Use it for changes a person makes; replies from the assistant go straight to `AppModel`.
@MainActor
public final class AnnotationEditor {
    private let model: AppModel
    private let documentID: String
    private weak var session: ReaderSession?
    private let undoManager: @MainActor () -> UndoManager?
    private weak var usedUndoManager: UndoManager?
    private var isInvalidated = false

    public init(model: AppModel, session: ReaderSession, undoManager: @escaping @MainActor () -> UndoManager?) {
        self.model = model
        self.session = session
        self.undoManager = undoManager
        documentID = session.document.id
    }

    /// Call when the document closes, so Undo cannot change a document nobody can see.
    /// Later changes are still saved, only not undoable.
    public func invalidate() {
        isInvalidated = true
        usedUndoManager?.removeAllActions(withTarget: self)
    }

    public func annotation(_ id: String) -> Annotation? {
        model.annotations(for: documentID).first { $0.id == id }
    }

    /// Carries out a selection action. Returns the new annotation, or nil when nothing is stored.
    @discardableResult
    public func perform(_ action: SelectionAction, on selection: TextSelection, continuation: [PageRects] = []) -> Annotation? {
        let text = selection.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var annotation = Annotation(kind: .highlight, page: selection.page, text: text, before: selection.before, rects: selection.rects, continuation: continuation.isEmpty ? nil : continuation)
        let name: String
        switch action {
        case .copy:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            return nil
        case .highlight(let color):
            annotation.color = color
            name = "Highlight"
        case .comment(let note):
            let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !note.isEmpty else { return nil }
            annotation.kind = .comment
            annotation.note = note
            name = "Comment"
        case .define:
            annotation.kind = .assistant(.define)
            name = "Define"
        case .explain(let question):
            let question = question?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            annotation.kind = .assistant(.explain)
            annotation.prompt = question.isEmpty ? nil : question
            name = "Explain"
        case .crossReference:
            annotation.kind = .assistant(.crossReference)
            name = "Cross-Reference"
        }
        add(annotation, actionName: name)
        // Here and not in the rail, which may be hidden.
        if annotation.kind.isAssistant { model.marginalia.askFirstQuestion(of: annotation.id, in: documentID) }
        return annotation
    }

    /// Adds an annotation and opens it in the rail.
    public func add(_ annotation: Annotation, actionName: String) {
        insert(annotation, at: model.annotations(for: documentID).count, actionName: actionName)
        session?.activeAnnotationID = annotation.id
        session?.railTab = .marginalia
    }

    public func delete(_ id: String) {
        guard let kind = annotation(id)?.kind else { return }
        remove(id, actionName: kind == .textBox ? "Delete Note" : "Delete Annotation")
    }

    /// Removes every annotation in the document as one step.
    public func deleteAll() {
        let old = model.annotations(for: documentID)
        guard !old.isEmpty else { return }
        model.setAnnotations([], for: documentID)
        closeThread(ifIn: old)
        register("Delete All Annotations") { $0.restore(old) }
    }

    public func setNote(_ note: String, of id: String) { set(\.note, to: note, of: id, actionName: "Edit Note") }
    public func setColor(_ color: HighlightColor, of id: String) { set(\.color, to: color, of: id, actionName: "Change Color") }
    public func setFrame(_ frame: PercentRect, of id: String) { set(\.frame, to: frame, of: id, actionName: "Move Note") }

    // MARK: Steps and their inverses

    /// Only the changed field is restored, so undoing a move keeps a reply that arrived since.
    private func set<Value: Equatable>(_ field: WritableKeyPath<Annotation, Value>, to value: Value, of id: String, actionName: String) {
        guard let old = annotation(id)?[keyPath: field], old != value else { return }
        model.updateAnnotation(id, in: documentID) { $0[keyPath: field] = value }
        register(actionName) { $0.set(field, to: old, of: id, actionName: actionName) }
    }

    private func insert(_ annotation: Annotation, at index: Int, actionName: String) {
        var list = model.annotations(for: documentID)
        // A note can still be open when its document is deleted.
        guard model.documents.contains(where: { $0.id == documentID }), !list.contains(where: { $0.id == annotation.id }) else { return }
        list.insert(annotation, at: min(index, list.count))
        model.setAnnotations(list, for: documentID)
        register(actionName) { $0.remove(annotation.id, actionName: actionName) }
    }

    private func remove(_ id: String, actionName: String) {
        var list = model.annotations(for: documentID)
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        // Taken now, not when it was added, so a thread comes back with its messages.
        let removed = list.remove(at: index)
        model.setAnnotations(list, for: documentID)
        closeThread(ifIn: [removed])
        register(actionName) { $0.insert(removed, at: index, actionName: actionName) }
    }

    /// Keeps what was added since the deletion, for example by an import.
    private func restore(_ old: [Annotation]) {
        let restored = Set(old.map(\.id))
        model.setAnnotations(old + model.annotations(for: documentID).filter { !restored.contains($0.id) }, for: documentID)
        register("Delete All Annotations") { $0.deleteAll() }
    }

    private func closeThread(ifIn removed: [Annotation]) {
        guard let active = session?.activeAnnotationID, removed.contains(where: { $0.id == active }) else { return }
        session?.activeAnnotationID = nil
    }

    private func register(_ actionName: String, _ inverse: @escaping @MainActor (AnnotationEditor) -> Void) {
        guard !isInvalidated, let manager = undoManager() else { return }
        usedUndoManager = manager
        // The undo manager does not retain its target. Capturing self keeps it valid until `invalidate`.
        manager.registerUndo(withTarget: self) { [self] _ in
            MainActor.assumeIsolated {
                // Undo must not bring back data for a document that was deleted.
                guard model.documents.contains(where: { $0.id == documentID }) else { return }
                inverse(self)
            }
        }
        manager.setActionName(actionName)
    }
}
