import Foundation
import Observation
import ScholarCore

/// Asks questions about every document of a project, or of the library. Belongs to its conversation, so it
/// outlives the pane.
@MainActor @Observable
final class ProjectChat {
    enum Problem: LocalizedError {
        case noDocuments, nothingReadable, nothingRead

        var errorDescription: String? {
            switch self {
            case .noDocuments: "There are no documents here to search. Add some and try again."
            case .nothingRead: "Spoiler Guard is on, and there is no text up to the pages you have reached. Read on, or turn it off in Settings."
            case .nothingReadable: "None of these documents has readable text, so there is nothing to search."
            }
        }
    }

    struct Reading: Equatable { var done: Int, total: Int }

    /// Nil covers the whole library.
    let projectID: String?
    let conversation: Conversation
    var key: ChatKey { projectID.map(ChatKey.project) ?? .wholeLibrary }

    /// Set while documents are being read for a question.
    private(set) var reading: Reading?
    /// Documents that could not be used for the last question.
    private(set) var unreadable: [String] = []
    /// Where page references lead.
    private(set) var links = LinkedDocuments.none

    @ObservationIgnored private weak var app: AppModel?
    @ObservationIgnored private var run = 0
    @ObservationIgnored private var room = ChatRoom()

    private init(_ projectID: String?, _ conversation: Conversation, _ app: AppModel) {
        self.projectID = projectID
        self.conversation = conversation
        self.app = app
    }

    static func of(_ projectID: String?, in app: AppModel) -> ProjectChat {
        let conversation = app.conversations[.project(projectID)]
        return conversation.keeping { ProjectChat(projectID, conversation, app) }
    }

    // MARK: Asking

    func ask(_ question: String) {
        guard let app, !conversation.reply.isActive else { return }
        app.append(ChatMessage(role: .user, content: question), to: key)
        answer()
    }

    func answerAgain(_ message: ChatMessage) {
        guard let app, !conversation.reply.isActive, app.removeLastAnswer(message, from: key) else { return }
        answer(insteadOf: message)
    }

    /// For a question left without an answer, by stopping before the first word or by quitting.
    func answerLast() {
        guard let app, !conversation.reply.isActive, app.chats[key]?.last?.role == .user else { return }
        answer()
    }

    func clear() {
        conversation.reply.cancel()
        reading = nil
        unreadable = []
        room = ChatRoom()
        app?.setChat([], for: key)
    }

    private func answer(insteadOf old: ChatMessage? = nil) {
        let key = key
        let settled = AppSettings()
        conversation.reply.start { [weak self, weak app] in
            PreparedAnswer.events(from: app?.services.chat ?? StubChat(), settings: { app?.settings ?? settled }) {
                guard let self, let app else { throw CancellationError() }
                return try await self.request(app)
            } shrink: {
                guard let self, let app else { return false }
                return self.room.shrink(app.chats[key] ?? [])
            }
        } onEnd: { [weak app] in
            app?.append($0, to: key)
        } onNothing: { [weak app, conversation] reason in
            if let old { app?.restoreAnswer(old, to: key, after: reason, conversation.reply) }
        }
    }

    private func request(_ app: AppModel) async throws -> ChatRequest {
        run += 1
        let run = run
        defer { if run == self.run { reading = nil } }

        let documents = app.documents(in: projectID), history = room.recent(app.chats[key] ?? [])
        guard !documents.isEmpty else { throw Problem.noDocuments }
        guard let question = history.last(where: { $0.role == .user }) else { throw CancellationError() }
        let isGuarded = app.settings.spoilerGuardInProjectChat
        var pages = app.readingPositions
        // A document that has just been opened has no saved page yet.
        let open = app.reader
        if let open { pages[open.document.id] = open.currentPage }

        reading = Reading(done: 0, total: documents.count)
        let store = app.services.store
        var sources = try await app.services.extractor.sources(for: documents, at: { store.fileURL(for: $0) }, lastReadPages: pages) { [weak self] done, total in
            await self?.didRead(done, of: total, in: run)
        }
        try Task.checkCancellation()
        // The viewer may have unlocked a PDF that cannot be read without its password.
        if let open, let text = open.text, let index = sources.firstIndex(where: { $0.id == open.document.id }), !sources[index].text.hasText {
            sources[index].text = text
        }

        let context = await Task.detached(priority: .userInitiated) { [sources, share = room.share] in
            ContextBuilder.projectContext(sources, query: question.content, spoilerGuard: isGuarded, limit: 20_000 / share)
        }.value
        try Task.checkCancellation()
        unreadable = context.unreadable
        guard !context.text.isEmpty else { throw context.unread.isEmpty ? Problem.nothingReadable : .nothingRead }
        return ChatRequest(messages: history, context: Self.instructions(isGuarded: isGuarded) + "\n\n" + context.text)
    }

    private func didRead(_ done: Int, of total: Int, in run: Int) {
        if run == self.run { reading = Reading(done: done, total: total) }
    }

    /// The web app reused the prompt about a highlighted passage, which this chat does not have.
    static func instructions(isGuarded: Bool) -> String {
        let citing = "When you mention a page, name its document beside it, as in “Paper.pdf, page 3”. Mention pages only where their numbers are given below."
        guard isGuarded else { return citing }
        return """
            The reader has Spoiler Guard on. Documents they have started are given below only up to the page they have reached. \
            If a question depends on what comes later in one of them, say that it comes later instead of revealing or guessing it.

            """ + citing
    }

    // MARK: Links

    func updateLinks() async {
        guard let app, app.chats[key]?.isEmpty == false else { return }
        let links = await app.linked(app.documents(in: projectID))
        guard !Task.isCancelled else { return }
        self.links = links
        conversation.reply.link(to: links)
    }

    fileprivate nonisolated static func count(_ documents: [Document], at url: @escaping @Sendable (Document) -> URL, _ extractor: any TextExtracting) async -> [LinkedDocuments.Item] {
        await Task.detached(priority: .utility) {
            var items: [LinkedDocuments.Item] = []
            for document in documents {
                let count = switch document.kind {
                case .pdf: FileFacts.countPages(url(document), .pdf) ?? 0
                case .pptx: (try? await extractor.extract(document, at: url(document)))?.text.pages.last?.number ?? 0
                case .text, .markdown, .html, .web: 1
                }
                items.append(.init(id: document.id, name: document.name, pageCount: count))
            }
            return items
        }.value
    }
}

extension AppModel {
    /// Counts pages in the background, so that only pages that exist become links.
    func linked(_ documents: [Document], home: String? = nil) async -> LinkedDocuments {
        let store = services.store
        return LinkedDocuments(await ProjectChat.count(documents, at: { store.fileURL(for: $0) }, services.extractor), home: home)
    }
}

/// Whether project chat covers the project of the open document or everything. Kept with the library's chat.
@MainActor @Observable
final class ProjectChatScope {
    var coversLibrary = false

    static func of(_ app: AppModel) -> ProjectChatScope { app.conversations[.project(nil)].keeping { ProjectChatScope() } }
}
