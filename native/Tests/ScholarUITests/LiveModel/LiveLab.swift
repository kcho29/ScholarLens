import AppKit
import Foundation
import PDFKit
import Synchronization
import Testing
@testable import ScholarCore
@testable import ScholarUI

/// Settings for runs against a real model. See `LiveModelTests`.
enum Live {
    private static let environment = ProcessInfo.processInfo.environment
    static let home = environment["SCHOLARLENS_HOME"].map { URL(filePath: $0) }
    static let isOn = environment["SCHOLARLENS_LIVE_MODEL"] != nil && home != nil
    static var model: String { environment["SCHOLARLENS_LIVE_MODEL"] ?? "" }
    /// A second model, for switching. Also takes `download`.
    static let secondModel = environment["SCHOLARLENS_LIVE_SECOND_MODEL"]
    static let repeats = environment["SCHOLARLENS_LIVE_REPEATS"].flatMap(Int.init) ?? 1

    /// The transcript, to be read by a person: `$SCHOLARLENS_HOME/transcript.md`.
    static func log(_ text: String) {
        guard let file = home?.appending(path: "transcript.md") else { return }
        if !FileManager.default.fileExists(atPath: file.path) { try? Data().write(to: file) }
        guard let handle = try? FileHandle(forWritingTo: file) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: Data((text + "\n").utf8))
    }

    /// 0.7 GB, and it reads images.
    static let small: CatalogEntry = {
        let base = URL(string: "https://huggingface.co/lmstudio-community/Qwen3.5-0.8B-GGUF/resolve/26bab2c9369648924251c0ebb3dae012f5147707/")!
        return .init(
            id: "qwen3.5-0.8b", name: "Qwen3.5 0.8B", summary: "", memoryGB: 8,
            model: .init(url: base.appending(path: "Qwen3.5-0.8B-Q4_K_M.gguf"), bytes: 527_502_816, sha256: "f5b14da98939b60bbe1019a964eba656407e1e0b64f1fe3003ff6d650e93bfec"),
            projector: .init(url: base.appending(path: "mmproj-Qwen3.5-0.8B-BF16.gguf"), bytes: 207_345_952, sha256: "6fdd1b4bdc3d2ae8bd15d783e23260dd07dcf83f45604a21dabfd6efad8f8bc5")
        )
    }()
}

/// The app's own chat service, with a note of what was sent and how long the first word took.
final class TimedChat: ChatService {
    struct Call: Sendable {
        var request: ChatRequest?
        var start = ContinuousClock.now
        var first: Duration?
        var total: Duration?
        var isCutOff = false
        var error: String?
    }
    private let inner: LiveChatService
    private let state = Mutex<[Call]>([])
    var calls: [Call] { state.withLock { $0 } }

    init(_ inner: LiveChatService) { self.inner = inner }

    private func begin(_ request: ChatRequest?) -> Int { state.withLock { $0.append(Call(request: request)); return $0.count - 1 } }
    private func note(_ index: Int, _ change: (inout Call) -> Void) { state.withLock { change(&$0[index]) } }
    private func noteText(_ index: Int) { note(index) { if $0.first == nil { $0.first = .now - $0.start } } }

