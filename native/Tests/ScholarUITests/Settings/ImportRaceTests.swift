import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

/// A store on disk that lets a test act at the moments where an edit could be lost.
private actor HookedStore: LibraryStore {
    typealias Hook = @MainActor @Sendable () async -> Void
    let inner: FileLibraryStore
    private var beforeMerge: Hook?, afterMerge: Hook?, beforeRead: Hook?, afterRead: Hook?, beforeSavingNotes: Hook?, beforeSavingFile: Hook?
    private var failsMerging = false

    init(root: URL) { inner = FileLibraryStore(root: root) }
    func onMerge(before: Hook? = nil, after: Hook? = nil) { beforeMerge = before; afterMerge = after }
    /// `after` runs once the library was read, before the caller gets it.
    func onRead(before: Hook? = nil, after: Hook? = nil) { beforeRead = before; afterRead = after }
    func onSaveFile(_ hook: Hook?) { beforeSavingFile = hook }
    func onSaveNotes(_ hook: Hook?) { beforeSavingNotes = hook }
    func failMerging(_ fails: Bool) { failsMerging = fails }

    func merge(_ record: ImportedRecord) async throws -> MergeResult {
        await beforeMerge?()
        if failsMerging { throw FakeError("disk full") }
        let result = try await inner.merge(record)
        await afterMerge?()
        return result
    }
    func load() async throws -> LibrarySnapshot {
        await beforeRead?()
        let library = try await inner.load()
        await afterRead?()
        return library
    }
    func save(_ project: Project) async throws { try await inner.save(project) }
    func deleteProject(_ id: String) async throws { try await inner.deleteProject(id) }
    func save(_ document: Document, data: Data?) async throws {
        if data != nil { await beforeSavingFile?() }
        try await inner.save(document, data: data)
    }
    func deleteDocument(_ id: String) async throws { try await inner.deleteDocument(id) }
    nonisolated func fileURL(for document: Document) -> URL { inner.fileURL(for: document) }
    func save(_ annotations: [Annotation], for documentID: String) async throws {
        await beforeSavingNotes?()
        try await inner.save(annotations, for: documentID)
    }
    func save(_ messages: [ChatMessage], for key: ChatKey) async throws { try await inner.save(messages, for: key) }
    func save(_ session: TutorSession?, for documentID: String) async throws { try await inner.save(session, for: documentID) }
    func save(readingPositions: [String: Int]) async throws { try await inner.save(readingPositions: readingPositions) }
    func save(_ settings: AppSettings) async throws { try await inner.save(settings) }
}

private struct Generator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return state ^ (state >> 29)
    }
}

/// Edits made while a web import runs, checked in memory and on disk.
@MainActor @Suite struct ImportRaceTests {
    private let folder: URL
    private let store: HookedStore
    private let app: AppModel
    private static let documents = ["d1", "d2", "d3"]
    private static let webNotes = ["w1", "w2", "w3"]

