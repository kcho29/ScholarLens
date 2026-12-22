import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

/// Clears the library at a chosen moment, from inside the store.
private actor ClearingStore: LibraryStore {
    typealias Hook = @MainActor @Sendable () async -> Void
    let inner = InMemoryStore()
    private var beforeFile: Hook?, afterFile: Hook?, afterMerge: Hook?
    func onSavingFile(before: Hook? = nil, after: Hook? = nil) { beforeFile = before; afterFile = after }
    func onMerge(after: Hook?) { afterMerge = after }

    func load() async throws -> LibrarySnapshot { await inner.load() }
    func save(_ project: Project) async throws { await inner.save(project) }
    func deleteProject(_ id: String) async throws { await inner.deleteProject(id) }
    func save(_ document: Document, data: Data?) async throws {
        if data != nil { await take(&beforeFile)?() }
        try await inner.save(document, data: data)
        if data != nil { await take(&afterFile)?() }
    }
    func deleteDocument(_ id: String) async throws { await inner.deleteDocument(id) }
    nonisolated func fileURL(for document: Document) -> URL { inner.fileURL(for: document) }
    func save(_ annotations: [Annotation], for documentID: String) async throws { await inner.save(annotations, for: documentID) }
    func save(_ messages: [ChatMessage], for key: ChatKey) async throws { await inner.save(messages, for: key) }
    func save(_ session: TutorSession?, for documentID: String) async throws { await inner.save(session, for: documentID) }
    func save(readingPositions: [String: Int]) async throws { await inner.save(readingPositions: readingPositions) }
    func save(_ settings: AppSettings) async throws { await inner.save(settings) }
    func merge(_ record: ImportedRecord) async throws -> MergeResult {
        let result = try await inner.merge(record)
        if case .document = record { await take(&afterMerge)?() }
        return result
    }
    /// Each hook runs once.
    private func take(_ hook: inout Hook?) -> Hook? { defer { hook = nil }; return hook }
}

private struct ClearingImporter: URLImporting {
    let clear: @MainActor @Sendable () async -> Void
    func fetch(_ url: URL) async throws -> ImportedResource {
        await clear()
        return ImportedResource(name: "late.txt", kind: .text, data: Data("late".utf8))
    }
}

/// Clearing the library stops whatever is still on its way in.
@MainActor @Suite struct ClearDuringImportTests {
    private func expectEmpty(_ app: AppModel, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await app.flush()
        let saved = try await app.services.store.load()
        #expect(app.documents.isEmpty && app.projects.isEmpty && app.annotations.isEmpty, sourceLocation: sourceLocation)
        #expect(saved.documents.isEmpty && saved.projects.isEmpty && saved.annotations.values.allSatisfy(\.isEmpty), sourceLocation: sourceLocation)
        #expect(app.errorMessage == nil, sourceLocation: sourceLocation)
    }

    @Test(arguments: [true, false]) func theRemainingFilesDoNotArrive(clearsBeforeWriting: Bool) async throws {
        let store = ClearingStore()
        let f = try LibraryFixture(store: store)
        await f.library.start()
        let urls = try (1...5).map { try f.file("\($0).txt", "text \($0)") }
        let clear: ClearingStore.Hook = { await f.app.clearLibrary() }
        clearsBeforeWriting ? await store.onSavingFile(before: clear) : await store.onSavingFile(after: clear)
        await f.library.add(urls, to: nil)
        try await expectEmpty(f.app)
        #expect(f.library.progress == nil)
        #expect(f.library.notice == nil && f.library.dialog == nil)

        // The next import is a new wish.
        await f.library.add(urls, to: nil)
        #expect(f.app.documents.count == 5)
    }

    @Test func aSecondImportWaitingItsTurnStopsToo() async throws {
        let store = ClearingStore()
        let f = try LibraryFixture(store: store)
        await f.library.start()
        let first = try [f.file("a.txt", "a")], second = try [f.file("b.txt", "b"), f.file("c.txt", "c")]
        var waiting: Task<Void, Never>?
        await store.onSavingFile(before: {
            waiting = Task { await f.library.add(second, to: nil) }
            #expect(await eventually { f.library.progress?.total == 3 })
            await f.app.clearLibrary()
        })
        await f.library.add(first, to: nil)
        await waiting?.value
        try await expectEmpty(f.app)
    }

    @Test func aFolderDoesNotComeBack() async throws {
        let store = ClearingStore()
        let f = try LibraryFixture(store: store)
        await f.library.start()
        for name in ["a.txt", "b.txt"] { try f.file(name, name, in: "Papers") }
        await store.onSavingFile(after: { await f.app.clearLibrary() })
        await f.library.openFolder(f.folder.appending(path: "Papers"))
        try await expectEmpty(f.app)
    }

    @Test func aRescanDoesNotAddItsFiles() async throws {
        let store = ClearingStore()
        let f = try LibraryFixture(store: store)
        await f.library.start()
        try f.file("a.txt", "a", in: "Papers")
        await f.library.openFolder(f.folder.appending(path: "Papers"))
        for name in ["b.txt", "c.txt"] { try f.file(name, name, in: "Papers") }
        try FileManager.default.removeItem(at: f.folder.appending(path: "Papers/a.txt"))
        await store.onSavingFile(before: { await f.app.clearLibrary() })
        let project = try #require(f.app.projects.first)
        await f.library.rescan(project)
        try await expectEmpty(f.app)
        #expect(f.library.dialog == nil)
    }

    @Test func aPageBeingFetchedDoesNotArrive() async throws {
        var app: AppModel?
        let f = try LibraryFixture(importer: ClearingImporter { await app?.clearLibrary() })
        app = f.app
        await f.library.start()
        await #expect(throws: LibraryCleared.self) { _ = try await f.library.importLink("https://example.com/a", to: nil) }
        try await expectEmpty(f.app)
    }

    /// Settings can be closed and opened again while a web library arrives, and then offers Clear.
    @Test func aWebLibraryStopsArriving() async throws {
        let store = ClearingStore()
        let app = await makeApp(store: store)
        let web = try makeWebLibrary()
        defer { try? FileManager.default.removeItem(at: web) }
        // Not waited for: clearing waits for the write this hook is part of.
        await store.onMerge {
            Task { await app.clearLibrary() }
            try? await Task.sleep(for: .milliseconds(30))
        }
        let importer = WebLibraryImport()
        await importer.start(web, into: app)
        try await expectEmpty(app)
        #expect(app.settings == AppSettings())
        guard case .failed(let reason) = importer.state else { return #expect(Bool(false), "\(importer.state)") }
        #expect(reason.contains("cleared"))
    }
}
