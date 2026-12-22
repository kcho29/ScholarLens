import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Rows of PARITY.md that no other test covers. Their IDs are in the comments.
@MainActor struct LibraryParityTests {
    private func onDisk() throws -> (fixture: LibraryFixture, root: URL) {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        return (try LibraryFixture(store: FileLibraryStore(root: root)), root)
    }

    private func relaunch(_ root: URL) async -> LibraryModel {
        var services = AppServices.stub()
        services.store = FileLibraryStore(root: root)
        let library = LibraryModel(app: AppModel(services: services), defaults: UserDefaults(suiteName: root.appending(path: "preferences").path)!)
        await library.start()
        return library
    }

    // MARK: Where documents go

    /// LIB-05, LIB-10, LIB-19, LIB-20, LIB-23, BUG-35.
    @Test func filesGoWhereTheReaderIsLooking() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        await f.library.add([try f.file("loose.txt", "loose")], to: f.library.destinationProjectID)
        let project = f.app.addProject(name: "P")
        f.library.scope = .project(project.id)
        await f.library.add([try f.file("inside.txt", "inside")], to: f.library.destinationProjectID)
        #expect(f.library.rows.map(\.name) == ["inside.txt"])
        f.library.scope = .unfiled
        #expect(f.library.rows.map(\.name) == ["loose.txt"])

