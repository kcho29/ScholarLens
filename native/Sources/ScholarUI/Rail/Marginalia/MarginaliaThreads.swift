import Foundation
import Observation
import ScholarCore

/// Asks the questions of annotation threads and saves the answers. It belongs to the app and not to the rail, so a
/// question is sent, and its answer kept, whatever is on screen.
@MainActor @Observable
final class MarginaliaThreads {
    /// The note being edited in the rail. Kept here so that leaving it in any way, quitting included, saves it.
    private(set) var noteEdit: NoteEdit?

    @ObservationIgnored private unowned let app: AppModel
    /// Page counts of documents that have been open. The text alone does not tell: it stops at the references.
    @ObservationIgnored private var pageCounts: [String: Int] = [:]
    /// Of threads that have outgrown the model.
    @ObservationIgnored private var rooms: [String: ChatRoom] = [:]
    @ObservationIgnored private var open: (session: ReaderSession, editor: AnnotationEditor)?
    /// The history of the window the rail is in, which the page uses too. One history keeps the steps in order.
    @ObservationIgnored var undoManager: @MainActor () -> UndoManager? = { nil }

    init(app: AppModel) { self.app = app }

    // MARK: Questions

    /// Sends a new thread's own question. The question is saved first, and a thread that has one is never asked again
    /// by itself: not when it is opened, restored by Undo or loaded after a relaunch.
    func askFirstQuestion(of id: String, in documentID: String) {
        guard let thread = annotation(id, in: documentID), thread.messages.isEmpty, let question = Self.firstQuestion(for: thread) else { return }
        ask(question, in: id, of: documentID)
    }

    /// Adds a question to a thread and answers it. False while the thread is still answering.
    @discardableResult
    func ask(_ question: String, in id: String, of documentID: String) -> Bool {
        guard annotation(id, in: documentID) != nil, !conversation(id, in: documentID).reply.isActive else { return false }
        app.updateAnnotation(id, in: documentID) { $0.messages.append(ChatMessage(role: .user, content: question)) }
        return answer(id, in: documentID)
    }

    /// Answers the last question of a thread.
    @discardableResult
    func answer(_ id: String, in documentID: String, insteadOf old: ChatMessage? = nil) -> Bool {
        conversation(id, in: documentID).reply.start(pageCount: pageCount(of: documentID)) { [unowned self] in
            events(for: id, in: documentID)
        } onEnd: { [weak app] message in
            app?.updateAnnotation(id, in: documentID) { $0.messages.append(message) }
        } onNothing: { [weak self] reason in
            guard let self, let old, annotation(id, in: documentID)?.messages.last?.role == .user else { return }
            app.updateAnnotation(id, in: documentID) { $0.messages.append(old) }
            app.endAskingAgain(reason, conversation(id, in: documentID).reply)
        }
    }

    /// Replaces the last answer with a new one.
    func answerAgain(_ message: ChatMessage, in id: String, of documentID: String) {
        guard !conversation(id, in: documentID).reply.isActive, annotation(id, in: documentID)?.messages.last?.id == message.id else { return }
        app.updateAnnotation(id, in: documentID) { $0.messages.removeLast() }
        answer(id, in: documentID, insteadOf: message)
    }

    func conversation(_ id: String, in documentID: String) -> Conversation {
        app.conversations[.annotation(documentID: documentID, id: id)]
    }

    /// The web app's questions, word for word.
    static func firstQuestion(for annotation: Annotation) -> String? {
        guard case .assistant(let action) = annotation.kind else { return nil }
        let text = annotation.text
        switch action {
        case .define:
            return "Define \"\(text)\". Provide a general definition drawing on broad academic knowledge, then explain how it is used in this specific context."
        case .explain:
            let ending = annotation.prompt.flatMap { $0.isEmpty ? nil : "Focus: \($0)" }
                ?? "Keep your explanation concise and focused on just what is highlighted. Use the surrounding document context only as background reference."
            return "Briefly explain this highlighted passage: \"\(text)\"\n\n\(ending)"
        case .crossReference:
            return "How is \"\(text)\" used or defined in other papers in this project?"
        }
    }

    /// One request, from waiting for the model and the document's text to the end of the answer. Ending the stream
    /// at any point stops all of it.
    private func events(for id: String, in documentID: String) -> AsyncThrowingStream<ChatEvent, Error> {
        let settled = app.settings
        // Waiting must not keep the app model alive, and nothing below may run without it.
        return PreparedAnswer.events(from: app.services.chat, settings: { [weak app] in app?.settings ?? settled }) { [weak app] in
            guard app != nil else { throw CancellationError() }
            try await self.waitForModel()
            return try await self.request(for: id, in: documentID)
        } shrink: { [weak app] in
            guard app != nil, let messages = self.annotation(id, in: documentID)?.messages else { return false }
            return self.rooms[id, default: ChatRoom()].shrink(messages)
        }
    }

