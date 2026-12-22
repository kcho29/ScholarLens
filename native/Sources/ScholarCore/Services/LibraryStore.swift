import Foundation

public struct LibrarySnapshot: Sendable {
    public var projects: [Project] = []
    public var documents: [Document] = []
    public var annotations: [String: [Annotation]] = [:]
    public var chats: [ChatKey: [ChatMessage]] = [:]
    public var tutorSessions: [String: TutorSession] = [:]
    public var readingPositions: [String: Int] = [:]
    public var settings = AppSettings()
    /// Files that could not be read and were moved to the library's `damaged` folder during this load.
    public var damagedRecords: [String] = []
    public init() {}
}

public protocol LibraryStore: Sendable {
    func load() async throws -> LibrarySnapshot
    func save(_ project: Project) async throws
    func deleteProject(_ id: String) async throws
    /// Writes metadata, and the bytes too when `data` is given.
    func save(_ document: Document, data: Data?) async throws
    /// Also removes the document's annotations, chat, tutor session and reading position.
    func deleteDocument(_ id: String) async throws
    func fileURL(for document: Document) -> URL
    func save(_ annotations: [Annotation], for documentID: String) async throws
    func save(_ messages: [ChatMessage], for key: ChatKey) async throws
    /// Pass nil to delete.
    func save(_ session: TutorSession?, for documentID: String) async throws
    func save(readingPositions: [String: Int]) async throws
    func save(_ settings: AppSettings) async throws
}

public protocol SecretStore: Sendable {
    func geminiKey() -> String?
    func setGeminiKey(_ key: String?) throws
}