    init() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "ScholarLensRace-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder.appending(path: "blobs"), withIntermediateDirectories: true)
        store = HookedStore(root: folder.appending(path: "library"))
        app = await makeApp(store: store)
    }

    private func remove() { try? FileManager.default.removeItem(at: folder) }

    /// Every document gets the same three notes, a chat, a finished tutor session and a position.
    private func writeWebLibrary() throws {
        func each(_ value: (String) -> String) -> String { "{" + Self.documents.map { "\"\($0)\":" + value($0) }.joined(separator: ",") + "}" }
        let notes = Self.webNotes.map { #"{"id":"\#($0)","type":"comment","note":"web","page":1}"# }.joined(separator: ",")
        let chat = #"[{"id":1,"role":"user","content":"q"},{"id":2,"role":"assistant","content":"a"}]"#
        let state = #"""
        {"projects":{"p":{"name":"P"}},"marginalia":\#(each { _ in "[\(notes)]" }),
         "chats":{"d1":\#(chat),"d2":\#(chat),"d3":\#(chat),"project-p":\#(chat)},
         "tutorSessions":\#(each { _ in #"{"scope":"web","depth":"Recall","chunks":["c"],"isActive":true}"# }),
         "readingPositions":\#(each { _ in "9" }),"settings":{"llmEndpoint":"http://web/v1"}}
        """#
        try Data(state.utf8).write(to: folder.appending(path: "state.json"))
        try Data(each { #"{"name":"\#($0).txt","type":"text","projectId":"p"}"# }.utf8).write(to: folder.appending(path: "documents.json"))
        for id in Self.documents { try Data(id.utf8).write(to: folder.appending(path: "blobs/\(id).bin")) }
    }

    private func merge(_ record: ImportedRecord) async throws -> MergeResult { try await app.merge(record) }

    private func note(_ id: String) -> Annotation { Annotation(id: id, kind: .comment, page: 1) }
    private func ids(_ documentID: String = "d1") -> [String] { app.annotations(for: documentID).map(\.id) }

    private func addDocument() async {
        #expect(await app.addDocument(Document(id: "d1", name: "d1.txt", kind: .text), data: Data("d1".utf8)))
    }

    /// The rule everything here rests on: once writes have finished, memory and disk hold the same library.
    private func expectMemoryMatchesDisk(_ comment: Comment? = nil, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        await app.flush()
        let disk = try await FileLibraryStore(root: store.inner.root).load()
        #expect(Set(app.projects) == Set(disk.projects), comment, sourceLocation: sourceLocation)
        #expect(app.documents.count == disk.documents.count && Set(app.documents) == Set(disk.documents), comment, sourceLocation: sourceLocation)
        #expect(app.annotations.filter { !$0.value.isEmpty } == disk.annotations, comment, sourceLocation: sourceLocation)
        #expect(app.chats.filter { !$0.value.isEmpty } == disk.chats, comment, sourceLocation: sourceLocation)
        #expect(app.tutorSessions == disk.tutorSessions, comment, sourceLocation: sourceLocation)
        #expect(app.readingPositions == disk.readingPositions, comment, sourceLocation: sourceLocation)
        #expect(app.settings == disk.settings, comment, sourceLocation: sourceLocation)
        #expect(app.errorMessage == nil && disk.damagedRecords.isEmpty, comment, sourceLocation: sourceLocation)
    }

    // MARK: One record, with edits on both sides of the store's step

    @Test func notesAddedAroundAMergeAreKept() async throws {
        defer { remove() }
        await addDocument()
        app.addAnnotation(note("before"), to: "d1")
        await store.onMerge(
            before: { app.addAnnotation(note("during"), to: "d1") },
            after: { app.addAnnotation(note("after"), to: "d1") }
        )
        #expect(try await merge(.annotations([note("w1"), note("w2")], documentID: "d1")) == .added(2))
        #expect(ids() == ["before", "w1", "w2", "during", "after"])
        try await expectMemoryMatchesDisk()
    }

    @Test func aNoteDeletedOrEditedDuringAMergeStaysThatWay() async throws {
        defer { remove() }
        await addDocument()
        app.setAnnotations([note("a"), note("b")], for: "d1")
        await store.onMerge(before: {
            app.deleteAnnotation("a", from: "d1")
            app.updateAnnotation("b", in: "d1") { $0.note = "edited" }
            app.deleteAnnotation("w1", from: "d1")
        })
        _ = try await merge(.annotations([note("w1"), note("w2")], documentID: "d1"))
        #expect(ids() == ["b", "w2"] && app.annotations(for: "d1")[0].note == "edited")
        try await expectMemoryMatchesDisk()
    }

    @Test func chatTutorPositionAndSettingsEditsWin() async throws {
        defer { remove() }
        await addDocument()
        let web = [ChatMessage(id: "1", role: .user, content: "q"), ChatMessage(id: "2", role: .assistant, content: "a")]
        let typed = ChatMessage(id: "typed", role: .user, content: "mine")
        var webSettings = AppSettings()
        webSettings.endpoint = "http://web/v1"

        await store.onMerge(before: { app.setChat((app.chats[.document("d1")] ?? []) + [typed], for: .document("d1")) })
        #expect(try await merge(.chat(web, .document("d1"))) == .added(1))
        #expect(app.chats[.document("d1")]?.map(\.id) == ["1", "2", "typed"])

        await store.onMerge(before: { app.setTutorSession(TutorSession(scope: "mine", depth: .recall, chunks: []), for: "d1") })
        _ = try await merge(.tutorSession(TutorSession(scope: "web", depth: .recall, chunks: []), documentID: "d1"))
        #expect(app.tutorSessions["d1"]?.scope == "mine")

        await store.onMerge(before: { app.setReadingPosition(3, for: "d1") })
        _ = try await merge(.readingPositions(["d1": 9]))
        #expect(app.readingPositions == ["d1": 3])

        await store.onMerge(before: { app.updateSettings { $0.appearance = .dark } })
        _ = try await merge(.settings(webSettings))
        #expect(app.settings.endpoint == "http://web/v1" && app.settings.appearance == .dark)
        try await expectMemoryMatchesDisk()

        // Edits already queued when the import arrives.
        await store.onMerge()
        app.setChat([typed], for: .document("d1"))
        app.setReadingPosition(4, for: "d1")
        #expect(try await merge(.chat(web, .document("d1"))) == .conflict)
        #expect(try await merge(.tutorSession(TutorSession(scope: "web", depth: .recall, chunks: []), documentID: "d1")) == .unchanged)
        #expect(try await merge(.readingPositions(["d1": 9])) == .unchanged)
        #expect(try await merge(.settings(AppSettings())) == .conflict)
        #expect(app.chats[.document("d1")] == [typed] && app.readingPositions == ["d1": 4])
        try await expectMemoryMatchesDisk()
    }

    @Test func nothingIsImportedForADocumentDeletedMeanwhile() async throws {
        defer { remove() }
        await addDocument()
        await store.onMerge(before: { app.deleteDocument("d1") })
        _ = try await merge(.annotations([note("w1")], documentID: "d1"))
        await store.onMerge()
        #expect(try await merge(.annotations([note("w1")], documentID: "d1")) == .missingOwner)
        #expect(try await merge(.chat([ChatMessage(role: .user, content: "q")], .document("d1"))) == .missingOwner)
        #expect(try await merge(.readingPositions(["d1": 2])) == .unchanged)
        #expect(app.annotations.isEmpty && app.documents.isEmpty)
        try await expectMemoryMatchesDisk()
    }

    @Test func aProjectDeletedWhileItsDocumentIsCopiedLeavesTheDocumentUnfiled() async throws {
        defer { remove() }
        try writeWebLibrary()
        let file = folder.appending(path: "blobs/d1.bin")
        let project = app.addProject(name: "P")
        for moment in ["before", "after"] {
            let document = Document(id: moment, name: moment, kind: .text, projectID: project.id)
            await store.onMerge(before: { if moment == "before" { app.deleteProject(project.id) } }, after: { if moment == "after" { app.deleteProject(project.id) } })
            #expect(try await merge(.document(document, file: file)) == .added(1))
            #expect(app.documents.last?.id == moment && app.documents.last?.projectID == nil)
            try await expectMemoryMatchesDisk()
            await store.onMerge()
            _ = try await merge(.project(project))
        }
    }

    @Test func aFileReplacedDuringARenameOrDeleteDoesNotUndoIt() async throws {
        defer { remove() }
        await addDocument()
        var document = app.documents[0]
        document.addedAt = .distantPast
        await store.onSaveFile {
            var renamed = app.documents[0]
            renamed.name = "renamed"
            app.update(renamed)
        }
        try await app.replaceContents(of: document, with: Data("new".utf8))
        #expect(app.documents.map(\.name) == ["renamed"] && app.documents[0].addedAt == .distantPast)
        #expect(try Data(contentsOf: store.fileURL(for: document)) == Data("new".utf8))
        try await expectMemoryMatchesDisk()

        await store.onSaveFile { app.deleteDocument("d1") }
        try await app.replaceContents(of: document, with: Data("newer".utf8))
        #expect(app.documents.isEmpty)
        try await expectMemoryMatchesDisk()
    }

    // MARK: Loading

    /// Where an edit can land while a load runs. The second round exists when the first one had to start over.
    enum Moment: Int, CaseIterable { case flush1, beforeRead1, afterRead1, flush2, beforeRead2, afterRead2 }

    /// Every combination of those moments. Each edit builds on what memory holds at the time, so if stale data ever
    /// reached memory, the next edit would save it over the one before.
    @Test(arguments: 0..<64) func editsDuringALoadAreNeverReplacedByWhatWasRead(combination: Int) async throws {
        defer { remove() }
        await addDocument()
        var reads = 0
        var notes = ["queued"], documents: Set = ["d1"]
        var done: Set<Moment> = []
        func edit(at moment: Moment) async {
            guard combination & (1 << moment.rawValue) != 0, done.insert(moment).inserted else { return }
            app.addAnnotation(note("\(moment)"), to: "d1")
            notes.append("\(moment)")
            // Added straight to the store, and only then to memory.
            await app.addDocument(Document(id: "\(moment)", name: "n", kind: .text), data: Data())
            documents.insert("\(moment)")
        }
        await store.onSaveNotes { await edit(at: reads == 0 ? .flush1 : .flush2) }
        await store.onRead(
            before: { reads += 1; if reads <= 2 { await edit(at: reads == 1 ? .beforeRead1 : .beforeRead2) } },
            after: { if reads <= 2 { await edit(at: reads == 1 ? .afterRead1 : .afterRead2) } }
        )
        app.addAnnotation(note("queued"), to: "d1")
        await app.load()
        #expect(ids() == notes)
        #expect(app.documents.count == documents.count && Set(app.documents.map(\.id)) == documents)
        #expect((reads > 1) == (combination & 0b111 != 0), "An edit in the first round makes the load start over.")
        await store.onSaveNotes(nil)
        await store.onRead()
        try await expectMemoryMatchesDisk()
    }

    @Test func aFailedMergeIsNotShownAsImported() async throws {
        defer { remove() }
        try writeWebLibrary()
        await addDocument()
        app.addAnnotation(note("mine"), to: "d1")
        await store.failMerging(true)
        let job = WebLibraryImport()
        await job.start(folder, into: app)
        #expect(job.state == .failed("disk full"))
        #expect(app.projects.isEmpty && ids() == ["mine"])
        try await expectMemoryMatchesDisk()

        await store.failMerging(false)
        await job.start(folder, into: app)
        #expect(ids() == ["mine"] + Self.webNotes)
        try await expectMemoryMatchesDisk()
    }

    // MARK: Whole imports

    @Test(arguments: 1...25) func aBusyReaderLosesNothingDuringAnImport(seed: Int) async throws {
        defer { remove() }
        try writeWebLibrary()
        await addDocument()
        var random = Generator(state: UInt64(seed))
        var expected: [String: Set<String>] = [:]
        var messages: [String: Set<String>] = [:]
        var position: Int?
        var step = 0

        let job = WebLibraryImport()
        let importing = Task { await job.start(folder, into: app) }
        func edit() {
            guard let document = app.documents.randomElement(using: &random)?.id else { return }
            step += 1
            switch Int.random(in: 0..<6, using: &random) {
            case 0...2:
                app.addAnnotation(note("mine\(step)"), to: document)
                expected[document, default: []].insert("mine\(step)")
            case 3:
                guard let mine = expected[document]?.sorted().randomElement(using: &random) else { return }
                app.deleteAnnotation(mine, from: document)
                expected[document]?.remove(mine)
            case 4:
                let key = ChatKey.document(document)
                app.setChat((app.chats[key] ?? []) + [ChatMessage(id: "mine\(step)", role: .user, content: "?")], for: key)
                messages[document, default: []].insert("mine\(step)")
            default:
                position = step
                app.setReadingPosition(step, for: "d1")
            }
        }
        while job.state == .idle || job.state == .importing {
            edit()
            for _ in 0..<Int.random(in: 1...6, using: &random) { await Task.yield() }
            // Edits come faster than writes finish, so let the queue drain or the import would never get its turn.
            if step > 40 || Int.random(in: 0..<4, using: &random) == 0 { try await Task.sleep(for: .milliseconds(1)) }
            if step > 40 { await app.flush() }
        }
        edit()
        await importing.value

        guard case .finished(let outcome) = job.state else { Issue.record("\(job.state)"); return }
        #expect(outcome.report.annotations == 9 && outcome.report.documents == 2)
        for document in Self.documents {
            #expect(Set(ids(document)) == expected[document, default: []].union(Self.webNotes), "seed \(seed), \(document)")
            #expect(ids(document).count == Set(ids(document)).count)
            #expect(messages[document, default: []].isSubset(of: Set((app.chats[.document(document)] ?? []).map(\.id))))
        }
        if let position { #expect(app.readingPositions["d1"] == position) }
        try await expectMemoryMatchesDisk("seed \(seed)")

        // Again, still editing, adds nothing.
        await job.start(folder, into: app)
        guard case .finished(let again) = job.state else { Issue.record("\(job.state)"); return }
        #expect(again.report.annotations == 0 && again.report.documents == 0)
        try await expectMemoryMatchesDisk("seed \(seed)")
    }
}