    private func request(for id: String, in documentID: String) async throws -> ChatRequest {
        let app = app
        guard let document = app.documents.first(where: { $0.id == documentID }), let thread = annotation(id, in: documentID) else { throw CancellationError() }
        let store = app.services.store, extractor = app.services.extractor
        // Waits when the document has only just been opened. A document without readable text still has its passage.
        var text: DocumentText
        do { text = try await extractor.extract(document, at: store.fileURL(for: document)).text } catch {
            try Task.checkCancellation()
            text = DocumentText(pages: [])
        }
        // The viewer may have unlocked a PDF that cannot be read without its password.
        if !text.hasText, let open = app.reader, open.document.id == documentID, let unlocked = open.text { text = unlocked }
        var others: [DocumentSearch.Source]?
        if thread.kind == .assistant(.crossReference) {
            others = try await extractor.sources(for: app.documents.filter { $0.projectID == document.projectID && $0.id != documentID }, at: { store.fileURL(for: $0) })
        }
        let context = await Self.context(for: thread, name: document.name, text: text, others: others, share: rooms[id]?.share ?? 1)
        try Task.checkCancellation()
        // Read again, for the messages as they are now.
        guard let messages = annotation(id, in: documentID)?.messages else { throw CancellationError() }
        let total = max(pageCount(of: documentID), text.pages.last?.number ?? 1, thread.page)
        return ChatRequest(
            messages: rooms[id]?.recent(messages) ?? messages, context: context,
            guidance: thread.kind == .assistant(.define) ? .definition(page: thread.page, of: total) : .guarded(page: thread.page, of: total)
        )
    }

    /// Off the main thread: comparing with a whole folder takes a while.
    private nonisolated static func context(for thread: Annotation, name: String, text: DocumentText, others: [DocumentSearch.Source]?, share: Int) async -> String {
        if let others {
            ContextBuilder.crossReferenceContext(text, name: name, selection: thread.text, page: thread.page, before: thread.before, others: others, share: share)
        } else {
            ContextBuilder.spoilerSafeContext(text, selection: thread.text, page: thread.page, before: thread.before, limit: 4000 / share)
        }
    }

    /// Returns once the assistant is set up, here or in Settings.
    private func waitForModel() async throws {
        let manager = app.modelManager
        if manager.readiness != .ready { await manager.start() }
        try Task.checkCancellation()
        while manager.readiness != .ready {
            let (changes, signal) = AsyncStream<Void>.makeStream()
            withObservationTracking { _ = manager.readiness } onChange: { signal.finish() }
            for await _ in changes {}
            try Task.checkCancellation()
        }
    }

    private func annotation(_ id: String, in documentID: String) -> Annotation? {
        app.annotations(for: documentID).first { $0.id == id }
    }

    private func pageCount(of documentID: String) -> Int {
        if let session = app.reader, session.document.id == documentID, session.pageCount > 0 { pageCounts[documentID] = session.pageCount }
        return pageCounts[documentID] ?? 0
    }

    // MARK: Editing

    /// The editor for changes made in the rail. It lasts as long as the document is open, so that Undo still works
    /// after the rail has shown something else.
    func editor(for session: ReaderSession) -> AnnotationEditor {
        if let open, open.session === session { return open.editor }
        closeEditor()
        let editor = AnnotationEditor(model: app, session: session) { [weak self] in self?.undoManager() }
        open = (session, editor)
        watchReader()
        return editor
    }

    private func watchReader() {
        withObservationTracking { _ = app.reader } onChange: { [weak self] in
            // Fires before the change lands, so look on the next turn.
            Task { @MainActor in
                guard let self, let open = self.open else { return }
                if open.session === self.app.reader { self.watchReader() } else { self.closeEditor() }
            }
        }
    }

    private func closeEditor() {
        guard let open else { return }
        endNoteEdit(saving: true)
        open.editor.invalidate()
        self.open = nil
    }

    func beginNoteEdit(of annotation: Annotation, with editor: AnnotationEditor) {
        guard noteEdit?.id != annotation.id else { return }
        endNoteEdit(saving: true)
        noteEdit = NoteEdit(annotation: annotation, editor: editor)
    }

    func endNoteEdit(saving: Bool) {
        guard let edit = noteEdit else { return }
        noteEdit = nil
        if saving { edit.save() }
    }
}

/// A note that is being changed. It knows its annotation, so it can never be saved to another one.
@MainActor @Observable
final class NoteEdit {
    let id: String
    var text: String
    @ObservationIgnored private var saved: String
    @ObservationIgnored private let isTextBox: Bool
    @ObservationIgnored private let editor: AnnotationEditor

    init(annotation: Annotation, editor: AnnotationEditor) {
        id = annotation.id
        text = annotation.note
        saved = annotation.note
        isTextBox = annotation.kind == .textBox
        self.editor = editor
    }

    /// The note was changed on the page, or by Undo. Follows it unless something else has been typed here.
    func noteChanged(to note: String) {
        if text == saved { text = note }
        saved = note
    }

    fileprivate func save() {
        guard text != saved else { return }
        let isBlank = text.allSatisfy(\.isWhitespace)
        // As on the page, where an empty note could not be seen.
        if isBlank, isTextBox { editor.delete(id) } else { editor.setNote(isBlank ? "" : text, of: id) }
    }
}
