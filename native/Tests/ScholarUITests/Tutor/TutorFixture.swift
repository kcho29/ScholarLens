import Foundation
@testable import ScholarCore
import Synchronization
import Testing
@testable import ScholarUI

/// Plays prepared model output through the real request builder and parser.
final class ScriptedTutor: ChatService {
    enum Step: Sendable {
        case raw(String)
        case cutOff(String)
        case fail(String, after: String = "")
        /// Sends some text and then nothing more until cancelled.
        case hang(String)
        /// Cancelled by something other than the reader.
        case cancelled
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private struct State {
        var steps: [Step]
        var requests: [ChatRequest] = []
        var sessions: [TutorSession] = []
        var cancelled = 0
    }
    private let state: Mutex<State>

    init(_ steps: [Step] = []) { state = Mutex(State(steps: steps)) }

    var requests: [ChatRequest] { state.withLock { $0.requests } }
    var sessions: [TutorSession] { state.withLock { $0.sessions } }
    var cancelled: Int { state.withLock { $0.cancelled } }
    func then(_ steps: Step...) { then(steps) }
    func then(_ steps: [Step]) { state.withLock { $0.steps += steps } }

    func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> { .init { $0.finish() } }
    func testConnection(_ settings: AppSettings) async throws {}

    func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply {
        let turn = TutorTurn(session)
        let step = state.withLock { state -> Step? in
            state.requests.append(turn.request)
            state.sessions.append(session)
            return state.steps.isEmpty ? nil : state.steps.removeFirst()
        }
        guard let step else { throw Failure(errorDescription: "The script has no more steps.") }
        var parser = TutorReplyParser()
        func play(_ raw: String) {
            for character in raw { if let visible = parser.append(String(character)) { onPartial(visible) } }
        }
        var isCutOff = false
        switch step {
        case .raw(let raw): play(raw)
        case .cutOff(let raw): play(raw); isCutOff = true
        case .fail(let reason, let raw):
            play(raw)
            throw Failure(errorDescription: reason)
        case .cancelled: throw CancellationError()
        case .hang(let raw):
            play(raw)
            do { try await Task.sleep(for: .seconds(60)) } catch {
                state.withLock { $0.cancelled += 1 }
                throw CancellationError()
            }
        }
        var reply = parser.finish()
        reply.status = turn.accepted(reply.status)
        reply.isCutOff = isCutOff
        if reply.content.isEmpty, reply.status == .continue { throw ChatError.emptyAnswer }
        return reply
    }
}

func tagged(_ response: String, evaluation: String = "", _ status: String = "CONTINUE") -> String {
    "<evaluation>\(evaluation)</evaluation>\n<response>\(response)</response>\n<status>\(status)</status>"
}

struct FixedExtractor: TextExtracting {
    var result: ExtractedDocument
    var error: String?
    func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
        if let error { throw ScriptedTutor.Failure(errorDescription: error) }
        return result
    }
}

@MainActor func eventuallyTrue(_ condition: () -> Bool) async -> Bool {
    for _ in 0..<400 {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

@MainActor final class TutorFixture {
    let chat: ScriptedTutor
    let store: InMemoryStore
    let model: AppModel
    let document = Document(id: "paper", name: "Attention is all you need.pdf", kind: .pdf)
    let other = Document(id: "other", name: "Other.pdf", kind: .pdf)

    static func words(_ count: Int, _ prefix: String = "w") -> String { (0..<count).map { "\(prefix)\($0)" }.joined(separator: " ") }
    static func text(pages: Int, wordsPerPage: Int) -> DocumentText {
        DocumentText(pages: (1...pages).map { .init(number: $0, text: words(wordsPerPage, "p\($0)x")) })
    }

    init(_ steps: [ScriptedTutor.Step] = [], text: DocumentText = TutorFixture.text(pages: 10, wordsPerPage: 160), sections: [DocumentSection] = [], extractionError: String? = nil, store: InMemoryStore = InMemoryStore()) async {
        chat = ScriptedTutor(steps)
        self.store = store
        var services = AppServices.stub()
        services.store = store
        services.chat = chat
        services.extractor = FixedExtractor(result: .init(text: text, sections: sections), error: extractionError)
        model = AppModel(services: services)
        await model.load()
        // The composer shows once a model is ready.
        model.updateSettings { $0.provider = .endpoint }
        for document in [document, other] where !model.documents.contains(where: { $0.id == document.id }) {
            await model.addDocument(document, data: Data())
        }
        model.open(document)
        _ = await eventuallyTrue { self.model.reader?.loading != .loading }
    }

    var reader: ReaderSession { model.reader! }
    var driver: TutorDriver { TutorDriver(model: model, documentID: document.id, pageCount: 10) }
    var session: TutorSession? { driver.session }
    var state: StreamingReply.State { driver.conversation.reply.state }
    var visible: [String] { session?.messages.filter { !$0.isHidden }.map(\.content) ?? [] }

    func start() throws {
        driver.start(try reader.tutorSetup.makeSession(text: try #require(reader.text), sections: reader.sections))
    }

    /// Waits until the tutor has finished speaking, including a section's first question.
    @discardableResult func settled() async -> Bool { await eventuallyTrue { !self.driver.conversation.reply.isActive } }
    func streaming() async -> Bool { await eventuallyTrue { self.state == .streaming } }

    func reply(_ text: String) async {
        driver.answer(text, documentText: model.reader?.text)
        await settled()
    }

    /// A new launch over what this one saved, quitting the way the app does.
    func relaunch(_ steps: [ScriptedTutor.Step] = []) async -> TutorFixture {
        model.conversations.stopAll()
        await model.flush()
        return await TutorFixture(steps, store: store)
    }
}
