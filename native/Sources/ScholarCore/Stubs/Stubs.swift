import Foundation

/// Stand-ins so the app builds before each service lands. Also useful in tests and previews.
public struct NotImplemented: LocalizedError {
    public let feature: String
    public init(_ feature: String) { self.feature = feature }
    public var errorDescription: String? { "\(feature) is not available yet." }
}

public actor InMemoryStore: LibraryStore, SecretStore {
    private var snapshot: LibrarySnapshot
    private nonisolated let directory = FileManager.default.temporaryDirectory.appending(path: "ScholarLens-" + UUID().uuidString)

    public init(_ snapshot: LibrarySnapshot = .init()) { self.snapshot = snapshot }

    public func load() -> LibrarySnapshot { snapshot }
    public func save(_ project: Project) {
        snapshot.projects.removeAll { $0.id == project.id }
        snapshot.projects.append(project)
    }
    public func deleteProject(_ id: String) {
        snapshot.projects.removeAll { $0.id == id }
        snapshot.chats[.project(id)] = nil
    }
    public func save(_ document: Document, data: Data?) throws {
        snapshot.documents.removeAll { $0.id == document.id }
        snapshot.documents.append(document)
        if let data {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL(for: document), options: .atomic)
        }
    }
    public func deleteDocument(_ id: String) {
        snapshot.documents.removeAll { $0.id == id }
        snapshot.annotations[id] = nil
        snapshot.chats[.document(id)] = nil
        snapshot.tutorSessions[id] = nil
        snapshot.readingPositions[id] = nil
    }
    public nonisolated func fileURL(for document: Document) -> URL { directory.appending(path: document.id) }
    public func save(_ annotations: [Annotation], for documentID: String) { snapshot.annotations[documentID] = annotations }
    public func save(_ messages: [ChatMessage], for key: ChatKey) { snapshot.chats[key] = messages }
    public func save(_ session: TutorSession?, for documentID: String) { snapshot.tutorSessions[documentID] = session }
    public func save(readingPositions: [String: Int]) { snapshot.readingPositions = readingPositions }
    public func save(_ settings: AppSettings) { snapshot.settings = settings }
    public func merge(_ record: ImportedRecord) throws -> MergeResult {
        var merged = snapshot
        let result = merged.merge(record)
        if case .document(let document, let file) = record, case .added = result {
            guard let data = try? Data(contentsOf: file) else { return .unreadableFile }
            try save(document, data: data)
        }
        snapshot = merged
        return result
    }
    public nonisolated func geminiKey() -> String? { nil }
    public nonisolated func setGeminiKey(_ key: String?) throws {}
}

public struct StubExtractor: TextExtracting {
    public init() {}
    public func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument { .init(text: .init(pages: [])) }
}

public struct StubImporter: URLImporting {
    public init() {}
    public func fetch(_ url: URL) async throws -> ImportedResource { throw NotImplemented("Importing from a link") }
}

public struct StubChat: ChatService {
    public init() {}
    public func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> {
        .init { $0.finish(throwing: NotImplemented("Chat")) }
    }
    public func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply { throw NotImplemented("The tutor") }
    public func testConnection(_ settings: AppSettings) async throws { throw NotImplemented("Chat") }
}

public struct StubEngine: ModelEngine {
    public init() {}
    public func states() -> AsyncStream<EngineState> { .init { $0.yield(.notInstalled) } }
    public func install() async throws { throw NotImplemented("The built-in engine") }
    public func ensureRunning(modelPath: String) async throws -> URL { throw NotImplemented("The built-in engine") }
    public func stop() async {}
    public func installedModels() async -> [LocalModel] { [] }
    public func catalog() -> [DownloadableModel] { [] }
    public func download(_ model: DownloadableModel) -> AsyncThrowingStream<Double, Error> { .init { $0.finish(throwing: NotImplemented("Model download")) } }
    public func delete(_ model: LocalModel) async throws { throw NotImplemented("Model removal") }
}

public struct StubTunnel: TunnelService {
    public init() {}
    public func states() -> AsyncStream<TunnelState> { .init { $0.yield(.disconnected) } }
    public func connect(_ settings: TunnelSettings) async throws { throw NotImplemented("The SSH tunnel") }
    public func disconnect() async {}
}