        // Opened from Recents, a document still brings its project along.
        f.library.scope = .recent
        let inside = try #require(f.app.documents.first { $0.name == "inside.txt" })
        f.library.open(inside.id)
        #expect(f.library.destinationProjectID == project.id)
        await f.library.add([try f.file("two.txt", "two"), try f.file("three.txt", "three")], to: f.library.destinationProjectID)
        #expect(f.library.readerDocuments.map(\.name) == ["three.txt", "two.txt", "inside.txt"], "newest first")
        #expect(f.app.reader?.document.name == "three.txt")
        f.app.closeReader()
        #expect(f.library.scope == .recent)
    }

    /// URL-13.
    @Test func aLinkGoesIntoTheProjectShown() async throws {
        let f = try LibraryFixture(importer: FixedImporter(resource: .init(name: "Title", kind: .web, data: Data("<p>x</p>".utf8), article: .init(url: "https://example.com/a"))))
        await f.library.start()
        let project = f.app.addProject(name: "P")
        f.library.scope = .project(project.id)
        _ = try await f.library.importLink("https://example.com/a", to: f.library.destinationProjectID)
        #expect(f.library.rows.map(\.name) == ["Title"] && f.app.documents[0].projectID == project.id)
        #expect(f.library.selection == [f.app.documents[0].id])
    }

    /// LIB-16, LIB-21, BUG-60.
    @Test func deletingAnotherDocumentKeepsTheOpenOne() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        await f.library.add(try ["a.txt", "b.txt", "c.txt"].map { try f.file($0, $0) }, to: nil)
        f.library.open(f.app.documents[0].id)
        f.library.open(f.app.documents[1].id)
        f.library.present(.deleteDocuments([f.app.documents[2]]))
        #expect(f.app.documents.count == 3, "asking deletes nothing")
        f.library.confirm(try #require(f.library.dialog))
        #expect(f.names == ["a.txt", "b.txt"])
        #expect(f.app.reader?.document.name == "b.txt")
        f.library.delete([f.app.documents[0]])
        #expect(f.app.reader?.document.name == "b.txt")
    }

    /// LIB-06, PERS-01, BUG-03.
    @Test func theLibraryHoldsItsOwnCopyOfEverything() async throws {
        let (f, root) = try onDisk()
        defer { try? FileManager.default.removeItem(at: root) }
        await f.library.start()
        let urls = [try f.file("a.txt", "first"), try f.file("b.txt", "second")]
        await f.library.add(urls, to: nil)
        for url in urls { try FileManager.default.removeItem(at: url) }
        let ids = f.app.documents.map(\.id)
        let project = f.app.addProject(name: "P")
        f.app.setReadingPosition(3, for: ids[0])
        f.app.setReadingPosition(7, for: ids[1])
        f.app.addAnnotation(Annotation(kind: .assistant(.explain), page: 1, messages: [ChatMessage(role: .user, content: "Why?")]), to: ids[0])
        f.app.setTutorSession(TutorSession(scope: "All", depth: .recall, chunks: ["x"]), for: ids[0])
        f.app.setChat([ChatMessage(role: .user, content: "Hi")], for: .project(project.id))
        await f.app.flush()

        let next = await relaunch(root).app
        #expect(try next.documents.map { try String(contentsOf: next.services.store.fileURL(for: $0), encoding: .utf8) }.sorted() == ["first", "second"])
        #expect(next.readingPositions == [ids[0]: 3, ids[1]: 7])
        #expect(next.annotations == f.app.annotations && next.tutorSessions == f.app.tutorSessions && next.chats == f.app.chats)
        #expect(next.projects.map(\.id) == [project.id])
        // NAV-13: the side panel starts on its first tab.
        next.open(next.documents[0])
        #expect(next.reader?.railTab == .marginalia)
    }

    /// LIB-07.
    @Test func aDuplicateIsIndependent() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let url = try f.file("a.txt", "same")
        await f.library.add([url], to: nil)
        await f.library.add([url], to: nil)
        await f.library.addDuplicates(try #require(f.report).duplicates)
        #expect(f.names == ["a 2.txt", "a.txt"])
        f.app.addAnnotation(Annotation(kind: .comment, page: 1, note: "n"), to: f.app.documents[0].id)
        #expect(f.app.annotations(for: f.app.documents[1].id).isEmpty)
        f.library.delete([f.app.documents[0]])
        #expect(try Data(contentsOf: f.app.services.store.fileURL(for: f.app.documents[0])) == Data("same".utf8))
    }

    /// LIB-11.
    @Test func sizesReadLikeFinder() {
        func label(_ bytes: Int64?) -> String {
            LibraryRow(document: Document(name: "a", kind: .pdf), projectName: "", facts: FileFacts(bytes: bytes), page: nil, lastOpened: nil).sizeLabel
        }
        #expect(label(500_000) == Int64(500_000).formatted(.byteCount(style: .file)))
        #expect(label(500_000).contains("500") && label(1_500_000).contains(1.5.formatted()))
        #expect(label(nil) == "Unknown")
    }

    // MARK: Folders

    /// FOLD-03, FOLD-04, FOLD-05, LIB-09.
    @Test func aFolderImportSkipsNoiseSortsByFileDateAndNamesWhatFailed() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        for (index, name) in ["old.txt", "new.txt", "middle.txt", "locked.txt"].enumerated() {
            let url = try f.file(name, name, in: "Papers")
            let age: Double = [300, 100, 200, 400][index]
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        for name in ["photo.png", "draft.docx", ".DS_Store", "._paper.pdf"] { try f.file(name, "x", in: "Papers") }
        let locked = f.folder.appending(path: "Papers/locked.txt")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        await f.library.openFolder(f.folder.appending(path: "Papers"))
        #expect(f.library.rows.map(\.name) == ["new.txt", "middle.txt", "old.txt"])
        #expect(f.report?.failures.map(\.name) == ["locked.txt"])
        #expect(f.app.reader == nil && f.library.scopeProject?.name == "Papers")
    }

    /// FOLD-08, FOLD-09, FOLD-10, BUG-06, BUG-07.
    @Test func theFolderLinkSurvivesARelaunch() async throws {
        let (f, root) = try onDisk()
        defer { try? FileManager.default.removeItem(at: root) }
        await f.library.start()
        try f.file("a.txt", "a", in: "Papers")
        let folder = f.folder.appending(path: "Papers")
        await f.library.openFolder(folder)
        await f.library.rescan(f.app.projects[0])
        #expect(f.names == ["a.txt"])
        await f.app.flush()

        let next = await relaunch(root)
        let project = try #require(next.app.projects.first)
        #expect(project.folderPath != nil)
        try f.file("b.txt", "b", in: "Papers")
        async let one: Void = next.rescan(project)
        async let two: Void = next.rescan(project)
        _ = await (one, two)
        await next.openFolder(folder)
        #expect(next.app.projects.count == 1 && next.app.documents.map(\.name).sorted() == ["a.txt", "b.txt"])
    }

    /// FOLD-14.
    @Test func aFolderThatMayNotBeReadRemovesNothing() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "a", in: "Papers")
        let folder = f.folder.appending(path: "Papers")
        await f.library.openFolder(folder)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        await f.library.rescan(f.app.projects[0])
        #expect(f.app.errorMessage?.contains("Papers") == true)
        #expect(f.names == ["a.txt"] && f.library.dialog == nil)
    }

    // MARK: Saving

    /// PERS-04, BUG-53: the reader saves positions at most twice a second, and quitting does not close it.
    @Test func thePageTurnedToJustBeforeQuittingIsSaved() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try FileManager.default.copyItem(at: TestPDF.numbered(12), to: f.folder.appending(path: "a.pdf"))
        await f.library.add([f.folder.appending(path: "a.pdf")], to: nil)
        let id = f.app.documents[0].id
        f.library.open(id)
        f.library.saveSession()
        #expect(f.app.readingPositions.isEmpty, "opening alone is not reading")

        let session = try #require(f.app.reader)
        let reader = PDFReaderController(session: session, model: f.app, preferences: .none)
        defer { reader.close() }
        reader.setLayout(.single)
        await reader.open()
        for page in 2...6 { reader.go(to: page) }
        f.library.saveSession()
        await f.app.flush()
        #expect(session.currentPage == 6)
        #expect(try await f.app.services.store.load().readingPositions[id] == 6)
    }

    /// PERS-06.
    @Test func aNoteThatCannotBeSavedIsReported() async throws {
        let (f, root) = try onDisk()
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        await f.library.start()
        await f.library.add([try f.file("a.txt", "a")], to: nil)
        await f.app.flush()
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: root.path)
        f.app.addAnnotation(Annotation(kind: .comment, page: 1, note: "n"), to: f.app.documents[0].id)
        await f.app.flush()
        #expect(f.app.errorMessage?.hasPrefix("A change could not be saved.") == true)

        // Once there is room again, the next change or quitting saves it.
        let id = f.app.documents[0].id
        #expect(await !f.app.flush())
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: root.path)
        await f.app.load()
        #expect(f.app.annotations(for: id).count == 1, "reading the library again keeps it")
        #expect(await f.app.flush())
        #expect(await relaunch(root).app.annotations(for: id).map(\.note) == ["n"])
    }

    @Test func aDocumentOfADamagedProjectIsUnfiled() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.documents = [Document(id: "a", name: "a.txt", kind: .text, projectID: "gone")]
        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        f.library.scope = .unfiled
        f.library.refreshRows()
        #expect(f.library.rows.map(\.id) == ["a"] && f.app.documents[0].projectID == "gone")
        f.app.open(f.app.documents[0])
        #expect(f.library.destinationProjectID == nil && f.library.readerDocuments.map(\.id) == ["a"])
    }

    @Test func aCoverGivenUpIsDrawnTheNextTime() async throws {
        let document = Document(name: "a.pdf", kind: .pdf), url = try TestPDF.numbered(1), store = CoverStore()
        let task = Task { await store.cover(of: document, at: url) }
        task.cancel()
        _ = await task.value
        #expect(await store.cover(of: document, at: url) != nil)
    }

    @Test func filesOfADeletedFolderProjectStopArriving() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        for number in 1...40 { try f.file("\(number).txt", "text \(number)", in: "Papers") }
        let opening = Task { await f.library.openFolder(f.folder.appending(path: "Papers", directoryHint: .isDirectory)) }
        #expect(await eventually { !f.app.documents.isEmpty })
        f.app.deleteProject(try #require(f.app.projects.first).id)
        await opening.value
        #expect(f.app.documents.count < 40)
    }

    /// PERS-07.
    @Test func oneDamagedFileIsKeptAndTheRestOpens() async throws {
        let (f, root) = try onDisk()
        defer { try? FileManager.default.removeItem(at: root) }
        await f.library.start()
        await f.library.add([try f.file("a.txt", "a"), try f.file("b.txt", "b")], to: nil)
        await f.app.flush()
        let record = try #require(FileManager.default.contentsOfDirectory(at: root.appending(path: "documents"), includingPropertiesForKeys: nil).first { (try? String(contentsOf: $0, encoding: .utf8))?.contains("a.txt") == true })
        try Data("{broken".utf8).write(to: record)

        let next = await relaunch(root)
        #expect(next.app.documents.map(\.name) == ["b.txt"])
        guard case .damagedRecords(let names) = next.dialog else { Issue.record("not told"); return }
        #expect(try names.allSatisfy { try String(contentsOf: root.appending(path: "damaged/\($0)"), encoding: .utf8) == "{broken" })
    }

    /// NAV-12, BUG-42.
    @Test func nothingLooksEmptyWhileTheLibraryLoads() async throws {
        let f = try LibraryFixture(store: SlowStore())
        #expect(f.library.phase == .loading)
        let work = Task { await f.library.start() }
        try await Task.sleep(for: .milliseconds(50))
        #expect(f.library.phase == .loading)
        await work.value
        #expect(f.library.phase == .ready)
    }

    /// THEME-01, SET-10.
    @Test func everyWindowFollowsTheTheme() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let before = NSApplication.shared.appearance
        defer { NSApplication.shared.appearance = before }
        func window(_ view: some View) -> OffscreenWindow {
            let window = OffscreenWindow(contentRect: .init(x: -9000, y: -9000, width: 1000, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view.environment(f.app).environment(f.library))
            return window
        }
        let windows = [window(RootView()), window(SettingsRoot())]
        for look in [Appearance.dark, .light, .dark] {
            f.app.updateSettings { $0.appearance = look }
            let expected: NSAppearance.Name = look == .dark ? .darkAqua : .aqua
            #expect(await eventually { windows.allSatisfy { $0.contentView?.layoutSubtreeIfNeeded(); return $0.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == expected } }, "\(look)")
        }
        f.app.updateSettings { $0.appearance = .system }
        #expect(await eventually { windows[0].contentView?.layoutSubtreeIfNeeded(); return NSApplication.shared.appearance == nil })
        for window in windows { window.contentView = nil; window.close() }
    }
}

