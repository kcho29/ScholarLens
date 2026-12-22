import Foundation
import ScholarCore
@testable import ScholarUI

struct FixedImporter: URLImporting {
    var resource: ImportedResource
    func fetch(_ url: URL) async throws -> ImportedResource { resource }
}

/// Refuses documents with a given name, as a full disk might.
actor FailingStore: LibraryStore {
    let inner = InMemoryStore()
    let refused: String
    init(refusing name: String) { refused = name }

    struct Full: LocalizedError { var errorDescription: String? { "The disk is full." } }

    func load() async throws -> LibrarySnapshot { await inner.load() }
    func save(_ project: Project) async throws { await inner.save(project) }
    func deleteProject(_ id: String) async throws { await inner.deleteProject(id) }
    func save(_ document: Document, data: Data?) async throws {
        if document.name == refused { throw Full() }
        try await inner.save(document, data: data)
    }
    func deleteDocument(_ id: String) async throws { await inner.deleteDocument(id) }
    nonisolated func fileURL(for document: Document) -> URL { inner.fileURL(for: document) }
    func save(_ annotations: [Annotation], for documentID: String) async throws { await inner.save(annotations, for: documentID) }
    func save(_ messages: [ChatMessage], for key: ChatKey) async throws { await inner.save(messages, for: key) }
    func save(_ session: TutorSession?, for documentID: String) async throws { await inner.save(session, for: documentID) }
    func save(readingPositions: [String: Int]) async throws { await inner.save(readingPositions: readingPositions) }
    func save(_ settings: AppSettings) async throws { await inner.save(settings) }
    func merge(_ record: ImportedRecord) async throws -> MergeResult { try await inner.merge(record) }
}

/// A library on temporary storage, and a folder of files to bring into it.
@MainActor final class LibraryFixture {
    let folder: URL
    private let preferences: URL
    let defaults: UserDefaults
    let app: AppModel
    let library: LibraryModel

    init(services given: AppServices? = nil, store: (any LibraryStore)? = nil, importer: (any URLImporting)? = nil) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A path keeps the preferences file out of ~/Library/Preferences, where clearing a suite leaves it behind.
        preferences = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: preferences, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: preferences.appending(path: "preferences").path)!
        var services = given ?? .stub()
        if let store { services.store = store }
        if let importer { services.importer = importer }
        app = AppModel(services: services)
        library = LibraryModel(app: app, defaults: defaults)
    }

    deinit {
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.removeItem(at: preferences)
    }

    @discardableResult
    func file(_ name: String, _ text: String, in subfolder: String? = nil) throws -> URL {
        let parent = subfolder.map { folder.appending(path: $0, directoryHint: .isDirectory) } ?? folder
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = parent.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    var names: [String] { app.documents.map(\.name).sorted() }

    var report: ImportReport? { if case .importReport(let report) = library.dialog { report } else { nil } }
}
