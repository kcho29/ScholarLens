import Foundation
import Observation
import ScholarCore

/// Asks questions about one document. Belongs to its conversation, so it outlives the pane.
@MainActor @Observable
final class DocumentChat {
    let documentID: String
    let conversation: Conversation
    var key: ChatKey { .document(documentID) }

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var sent: SentText?
    @ObservationIgnored private var room = ChatRoom()
    /// The chosen sections, for when the document is opened again.
    @ObservationIgnored private var chosen: (sections: [DocumentSection], indices: Set<Int>)?
    @ObservationIgnored private var pinnedPage: Int?

    /// What the reader was looking at when asking.
    private struct View {
        var page: Int
        /// False when the question was about other pages than the one on screen.
        var isShown = true
        var line: String
        var picture: Task<Data?, Never>?
    }
    @ObservationIgnored private var views: [String: View] = [:]

    private init(_ documentID: String, _ conversation: Conversation, _ app: AppModel) {
        self.documentID = documentID
        self.conversation = conversation
        self.app = app
    }

    static func of(_ documentID: String, in app: AppModel) -> DocumentChat {
        let conversation = app.conversations[.document(documentID)]
        return conversation.keeping { DocumentChat(documentID, conversation, app) }
    }

    // MARK: Sections

    func choose(_ indices: Set<Int>, in session: ReaderSession) {
        session.chatPage = nil
        session.activeSections = indices
        chosen = (session.sections, indices)
        pinnedPage = nil
    }

    /// Keep this page as the source even when following a link in the answer.
    func pinPage(in session: ReaderSession) {
        guard session.hasText(on: session.currentPage) else { return }
        choose([], in: session)
        session.chatPage = session.currentPage
        pinnedPage = session.currentPage
    }

    /// A new session starts without a choice. Give back the pinned page if it still has text,
    /// or the sections if the outline is still the same.
    func restoreSections(in session: ReaderSession) {
        guard session.chatPage == nil, session.activeSections.isEmpty else { return }
        if let pinnedPage, session.hasText(on: pinnedPage) { session.chatPage = pinnedPage }
        guard let chosen, !chosen.indices.isEmpty, chosen.sections == session.sections else { return }
        session.activeSections = chosen.indices
    }

    // MARK: Asking

    func ask(_ question: String, in session: ReaderSession) {
        guard let app, !conversation.reply.isActive, session.text != nil else { return }
        let message = ChatMessage(role: .user, content: question)
        app.append(message, to: key)
        look(for: message, in: session)
        answer(in: session)
    }

    func answerAgain(_ message: ChatMessage, in session: ReaderSession) {
        guard let app, !conversation.reply.isActive, session.text != nil, app.removeLastAnswer(message, from: key) else { return }
        answer(in: session, insteadOf: message)
    }

    /// For a question left without an answer, by stopping before the first word or by quitting.
    func answerLast(in session: ReaderSession) {
        guard let app, !conversation.reply.isActive, session.text != nil, let question = app.chats[key]?.last, question.role == .user else { return }
        if views[question.id] == nil { look(for: question, in: session) }
        answer(in: session)
    }

    func clear() {
        conversation.reply.cancel()
        sent = nil
        room = ChatRoom()
        views = [:]
        app?.setChat([], for: key)
    }

    /// Slides are pictures as much as text, and so are scans without text.
    private func look(for message: ChatMessage, in session: ReaderSession) {
        let isSlide = session.document.kind == .pptx
        guard isSlide || session.text?.hasText == false && session.renderCurrentPage != nil else { return }
        let picture = session.renderCurrentPage.map { render in Task { await render() } }
        // Only the last question carries its picture, so earlier ones need not be kept.
        for id in views.keys { views[id]?.picture = nil }
        views[message.id] = View(page: session.currentPage, line: "Currently viewing \(isSlide ? "Slide" : "Page") \(session.currentPage).", picture: picture)
    }

    private func answer(in session: ReaderSession, insteadOf old: ChatMessage? = nil) {
        guard let app, let text = session.text else { return }
        let sections = session.chatSections
        let key = key
        let settled = AppSettings()
        conversation.reply.start(pageCount: Self.pageCount(of: session)) { [weak self, weak app] in
            PreparedAnswer.events(from: app?.services.chat ?? StubChat(), settings: { app?.settings ?? settled }) {
                guard let self else { throw CancellationError() }
                return try await self.request(text, sections: sections)
            } shrink: {
                self?.shrink() ?? false
            }
        } onEnd: { [weak app] in
            app?.append($0, to: key)
        } onNothing: { [weak app, conversation] reason in
            if let old { app?.restoreAnswer(old, to: key, after: reason, conversation.reply) }
        }
    }

    /// Makes the next request shorter. The pages sent with forgotten questions are forgotten too.
    private func shrink() -> Bool {
        sent = nil
        return room.shrink(app?.chats[key] ?? [])
    }

    private func request(_ text: DocumentText, sections: [DocumentSection]) async throws -> ChatRequest {
        let history = room.recent(app?.chats[key] ?? [])
        guard let question = history.last(where: { $0.role == .user }) else { throw CancellationError() }
        let before = sent, share = room.share
        let sent = await Task.detached(priority: .userInitiated) {
            SentText.next(after: before, text, sections: sections, question: question, share: share)
        }.value
        // Decided for every attempt, as the source may have changed before a retry.
        if let page = views[question.id]?.page {
            views[question.id]?.isShown = sections.isEmpty || sections.contains { $0.startPage <= page && page <= $0.endPage }
        }
        let view = views[question.id]
        let picture = view?.isShown == true ? await view?.picture?.value : nil
        // Clearing the chat meanwhile has forgotten all of this, and it must stay forgotten.
        try Task.checkCancellation()
        self.sent = sent
        let messages = history.map { message in
            var message = message
            let line = views[message.id].flatMap { $0.isShown ? $0.line : nil }
            message.content = [sent.additions[message.id], line, message.content].compactMap { $0 }.joined(separator: "\n\n")
            return message
        }
        return ChatRequest(messages: messages, context: sent.context, image: picture)
    }

    /// The text leaves out references, so the viewer knows better, once it is ready.
    static func pageCount(of session: ReaderSession) -> Int { max(session.pageCount, session.text?.pages.last?.number ?? 0) }
}
