import Foundation
import ScholarCore
@testable import ScholarUI

struct FakeError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Holds callers until opened, so a test can look at the state in between. Cancelling a caller frees it.
actor Gate {
    private var isOpen: Bool
    init(open: Bool = true) { isOpen = open }
    func open() { isOpen = true }
    func close() { isOpen = false }
    func wait() async throws {
        while !isOpen { try await Task.sleep(for: .milliseconds(2)) }
    }
}

/// A model engine that does what the test tells it.
actor FakeEngine: ModelEngine {
    enum Ending: Sendable { case finish, vanish, fail(String), hang }
    struct Script: Sendable { var steps: [Double]; var ending: Ending }

    private(set) var log: [String] = []
    private(set) var state: EngineState
    private var models: [LocalModel]
    private var scripts: [String: [Script]] = [:]
    private var watchers: [AsyncStream<EngineState>.Continuation] = []
    private var installFailure: String?
    private var startFailure: String?
    private var deleteFailure: String?
    nonisolated let offered: [DownloadableModel]
    nonisolated let installGate: Gate
    nonisolated let startGate: Gate

    init(_ state: EngineState = .stopped, models: [LocalModel] = [], catalog: [DownloadableModel] = [], installGate: Gate = Gate(), startGate: Gate = Gate()) {
        self.state = state
        self.models = models
        offered = catalog
        self.installGate = installGate
        self.startGate = startGate
    }

    func script(_ id: String, _ steps: [Double], _ ending: Ending) { scripts[id, default: []].append(Script(steps: steps, ending: ending)) }
    func failInstall(_ message: String?) { installFailure = message }
    func failStart(_ message: String?) { startFailure = message }
    func failDelete(_ message: String?) { deleteFailure = message }
    func setModels(_ list: [LocalModel]) { models = list }
    func become(_ new: EngineState) {
        state = new
        for watcher in watchers { watcher.yield(new) }
    }

    nonisolated func states() -> AsyncStream<EngineState> {
        let (stream, continuation) = AsyncStream.makeStream(of: EngineState.self)
        Task { await self.add(continuation) }
        return stream
    }
    private func add(_ watcher: AsyncStream<EngineState>.Continuation) {
        watchers.append(watcher)
        watcher.yield(state)
    }

    func install() async throws {
        log.append("install")
        become(.installing(progress: 0.4))
        do { try await installGate.wait() } catch { become(.notInstalled); throw error }
        if let installFailure { become(.notInstalled); throw FakeError(installFailure) }
        become(.stopped)
    }

    func ensureRunning(modelPath: String) async throws -> URL {
        log.append("start \(modelPath)")
        become(.starting)
        do { try await startGate.wait() } catch { become(.stopped); throw error }
        if let startFailure { become(.failed(startFailure)); throw FakeError(startFailure) }
        let url = URL(string: "http://127.0.0.1:9000/v1")!
        become(.running(baseURL: url, modelPath: modelPath))
        return url
    }

    func stop() { log.append("stop"); become(.stopped) }
    func installedModels() -> [LocalModel] { models }
    nonisolated func catalog() -> [DownloadableModel] { offered }

    nonisolated func download(_ model: DownloadableModel) -> AsyncThrowingStream<Double, Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: Double.self)
        let work = Task {
            let script = await self.next(model.id)
            for step in script.steps { continuation.yield(step) }
            switch script.ending {
            case .finish: await self.arrive(model); continuation.finish()
            case .vanish: continuation.finish()
            case .fail(let message): continuation.finish(throwing: FakeError(message))
            case .hang:
                // Hold the stream open until the reader goes away.
                while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
                continuation.finish()
            }
        }
        continuation.onTermination = { _ in work.cancel() }
        return stream
    }
    private func next(_ id: String) -> Script {
        log.append("download \(id)")
        guard var queue = scripts[id], !queue.isEmpty else { return Script(steps: [0.5, 1], ending: .finish) }
        let script = queue.removeFirst()
        scripts[id] = queue
        return script
    }
    private func arrive(_ model: DownloadableModel) {
        models.append(LocalModel(path: "/models/" + model.url.lastPathComponent, name: model.name, bytes: model.bytes, source: .scholarLens))
    }

    func delete(_ model: LocalModel) throws {
        log.append("delete \(model.path)")
        if let deleteFailure { throw FakeError(deleteFailure) }
        models.removeAll { $0 == model }
    }
}

actor FakeTunnel: TunnelService {
    private(set) var log: [String] = []
    private var watchers: [AsyncStream<TunnelState>.Continuation] = []
    private var state: TunnelState
    private var failure: String?
    nonisolated let gate: Gate

    init(_ state: TunnelState = .disconnected, failure: String? = nil, gate: Gate = Gate()) {
        self.state = state
        self.failure = failure
        self.gate = gate
    }
    func fail(_ message: String?) { failure = message }
    func become(_ new: TunnelState) {
        state = new
        for watcher in watchers { watcher.yield(new) }
    }
    nonisolated func states() -> AsyncStream<TunnelState> {
        let (stream, continuation) = AsyncStream.makeStream(of: TunnelState.self)
        Task { await self.add(continuation) }
        return stream
    }
    private func add(_ watcher: AsyncStream<TunnelState>.Continuation) {
        watchers.append(watcher)
        watcher.yield(state)
    }
    func connect(_ settings: TunnelSettings) async throws {
        log.append("connect \(settings.user)@\(settings.host):\(settings.port) \(settings.localPort)->\(settings.remotePort) \(settings.keyPath)")
        become(.connecting)
        do { try await gate.wait() } catch { become(.disconnected); throw error }
        if let failure { become(.failed(failure)); throw FakeError(failure) }
        become(.connected(localPort: settings.localPort))
    }
    func disconnect() { log.append("disconnect"); become(.disconnected) }
}