    func events(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<ChatEvent, Error> {
        let index = begin(request), events = inner.events(request, settings: settings)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await event in events {
                        if case .cutOff = event { note(index) { $0.isCutOff = true } } else { noteText(index) }
                        continuation.yield(event)
                    }
                    note(index) { $0.total = .now - $0.start }
                    continuation.finish()
                } catch {
                    note(index) { $0.error = error.localizedDescription }
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> { inner.stream(request, settings: settings) }
    func testConnection(_ settings: AppSettings) async throws { try await inner.testConnection(settings) }

    func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply {
        let index = begin(nil)
        do {
            let reply = try await inner.tutorTurn(session, settings: settings) { [self] in noteText(index); onPartial($0) }
            note(index) { $0.total = .now - $0.start; $0.isCutOff = reply.isCutOff }
            return reply
        } catch {
            note(index) { $0.error = error.localizedDescription }
            throw error
        }
    }
}

/// The app as it is put together at launch, over a temporary library that holds the two papers.
@MainActor final class LiveLab {
    let app: AppModel
    let engine: LlamaEngine
    let chat: TimedChat
    let project: Project
    let modelPath: String
    private(set) var documents: [Document] = []
    private var logged = 0

    init(model: String = Live.model, papers: [LivePaper] = [.tidal, .frozen], configure: (inout LlamaEngine.Configuration) -> Void = { _ in }) async throws {
        let home = try #require(Live.home)
        var configuration = LlamaEngine.Configuration()
        configuration.catalog = [Live.small]
        configure(&configuration)
        engine = LlamaEngine(configuration)
        try await engine.install()
        modelPath = try await Self.path(of: model, in: engine)
        let secrets = InMemoryStore()
        chat = TimedChat(LiveChatService(engine: engine, secrets: secrets))
        app = AppModel(services: AppServices(
            store: FileLibraryStore(root: home.appending(path: "Libraries/" + UUID().uuidString, directoryHint: .isDirectory)), secrets: secrets, extractor: DocumentExtractor(),
            importer: StubImporter(), chat: chat, engine: engine, tunnel: StubTunnel()
        ))
        await app.load()
        app.updateSettings { [modelPath] in $0.provider = .builtIn; $0.builtInModelPath = modelPath }
        project = app.addProject(name: "Rhythm")
        await app.modelManager.start()
        for paper in papers { await add(paper.name, try paper.pdf(), .pdf) }
        Live.log("\n\n# \(URL(filePath: modelPath).lastPathComponent)")
    }

    static func path(of model: String, in engine: LlamaEngine) async throws -> String {
        guard model == "download" else { return model }
        for try await _ in engine.download(engine.catalog()[0]) {}
        return try #require(await engine.installedModels().first { $0.source == .scholarLens }).path
    }

    func add(_ name: String, _ data: Data, _ kind: DocumentKind) async {
        let document = Document(name: name, kind: kind, projectID: project.id)
        #expect(await app.addDocument(document, data: data))
        documents.append(document)
    }

    @discardableResult
    func open(_ index: Int = 0, page: Int = 1) async throws -> ReaderSession {
        app.open(documents[index])
        let session = try #require(app.reader)
        try await until { session.loading != .loading }
        #expect(session.loading == .ready)
        session.pageCount = PDFDocument(url: session.fileURL)?.pageCount ?? 0
        session.currentPage = page
        return session
    }

    func until(timeout: Duration = .seconds(600), _ condition: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + timeout
        while await !condition() {
            if ContinuousClock.now > deadline { throw FakeError("Waited too long") }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    /// Waits for an answer and writes it down with its timings.
    @discardableResult
    func finish(_ reply: StreamingReply, _ title: String) async throws -> String {
        try await until { !reply.isActive }
        Live.log("\n## \(title)\n`\(timing())`\n")
        if case .failed(let reason) = reply.state { Live.log("FAILED: \(reason)") }
        Live.log(reply.text)
        return reply.text
    }

    /// Of the last request, as seen by the app and by the server.
    func timing() -> String {
        var parts: [String] = []
        if let call = chat.calls.last {
            parts = ["first \(Self.seconds(call.first))", "total \(Self.seconds(call.total))"]
            if call.isCutOff { parts.append("CUT OFF") }
            if let error = call.error { parts.append("error: \(error)") }
        }
        return (parts + serverTimings()).joined(separator: " | ")
    }

    private static func seconds(_ duration: Duration?) -> String { duration.map { String(format: "%.2fs", $0 / .seconds(1)) } ?? "–" }

    /// New lines of the server's log that tell how much was read and written, and how fast.
    private func serverTimings() -> [String] {
        guard let url = Live.home?.appending(path: "Engine/server.log"), let log = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        if log.count < logged { logged = 0 }
        defer { logged = log.count }
        return log.dropFirst(logged).split(separator: "\n").filter { $0.contains("eval time") || $0.contains("exceed") || $0.contains("n_ctx") }
            .map { $0.replacing(#/\s+/#, with: " ").trimmingCharacters(in: .whitespaces) }
    }

    /// Text and target of each page link in an answer, such as "page 3→3" or "page 3→3 of Paper.pdf".
    func links(_ text: String, pageCount: Int = 0, documents linked: LinkedDocuments = .none) -> [(text: String, page: Int, document: String?)] {
        var found: [(String, Int, String?)] = []
        func collect(_ part: NSAttributedString) {
            part.enumerateAttribute(.link, in: NSRange(location: 0, length: part.length)) { value, range, _ in
                guard let url = value as? URL, let page = LinkFinder.page(url) else { return }
                let name = LinkFinder.document(url).flatMap { id in documents.first { $0.id == id }?.name }
                found.append(((part.string as NSString).substring(with: range), page, name))
            }
        }
        for segment in MarkdownDocument.parsed(text, pageCount: pageCount, documents: linked).segments {
            switch segment.content {
            case .prose(let parts): parts.forEach(collect)
            case .table(let table): (table.header + table.rows.flatMap { $0 }).forEach(collect)
            default: break
            }
        }
        return found
    }

    func close() async {
        app.conversations.stopAll()
        await app.flush()
        await engine.stop()
    }
}
