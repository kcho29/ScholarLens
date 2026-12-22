import AppKit
import ScholarCore
import SwiftUI
import Synchronization
@testable import ScholarUI

/// A chat service whose answers the test writes. Records every request.
final class MarginaliaChat: ChatService {
    struct Call: Sendable {
        var request: ChatRequest
        var feed: AsyncThrowingStream<ChatEvent, Error>.Continuation
        var question: String { request.messages.last?.content ?? "" }
    }
    private let state = Mutex<(calls: [Call], ended: Set<Int>)>(([], []))

    var calls: [Call] { state.withLock { $0.calls } }
    /// Requests that were finished or cancelled.
    var ended: Set<Int> { state.withLock { $0.ended } }

    func events(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<ChatEvent, Error> {
        let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        let index = state.withLock { $0.calls.append(Call(request: request, feed: feed)); return $0.calls.count - 1 }
        feed.onTermination = { _ in self.state.withLock { _ = $0.ended.insert(index) } }
        return events
    }
    func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> { .init { $0.finish() } }
    func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply { throw FakeError("unused") }
    func testConnection(_ settings: AppSettings) async throws {}
}

struct MarginaliaExtractor: TextExtracting {
    var pages: [String: [String]]
    var gate = Gate()
    func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
        try await gate.wait()
        guard let pages = pages[document.name] else { throw FakeError("unreadable") }
        return ExtractedDocument(text: DocumentText(pages: pages.enumerated().map { .init(number: $0.offset + 1, text: $0.element) }))
    }
}

@MainActor final class Marginalia {
    let chat = MarginaliaChat()
    let store: InMemoryStore
    let app: AppModel
    let undo = UndoManager()
    private(set) var editor: AnnotationEditor!

    static let pages = [
        "Paper.pdf": ["Attention is a word. We begin.", "First bank of the river. Then bank of money. SECRET ending.", "SECRET later page."],
        "Other.pdf": ["Nothing here.", "The bank of money is defined as a lender."],
        "Elsewhere.pdf": ["The bank of money in another folder."],
    ]

    init(_ snapshot: LibrarySnapshot? = nil, gate: Gate = Gate(), settings: AppSettings? = nil, engine: any ModelEngine = FakeEngine(.notInstalled)) async {
        var library = snapshot ?? LibrarySnapshot()
        if snapshot == nil {
            library.projects = [Project(id: "p", name: "Folder")]
            library.documents = [Document(id: "a", name: "Paper.pdf", kind: .pdf, projectID: "p"), Document(id: "b", name: "Other.pdf", kind: .pdf, projectID: "p"), Document(id: "c", name: "Elsewhere.pdf", kind: .pdf), Document(id: "d", name: "Scan.pdf", kind: .pdf, projectID: "q")]
            library.settings.provider = .endpoint
        }
        if let settings { library.settings = settings }
        store = InMemoryStore(library)
        app = AppModel(services: AppServices(store: store, secrets: FakeSecrets(), extractor: MarginaliaExtractor(pages: Self.pages, gate: gate), importer: StubImporter(), chat: chat, engine: engine, tunnel: FakeTunnel()))
        undo.groupsByEvent = false
        await app.load()
        open("a")
    }

    var session: ReaderSession { app.reader! }

    func open(_ id: String) {
        app.open(app.documents.first { $0.id == id }!)
        app.reader?.pageCount = 10
        app.marginalia.undoManager = { [undo] in undo }
        editor = app.marginalia.editor(for: session)
    }

    func step(_ work: () -> Void) {
        undo.beginUndoGrouping()
        work()
        undo.endUndoGrouping()
    }

    /// Creates a thread as the reader's selection panel does.
    @discardableResult
    func create(_ action: SelectionAction = .define, _ text: String = "bank", page: Int = 2, before: String? = nil) -> String {
        var id = ""
        step { id = editor.perform(action, on: TextSelection(text: text, page: page, before: before))!.id }
        return id
    }

    func thread(_ id: String, in document: String = "a") -> Annotation? { app.annotations(for: document).first { $0.id == id } }
    func reply(_ id: String, in document: String = "a") -> StreamingReply { app.marginalia.conversation(id, in: document).reply }
    func texts(_ id: String, in document: String = "a") -> [String] { thread(id, in: document)?.messages.map(\.content) ?? [] }

    func requests(_ count: Int) async -> Bool { await eventually { self.chat.calls.count >= count } }

    /// Long enough for a second request to show up, if there is one.
    func pause() async { try? await Task.sleep(for: .milliseconds(80)) }

    func rail(width: CGFloat = 380, height: CGFloat = 640, dark: Bool = false) -> Hosted<some View> {
        Hosted(RailView(session: session).environment(app), width: width, height: height, dark: dark)
    }
}