/// Takes a while to open, as a large library does.
private actor SlowStore: LibraryStore {
    private let inner = InMemoryStore()
    func load() async throws -> LibrarySnapshot {
        try await Task.sleep(for: .milliseconds(200))
        return await inner.load()
    }
    func save(_ project: Project) async throws { await inner.save(project) }
    func deleteProject(_ id: String) async throws { await inner.deleteProject(id) }
    func save(_ document: Document, data: Data?) async throws { try await inner.save(document, data: data) }
    func deleteDocument(_ id: String) async throws { await inner.deleteDocument(id) }
    nonisolated func fileURL(for document: Document) -> URL { inner.fileURL(for: document) }
    func save(_ annotations: [Annotation], for documentID: String) async throws { await inner.save(annotations, for: documentID) }
    func save(_ messages: [ChatMessage], for key: ChatKey) async throws { await inner.save(messages, for: key) }
    func save(_ session: TutorSession?, for documentID: String) async throws { await inner.save(session, for: documentID) }
    func save(readingPositions: [String: Int]) async throws { await inner.save(readingPositions: readingPositions) }
    func save(_ settings: AppSettings) async throws { await inner.save(settings) }
    func merge(_ record: ImportedRecord) async throws -> MergeResult { try await inner.merge(record) }
}
