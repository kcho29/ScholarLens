import Foundation
import ScholarCore
import Synchronization
@testable import ScholarUI

/// A model that answers only when the test says so, and remembers what it was asked.
final class ScriptedChat: ChatService {
    typealias Feed = AsyncThrowingStream<ChatEvent, Error>.Continuation
    struct Call: Sendable {
        var request: ChatRequest
        var settings: AppSettings
        var feed: Feed
    }
    private struct State { var calls: [Call] = []; var ended = 0 }
    private let state = Mutex(State())

    var calls: [Call] { state.withLock { $0.calls } }
    var ended: Int { state.withLock { $0.ended } }

    func events(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { feed in
            feed.onTermination = { _ in self.state.withLock { $0.ended += 1 } }
            state.withLock { $0.calls.append(Call(request: request, settings: settings, feed: feed)) }
        }
    }
    func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> { .init { $0.finish() } }
    func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply { throw NotImplemented("The tutor") }
    func testConnection(_ settings: AppSettings) async throws {}
}

/// Hands out prepared texts and notes whether anyone asked on the main thread. Documents without one cannot be read.
final class ScriptedExtractor: TextExtracting {
    private struct State { var texts: [String: ExtractedDocument] = [:]; var reads: [String] = []; var usedMainThread = false }
    private let state = Mutex(State())

    func set(_ pages: [String], sections: [DocumentSection] = [], for id: String) {
        let text = DocumentText(pages: pages.enumerated().map { .init(number: $0.offset + 1, text: $0.element) })
        state.withLock { $0.texts[id] = .init(text: text, sections: sections) }
    }
    var reads: [String] { state.withLock { $0.reads } }
    var usedMainThread: Bool { state.withLock { $0.usedMainThread } }

    func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
        let isMain = pthread_main_np() != 0
        return try state.withLock { state in
            state.reads.append(document.id)
            if isMain { state.usedMainThread = true }
            guard let text = state.texts[document.id] else { throw CocoaError(.fileReadCorruptFile) }
            return text
        }
    }
}

@MainActor final class ChatFixture {
    let chat = ScriptedChat(), extractor = ScriptedExtractor(), store: InMemoryStore
    let app: AppModel

    init(_ store: InMemoryStore = InMemoryStore()) async {
        self.store = store
        app = AppModel(services: Self.services(store, chat, extractor))
        await app.load()
        // The composer shows once a model is ready.
        app.updateSettings { $0.provider = .endpoint }
    }

    private static func services(_ store: InMemoryStore, _ chat: ScriptedChat, _ extractor: ScriptedExtractor) -> AppServices {
        AppServices(store: store, secrets: store, extractor: extractor, importer: StubImporter(), chat: chat, engine: StubEngine(), tunnel: StubTunnel())
    }

    @discardableResult
    func add(_ name: String, _ pages: [String]?, sections: [DocumentSection] = [], kind: DocumentKind = .markdown, project: Project? = nil) async -> Document {
        let document = Document(name: name, kind: kind, projectID: project?.id)
        if let pages { extractor.set(pages, sections: sections, for: document.id) }
        _ = await app.addDocument(document, data: Data("x".utf8))
        return document
    }

    @discardableResult
    func open(_ document: Document) async -> ReaderSession {
        app.open(document)
        let session = app.reader!
        _ = await eventually { session.loading != .loading }
        return session
    }

    /// Waits for the numbered request to reach the model.
    func call(_ index: Int) async throws -> ScriptedChat.Call {
        guard await eventually({ self.chat.calls.count > index }) else { throw NotImplemented("Request \(index)") }
        return chat.calls[index]
    }

    func answer(_ index: Int, _ text: String) async throws {
        let feed = try await call(index).feed
        feed.yield(.text(text))
        feed.finish()
    }

    func contents(_ key: ChatKey) -> [String] { (app.chats[key] ?? []).map(\.content) }

    func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<600 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }
}

extension StreamingReply {
    var hasFailed: Bool { if case .failed = state { true } else { false } }
}
