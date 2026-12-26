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

    private func text(of document: Document, in f: LibraryFixture) throws -> String {
        try String(contentsOf: f.app.services.store.fileURL(for: document), encoding: .utf8)
    }

    @Test func changingTheFolderReplacesNoDocument() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("lecture1.txt", "course A", in: "A")
        try f.file("shared.txt", "shared", in: "A")
        try f.file("gone.txt", "only in A", in: "A")
        try f.file("lecture1.txt", "another course", in: "B")
        try f.file("shared copy.txt", "shared", in: "B")
        await f.library.openFolder(f.folder.appending(path: "A"))
        let project = f.app.projects[0], old = f.app.documents
        let lecture = try #require(old.first { $0.name == "lecture1.txt" }), shared = try #require(old.first { $0.name == "shared.txt" })

        await f.library.link(project, to: f.folder.appending(path: "B"))
        #expect(try text(of: lecture, in: f) == "course A")
        #expect(f.names == ["gone.txt", "lecture1 2.txt", "lecture1.txt", "shared.txt"])
        #expect(f.library.document(lecture.id)?.sourceName == nil)
        #expect(f.library.document(shared.id)?.sourceName == "shared copy.txt", "the same contents follow their file")
        #expect(f.library.dialog == nil, "nothing is offered for removal")

        // From now on it follows the new folder.
        try f.file("lecture1.txt", "another course, revised", in: "B")
        await f.library.rescan(project)
        #expect(try text(of: lecture, in: f) == "course A")
        #expect(try text(of: #require(f.app.documents.first { $0.name == "lecture1 2.txt" }), in: f) == "another course, revised")
        #expect(f.app.documents.count == 4)
    }

    @Test func aFileThatCouldNotBeReadInANewFolderIsStillAddedLater() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("notes.txt", "course A", in: "A")
        let other = try f.file("notes.txt", "course B", in: "B")
        try f.file("more.txt", "more", in: "B")
        await f.library.openFolder(f.folder.appending(path: "A"))
        let project = f.app.projects[0], old = f.app.documents[0]
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: other.path)
        await f.library.link(project, to: f.folder.appending(path: "B"))
        #expect(f.names == ["more.txt", "notes.txt"])

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: other.path)
        await f.library.rescan(project)
        #expect(f.app.documents.count == 3, "the other file with that name arrives, and nothing arrives twice")
        #expect(try text(of: old, in: f) == "course A")
        #expect(try f.app.documents.contains { try text(of: $0, in: f) == "course B" })
        await f.library.rescan(project)
        #expect(f.app.documents.count == 3)
    }

    @Test func aFolderThatMovedStillUpdatesItsDocuments() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "old", in: "one")
        try f.file("a.txt", "edited", in: "two")
        await f.library.openFolder(f.folder.appending(path: "one"))
        let project = f.app.projects[0]
        f.library.confirm(.locateFolder(project, reason: ""))
        #expect(f.library.picker == .movedFolder(projectID: project.id))
        await f.library.link(project, to: f.folder.appending(path: "two"), isSameFolder: true)
        #expect(f.names == ["a.txt"])
        #expect(try text(of: f.app.documents[0], in: f) == "edited")
    }

    @Test func linkingAgainFollowsTheSameFiles() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "a")
        let b = try f.file("b.txt", "b")
        await f.library.openFolder(f.folder)
        let project = f.app.projects[0]
        var renamed = try #require(f.app.documents.first { $0.name == "b.txt" })
        renamed.name = "Better name"
        f.app.update(renamed)
        f.library.unlinkFolder(of: project)
        await f.library.link(project, to: f.folder)
        #expect(f.names == ["Better name", "a.txt"])
        try Data("b, revised".utf8).write(to: b)
        await f.library.rescan(project)
        #expect(try text(of: renamed, in: f) == "b, revised")
    }

    @Test func oneFolderHasOneProject() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        try f.file("a.txt", "a")
        await f.library.openFolder(f.folder)
        let first = f.app.projects[0], second = f.app.addProject(name: "Second")
        await f.library.link(second, to: f.folder)
        #expect(f.library.project(second.id)?.folderPath == nil && f.app.documents.count == 1)
        guard case .folderInUse(let owner) = f.library.dialog else { Issue.record("expected to be told"); return }
        #expect(owner.id == first.id)
        f.library.confirm(.folderInUse(owner))
        #expect(f.library.scope == .project(first.id))
        f.library.dismissDialog()

        f.library.present(.newProject(moving: []))
        f.library.chooseDraftFolder(f.folder)
        #expect(f.library.draftFolder == nil && f.library.draftFolderOwner?.id == first.id)
    }

    @Test func documentsMovedOutOrDeletedStayAway() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let moved = try f.file("moved.txt", "m")
        try f.file("deleted.txt", "d")
        try f.file("kept.txt", "k")
        await f.library.openFolder(f.folder)
        let project = f.app.projects[0], thesis = f.app.addProject(name: "Thesis")
        func id(_ name: String) throws -> String { try #require(f.app.documents.first { $0.name == name }).id }
        let movedID = try id("moved.txt")
        f.library.move([movedID], to: thesis.id, announce: true)
        f.library.delete([try #require(f.library.document(id("deleted.txt")))])
        await f.library.rescan(project)
        #expect(f.names == ["kept.txt", "moved.txt"])
        #expect(f.library.project(project.id)?.dismissedFiles?.map(\.name) == ["moved.txt", "deleted.txt"])

        // Back where it was, it follows its file again.
        f.library.undoLastMove()
        #expect(f.library.project(project.id)?.dismissedFiles?.map(\.name) == ["deleted.txt"])
        await f.library.rescan(project)
        #expect(f.app.documents.count == 2)

        f.library.move([movedID], to: thesis.id)
        try Data("m, revised".utf8).write(to: moved)
        await f.library.rescan(project)
        #expect(f.app.documents(in: project.id).map(\.name).sorted() == ["kept.txt", "moved.txt"], "a changed file is new again")
        #expect(try text(of: #require(f.library.document(movedID)), in: f) == "m")
        #expect(f.library.project(project.id)?.dismissedFiles?.map(\.name) == ["deleted.txt"])
    }

    @Test func aWaitingRemovalForgetsDocumentsFiledElsewhere() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        let old = try f.file("old.txt", "old"), other = try f.file("other.txt", "other")
        await f.library.openFolder(f.folder)
        let project = f.app.projects[0], thesis = f.app.addProject(name: "Thesis")
        try FileManager.default.removeItem(at: old)
        try FileManager.default.removeItem(at: other)
        f.library.present(.newProject(moving: []))
        await f.library.rescan(project)
        f.library.move([try #require(f.app.documents.first { $0.name == "old.txt" }).id], to: thesis.id)
        f.library.dismissDialog()
        #expect(await eventually { f.library.dialog != nil })
        guard case .removeMissing(let missing, _, _) = f.library.dialog else { Issue.record("expected to be asked"); return }
        #expect(missing.map(\.name) == ["other.txt"])
        // Filed while the question is on screen.
        f.library.move(missing.map(\.id), to: thesis.id)
        f.library.confirm(f.library.dialog!)
        #expect(f.names == ["old.txt", "other.txt"])
        f.library.dismissDialog()
        f.library.present(.removeMissing(missing, project, warning: ""))
        #expect(f.library.dialog == nil, "nothing is left to ask about")
    }

    @Test func changingTheFolderDuringARescanReadsTheNewOne() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        for i in 0..<150 { try f.file("x\(i).txt", "x\(i)", in: "X") }
        try f.file("y.txt", "y", in: "Y")
        let project = f.app.addProject(name: "P")
        let first = Task { await f.library.link(project, to: f.folder.appending(path: "X")) }
        while f.app.documents.count < 3 { await Task.yield() }
        await f.library.link(project, to: f.folder.appending(path: "Y"))
        await first.value
        #expect(f.app.documents.count < 150)
        #expect(f.app.documents.compactMap(\.sourceName) == ["y.txt"])
        #expect(f.library.rescanning.isEmpty && f.library.dialog == nil)
    }

    @Test func unlinkingStopsARescan() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        for i in 0..<150 { try f.file("x\(i).txt", "x\(i)", in: "X") }
        let project = f.app.addProject(name: "P")
        let first = Task { await f.library.link(project, to: f.folder.appending(path: "X")) }
        while f.app.documents.count < 3 { await Task.yield() }
        f.library.unlinkFolder(of: project)
        await first.value
        #expect(f.app.documents.count < 150 && f.app.documents.allSatisfy { $0.sourceName == nil })
        #expect(f.library.rescanning.isEmpty && f.library.dialog == nil && f.library.progress == nil)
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
