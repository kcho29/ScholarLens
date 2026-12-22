import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor struct LibraryImportTests {
    @Test func addsEverySupportedTypeAndSelectsThem() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let names = ["a.PDF", "b.txt", "c.md", "d.markdown", "e.html", "f.htm", "g.pptx"]
        await f.library.add(try names.map { try f.file($0, "contents of \($0)") }, to: nil)

        #expect(f.names == names)
        #expect(f.app.documents.map(\.kind) == [.pdf, .text, .markdown, .markdown, .html, .html, .pptx])
        #expect(f.library.selection == Set(f.app.documents.map(\.id)))
        #expect(f.library.dialog == nil)
        #expect(f.library.notice == "Added 7 documents")
        #expect(f.library.progress == nil)
    }

    @Test func reportsWhatWasLeftOutAndAddsTheRest() async throws {
        let store = FailingStore(refusing: "refused.txt")
        let f = try LibraryFixture(store: store)
        await f.library.start()
        await f.library.add([
            try f.file("good.txt", "good"), try f.file("photo.png", "x"), try f.file("noextension", "x"),
            try f.file("refused.txt", "r"), f.folder.appending(path: "gone.txt"),
        ], to: nil)

        let report = try #require(f.report)
        #expect(f.names == ["good.txt"])
        #expect(report.unsupported == ["photo.png", "noextension"])
        #expect(report.failures.map(\.name) == ["refused.txt", "gone.txt"])
        #expect(report.failures[0].reason == "The disk is full.")
        #expect(report.title == "Added 1 of 5 files")
        #expect(f.app.errorMessage == nil)
    }

    @Test func skipsIdenticalFilesButCanAddThemAnyway() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let url = try f.file("a.txt", "same")
        await f.library.add([url], to: nil)
        await f.library.add([url, try f.file("renamed.txt", "same")], to: nil)

        let report = try #require(f.report)
        #expect(f.names == ["a.txt"])
        #expect(report.duplicates.count == 2 && report.addedIDs.isEmpty)

        await f.library.addDuplicates(report.duplicates)
        #expect(f.names == ["a 2.txt", "a.txt", "renamed.txt"])
    }

    @Test func duplicatesWithinOneDropAreCaught() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        await f.library.add([try f.file("a.txt", "same"), try f.file("b.txt", "same")], to: nil)
        #expect(f.names == ["a.txt"])
        #expect(f.report?.duplicates.map(\.url.lastPathComponent) == ["b.txt"])
    }

    @Test func sameFileMayBeInTwoProjects() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let one = f.app.addProject(name: "One"), two = f.app.addProject(name: "Two")
        let url = try f.file("a.txt", "same")
        await f.library.add([url], to: one.id)
        await f.library.add([url], to: two.id)
        #expect(f.app.documents.map(\.projectID) == [one.id, two.id])
        #expect(f.app.documents.map(\.name) == ["a.txt", "a.txt"])
    }

    @Test func differentFilesWithOneNameAreNumbered() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        await f.library.add([try f.file("a.txt", "first")], to: nil)
        await f.library.add([try f.file("a.txt", "second", in: "other")], to: nil)
        #expect(f.names == ["a 2.txt", "a.txt"])
    }

    @Test func overlappingImportsBothFinish() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let first = try (0..<20).map { try f.file("a\($0).txt", "a\($0)") }
        let second = try (0..<20).map { try f.file("b\($0).txt", "b\($0)") }
        async let one: Void = f.library.add(first, to: nil)
        async let two: Void = f.library.add(second, to: nil)
        _ = await (one, two)
        #expect(f.app.documents.count == 40)
        #expect(f.library.progress == nil)
        #expect(f.library.rows.count == 40)
    }

    @Test func cancellingStopsAndTheNextImportWorks() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let urls = try (0..<200).map { try f.file("\($0).txt", "\($0)") }
        let work = Task { await f.library.add(urls, to: nil) }
        while f.app.documents.isEmpty { await Task.yield() }
        f.library.cancelImport()
        await work.value
        #expect(f.app.documents.count < 200)
        #expect(f.library.progress == nil)
        let before = f.app.documents.count
        await f.library.add([try f.file("later.txt", "later")], to: nil)
        #expect(f.app.documents.count == before + 1)
    }

    @Test func addingWhileReadingOpensTheNewDocument() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        await f.library.add([try f.file("a.txt", "a")], to: nil)
        f.library.open(f.app.documents[0].id)
        await f.library.add([try f.file("b.txt", "b")], to: nil)
        #expect(f.app.reader?.document.name == "b.txt")
    }

    @Test func aFolderDroppedOnAProjectAddsItsFiles() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let project = f.app.addProject(name: "P")
        try f.file("x.txt", "x", in: "sub")
        await f.library.add([f.folder.appending(path: "sub")], to: project.id)
        #expect(f.app.projects.count == 1)
        #expect(f.app.documents.map(\.projectID) == [project.id])
        #expect(f.app.documents.first?.sourceName == nil)
    }

    // MARK: Folders

    @Test func openingAFolderMakesAProjectAndRescanFindsChanges() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "a")
        try f.file("b.txt", "b")
        try f.file("copy of b.txt", "b")
        try f.file("skip.zip", "z")
        try f.file("nested.txt", "n", in: "sub")
        await f.library.openFolder(f.folder)

        let project = try #require(f.app.projects.first)
        #expect(project.name == f.folder.lastPathComponent)
        #expect(f.library.scope == .project(project.id))
        #expect(f.names == ["a.txt", "b.txt", "copy of b.txt"])

        // A renamed document still belongs to its file, and one added by hand belongs to none.
        let a = try #require(f.app.documents.first { $0.name == "a.txt" })
        f.library.present(.renameDocument(a))
        f.library.draftName = "  Better name  "
        f.library.confirm(.renameDocument(a))
        f.library.dismissDialog()
        await f.library.add([try f.file("own.txt", "own", in: "elsewhere")], to: project.id)

        await f.library.rescan(project)
        #expect(f.library.dialog == nil)
        #expect(f.library.notice == "No changes in the folder")

        let b = try #require(f.app.documents.first { $0.name == "b.txt" })
        f.app.addAnnotation(Annotation(kind: .comment, page: 1), to: b.id)
        try FileManager.default.removeItem(at: f.folder.appending(path: "a.txt"))
        try FileManager.default.removeItem(at: f.folder.appending(path: "b.txt"))
        try f.file("new.txt", "new")
        await f.library.openFolder(f.folder)

        #expect(f.app.projects.count == 1)
        #expect(f.names == ["Better name", "b.txt", "copy of b.txt", "new.txt", "own.txt"])
        guard case .removeMissing(let missing, _, let warning) = f.library.dialog else {
            Issue.record("expected to be asked")
            return
        }
        #expect(Set(missing.map(\.name)) == ["Better name", "b.txt"])
        #expect(warning.contains("b.txt") && !warning.contains("Better name"))
        f.library.confirm(f.library.dialog!)
        #expect(f.names == ["copy of b.txt", "new.txt", "own.txt"])
    }

    @Test func aMissingFolderRemovesNothing() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "a", in: "linked")
        let linked = f.folder.appending(path: "linked")
        await f.library.openFolder(linked)
        try FileManager.default.removeItem(at: linked)
        await f.library.rescan(f.app.projects[0])
        guard case .locateFolder(_, let reason) = f.library.dialog else { Issue.record("expected to be asked"); return }
        #expect(reason.contains("could not be found"))
        #expect(f.app.documents.count == 1)
        #expect(f.library.rescanning.isEmpty)
        f.library.dismissDialog()

        try f.file("a.txt", "a", in: "moved")
        try f.file("b.txt", "b", in: "moved")
        await f.library.link(f.app.projects[0], to: f.folder.appending(path: "moved"))
        #expect(f.names == ["a.txt", "b.txt"])
        #expect(f.app.projects[0].folderPath?.hasSuffix("moved") == true)
        #expect(f.library.dialog == nil)
    }

    @Test func movingToAnotherLinkedProjectIsNotSeenAsRemoved() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "a", in: "one")
        try f.file("b.txt", "b", in: "two")
        await f.library.openFolder(f.folder.appending(path: "one"))
        await f.library.openFolder(f.folder.appending(path: "two"))
        let two = f.app.projects[1]
        f.library.move([f.app.documents[0].id], to: two.id)
        await f.library.rescan(two)
        #expect(f.library.dialog == nil)
        #expect(f.app.documents(in: two.id).count == 2)
    }

    @Test func editedAndRenamedFilesKeepTheirNotes() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let edited = try f.file("edited.txt", "old")
        let renamed = try f.file("renamed.txt", "r")
        let touched = try f.file("touched.txt", "t")
        await f.library.openFolder(f.folder)
        let project = f.app.projects[0]
        for document in f.app.documents { f.app.addAnnotation(Annotation(kind: .comment, page: 1), to: document.id) }
        let ids = Set(f.app.documents.map(\.id))

        try Data("new contents".utf8).write(to: edited)
        try FileManager.default.moveItem(at: renamed, to: f.folder.appending(path: "better.txt"))
        for url in [edited, touched] {
            try FileManager.default.setAttributes([.modificationDate: Date.now.addingTimeInterval(90)], ofItemAtPath: url.path)
        }
        let open = try #require(f.app.documents.first { $0.name == "edited.txt" })
        f.library.open(open.id)
        let session = f.app.reader
        await f.library.rescan(project)

        #expect(Set(f.app.documents.map(\.id)) == ids)
        #expect(f.names == ["better.txt", "edited.txt", "touched.txt"])
        #expect(ids.allSatisfy { f.app.annotations(for: $0).count == 1 })
        #expect(try String(contentsOf: f.app.services.store.fileURL(for: open), encoding: .utf8) == "new contents")
        #expect(f.library.bytes(of: open.id) == 12)
        #expect(f.library.notice == "Updated 1")
        #expect(f.app.reader?.document.id == open.id && f.app.reader !== session)
        #expect(f.library.dialog == nil)

        await f.library.rescan(project)
        #expect(f.library.notice == "No changes in the folder")

        try Data().write(to: edited)
        await f.library.rescan(project)
        #expect(f.report?.failures.map(\.name) == ["edited.txt"])
        #expect(try String(contentsOf: f.app.services.store.fileURL(for: open), encoding: .utf8) == "new contents")
    }

    @Test func aDroppedFolderBecomesAProjectDatedLikeItsFiles() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let date = Date(timeIntervalSince1970: 1_600_000_000)
        let url = try f.file("a.txt", "a", in: "Papers")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        try f.file("deep.txt", "d", in: "Papers/sub")
        #expect(f.library.drop([f.folder.appending(path: "Papers")], on: nil))
        while f.app.documents.isEmpty { await Task.yield() }
        #expect(f.app.projects.map(\.name) == ["Papers"])
        #expect(f.app.documents.map(\.addedAt) == [date])
        #expect(f.app.reader == nil)
    }

    // MARK: Links and Finder

    @Test func linksAddOnceUnlessAsked() async throws {
        let article = ImportedResource(name: "Title", kind: .web, data: Data("<p>x</p>".utf8), article: .init(url: "https://example.com/a"))
        let f = try LibraryFixture(importer: FixedImporter(resource: article))
        await f.library.start()
        guard case .added = try await f.library.importLink("example.com/a", to: nil) else { Issue.record("not added"); return }
        guard case .duplicate(let resource) = try await f.library.importLink("example.com/a", to: nil) else { Issue.record("not caught"); return }
        #expect(f.names == ["Title"])
        try await f.library.save(resource, to: nil)
        #expect(f.names == ["Title", "Title 2"])
        #expect(f.app.documents[0].article?.url == "https://example.com/a")
        await #expect(throws: (any Error).self) { try await f.library.importLink("not a link", to: nil) }
    }

    @Test(arguments: [
        ("https://example.com/a?b=c#d", "https://example.com/a?b=c#d"), ("  arxiv.org/abs/1706.03762\n", "https://arxiv.org/abs/1706.03762"),
        ("10.1145/3292500.3330701", "https://doi.org/10.1145/3292500.3330701"), ("arXiv:1706.03762", "https://arxiv.org/abs/1706.03762"),
        ("http://localhost:8000/x", "http://localhost:8000/x"),
        ("", nil), ("hello", nil), ("two words.com", nil), ("ftp://example.com", nil), ("file:///etc/hosts", nil), ("javascript:alert(1)", nil),
    ] as [(String, String?)])
    func linkParsing(_ text: String, _ expected: String?) { #expect(LinkParser.url(from: text)?.absoluteString == expected) }

    @Test func finderFilesWaitForTheLibraryAndReopenExistingOnes() async throws {
        let f = try LibraryFixture()
        let url = try f.file("a.txt", "a")
        f.library.openFromFinder([url])
        await f.library.start()
        #expect(f.app.reader?.document.name == "a.txt")
        f.app.closeReader()
        await f.library.openFiles([url])
        #expect(f.app.documents.count == 1)
        #expect(f.app.reader?.document.name == "a.txt")
        #expect(f.library.dialog == nil)
    }
}