actor FakeChat: ChatService {
    private(set) var tested: [AppSettings] = []
    private var failure: String?
    nonisolated let gate: Gate
    init(failure: String? = nil, gate: Gate = Gate()) { self.failure = failure; self.gate = gate }
    nonisolated func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> { .init { $0.finish() } }
    nonisolated func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply { throw FakeError("unused") }
    func testConnection(_ settings: AppSettings) async throws {
        tested.append(settings)
        try await gate.wait()
        if let failure { throw FakeError(failure) }
    }
}

final class FakeSecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?
    private var failure: String?
    init(_ key: String? = nil, failure: String? = nil) { self.key = key; self.failure = failure }
    func fail(_ message: String?) { lock.withLock { failure = message } }
    func geminiKey() -> String? { lock.withLock { key } }
    func setGeminiKey(_ new: String?) throws {
        try lock.withLock {
            if let failure { throw FakeError(failure) }
            key = new
        }
    }
}

/// Counts settings writes on top of the in-memory store.
actor CountingStore: LibraryStore {
    private let inner = InMemoryStore()
    private(set) var settingsWrites = 0
    func load() async throws -> LibrarySnapshot { await inner.load() }
    func save(_ project: Project) async throws { await inner.save(project) }
    func deleteProject(_ id: String) async throws { await inner.deleteProject(id) }
    func save(_ document: Document, data: Data?) async throws { try await inner.save(document, data: data) }
    func deleteDocument(_ id: String) async throws { await inner.deleteDocument(id) }
    nonisolated func fileURL(for document: Document) -> URL { inner.fileURL(for: document) }
    func save(_ annotations: [Annotation], for documentID: String) async throws { await inner.save(annotations, for: documentID) }
    func save(_ messages: [ChatMessage], for key: ChatKey) async throws { await inner.save(messages, for: key) }
    func save(_ session: TutorSession?, for documentID: String) async throws { await inner.save(session, for: documentID) }
    func save(readingPositions: [String: Int]) async throws { await inner.save(readingPositions: readingPositions) }
    func save(_ settings: AppSettings) async throws { settingsWrites += 1; await inner.save(settings) }
    func merge(_ record: ImportedRecord) async throws -> MergeResult { try await inner.merge(record) }
}

@MainActor func makeApp(
    engine: any ModelEngine = FakeEngine(),
    tunnel: any TunnelService = FakeTunnel(),
    chat: any ChatService = FakeChat(),
    secrets: any SecretStore = FakeSecrets(),
    store: (any LibraryStore)? = nil,
    settings: (inout AppSettings) -> Void = { _ in }
) async -> AppModel {
    var snapshot = LibrarySnapshot()
    settings(&snapshot.settings)
    let app = AppModel(services: AppServices(store: store ?? InMemoryStore(snapshot), secrets: secrets, extractor: StubExtractor(), importer: StubImporter(), chat: chat, engine: engine, tunnel: tunnel))
    await app.load()
    return app
}

/// Waits for state that arrives through a stream. False after about three seconds.
@MainActor func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0..<600 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return false
}

extension LocalModel {
    static let gemma = LocalModel(path: "/lmstudio/gemma-3-4b-it-Q4_K_M.gguf", name: "Gemma 3 4B", bytes: 2_490_000_000, projectorPath: "/lmstudio/mmproj.gguf", source: .lmStudio)
    static let qwen = LocalModel(path: "/models/qwen3-8b.gguf", name: "Qwen3 8B", bytes: 5_030_000_000, source: .scholarLens)
    static let huge = LocalModel(path: "/lmstudio/llama-70b.gguf", name: "Llama 3.3 70B", bytes: 42_500_000_000, source: .lmStudio)
    static let embedding = LocalModel(path: "/lmstudio/nomic.gguf", name: "nomic-embed-text-v1.5", bytes: 84_000_000, source: .lmStudio)
}

extension DownloadableModel {
    static let small = DownloadableModel(id: "small", name: "Gemma 3 4B", summary: "Fast, and reads images.", url: URL(string: "https://example.com/small-4b.gguf")!, bytes: 3_300_000_000)
    static let large = DownloadableModel(id: "large", name: "Qwen3 14B", summary: "Better with long, technical papers.", url: URL(string: "https://example.com/large-14b.gguf")!, bytes: 9_000_000_000)
}

/// A small web library on disk: one project, one text document, one document whose file is gone.
func makeWebLibrary(settings: String = #"{"llmProvider":"local","llmEndpoint":"http://127.0.0.1:1234/v1"}"#) throws -> URL {
    let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensWeb-" + UUID().uuidString)
    let data = root.appending(path: ".scholarlens-data")
    try FileManager.default.createDirectory(at: data.appending(path: "blobs"), withIntermediateDirectories: true)
    try Data(#"{"projects":{"p1":{"id":"p1","name":"Thesis"}},"settings":\#(settings)}"#.utf8).write(to: data.appending(path: "state.json"))
    try Data(#"{"d1":{"id":"d1","name":"a.txt","type":"text","projectId":"p1"},"d2":{"id":"d2","name":"gone.pdf","type":"pdf","projectId":"p1"}}"#.utf8).write(to: data.appending(path: "documents.json"))
    try Data("hello".utf8).write(to: data.appending(path: "blobs/d1.bin"))
    return root
}
