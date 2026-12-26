import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor struct LibraryModelTests {
    private func filled() async throws -> LibraryFixture {
        let f = try LibraryFixture()
        await f.library.start()
        await f.library.add([
            try f.file("Paper 10.txt", "0123456789"), try f.file("paper 2.txt", "01"), try f.file("Résumé.md", "012"),
        ], to: nil)
        return f
    }

    @Test func sortsNamesTheWayFinderDoes() async throws {
        let f = try await filled()
        f.library.sortOrder = [KeyPathComparator(\.name, comparator: .localizedStandard)]
        #expect(f.library.rows.map(\.name) == ["paper 2.txt", "Paper 10.txt", "Résumé.md"])
        f.library.sortOrder = [KeyPathComparator(\.bytes, order: .reverse)]
        #expect(f.library.rows.map(\.bytes) == [10, 3, 2])
    }

    @Test func searchIgnoresCaseAccentsAndOrder() async throws {
        let f = try await filled()
        for (query, count) in [("PAPER", 2), ("10 pap", 1), ("resume", 1), ("  ", 3), ("nothing", 0)] {
            f.library.query = query
            f.library.refreshRows()
            #expect(f.library.rows.count == count, "\(query)")
        }
    }

    @Test func selectionNeverKeepsHiddenDocuments() async throws {
        let f = try await filled()
        #expect(f.library.selection.count == 3)
        f.library.query = "resume"
        f.library.refreshRows()
        #expect(f.library.selectedDocuments.map(\.name) == ["Résumé.md"])
        #expect(f.library.selection.count == 1)
        f.library.scope = .unfiled
        #expect(f.library.selection.isEmpty && f.library.query.isEmpty)
    }

    @Test func movingAndDeletingAProjectKeepsScopeValid() async throws {
        let f = try await filled()
        f.library.present(.newProject(moving: [f.app.documents[0].id]))
        f.library.draftName = "Thesis"
        f.library.confirm(.newProject(moving: [f.app.documents[0].id]))
        let project = f.app.projects[0]
        #expect(f.library.scope == .project(project.id))
        #expect(f.library.rows.map(\.projectName) == ["Thesis"])
        f.library.scope = .unfiled
        #expect(f.library.rows.count == 2)
        f.library.scope = .project(project.id)
        f.library.confirm(.deleteProject(project))
        #expect(f.library.scope == .unfiled)
        #expect(f.library.rows.count == 3)
    }

    @Test func blankNamesAreIgnored() async throws {
        let f = try await filled()
        let document = f.app.documents[0]
        f.library.present(.renameDocument(document))
        #expect(f.library.draftName == document.name)
        f.library.draftName = " \n"
        f.library.confirm(.renameDocument(document))
        f.library.confirm(.newProject(moving: []))
        #expect(f.app.documents[0].name == document.name)
        #expect(f.app.projects.isEmpty)
    }

    @Test func deletingTheOpenDocumentReturnsToTheLibrary() async throws {
        let f = try await filled()
        f.library.open(f.app.documents[1].id)
        f.library.confirm(.deleteDocuments([f.app.documents[1]]))
        #expect(f.app.reader == nil)
        #expect(f.library.rows.count == 2)
    }

    @Test func progressShowsPagesOnlyWhenTheLengthIsKnown() {
        let pdf = Document(name: "a.pdf", kind: .pdf), slides = Document(name: "a.pptx", kind: .pptx)
        func row(_ document: Document, _ pages: Int?, _ page: Int?) -> LibraryRow {
            LibraryRow(document: document, projectName: "", facts: FileFacts(pageCount: pages), page: page, lastOpened: nil)
        }
        #expect(row(pdf, 10, nil).progressLabel == "")
        #expect(row(pdf, 10, 4).progressLabel == "4 of 10")
        #expect(row(pdf, 10, 40).progress == 1)
        #expect(row(slides, nil, 3).progressLabel == "Slide 3")
        #expect(row(slides, nil, 3).progress > row(pdf, 10, nil).progress)
    }

    @Test func theSessionIsRestoredOnceAfterANormalQuit() async throws {
        let f = try await filled()
        let project = f.app.addProject(name: "P")
        f.library.scope = .project(project.id)
        f.library.open(f.app.documents[2].id)
        f.library.noteOpened(f.app.documents[2].id)
        f.library.saveSession()
        await f.app.flush()

        func relaunch() async -> LibraryModel {
            let library = LibraryModel(app: AppModel(services: f.app.services), defaults: f.defaults)
            await library.start()
            return library
        }
        let second = await relaunch()
        #expect(second.scope == .project(project.id))
        #expect(second.app.reader?.document.id == f.app.documents[2].id)
        #expect(second.recentDocuments.first?.id == f.app.documents[2].id)
        // The second launch did not quit normally.
        let third = await relaunch()
        #expect(third.app.reader == nil)
        #expect(third.scope == .project(project.id))
    }

    @Test func theRailTabCarriesOver() async throws {
        let f = try await filled()
        f.library.open(f.app.documents[0].id)
        f.app.reader?.railTab = .tutor
        f.library.open(f.app.documents[1].id)
        #expect(f.app.reader?.railTab == .tutor)
        f.app.closeReader()
        f.library.open(f.app.documents[0].id)
        #expect(f.app.reader?.railTab == .tutor)
    }

    @Test func theLookIsKnownBeforeTheLibraryLoads() async throws {
        let f = try await filled()
        f.app.updateSettings { $0.appearance = .dark }
        f.library.rememberAppearance()
        let next = LibraryModel(app: AppModel(services: f.app.services), defaults: f.defaults)
        #expect(next.appearance == .dark)
    }

    @Test func dialogsWaitForEachOther() async throws {
        let f = try await filled()
        f.library.present(.deleteDocuments([f.app.documents[0]]))
        f.library.present(.newProject(moving: []))
        guard case .deleteDocuments = f.library.dialog else { Issue.record("wrong dialog"); return }
        f.library.dismissDialog()
        #expect(f.library.dialog == nil)
        while f.library.dialog == nil { try await Task.sleep(for: .milliseconds(20)) }
        guard case .newProject = f.library.dialog else { Issue.record("wrong dialog"); return }
    }

    @Test func previewCopiesAreSafelyNamed() throws {
        let stored = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("<p>é</p>".utf8).write(to: stored)
        let article = Document(name: "../a/b: c", kind: .web)
        let copy = try LibraryModel.previewCopy(of: article, at: stored)
        #expect(copy.lastPathComponent == "Document..-a-b- c.html")
        #expect(copy.deletingLastPathComponent().lastPathComponent == article.id)
        #expect(try String(contentsOf: copy, encoding: .utf8).contains("utf-8"))
        #expect(DocumentNaming.fileName(for: Document(name: String(repeating: "é", count: 400) + ".pdf", kind: .pdf)).utf8.count < 210)
        try FileManager.default.removeItem(at: copy.deletingLastPathComponent())
        try FileManager.default.removeItem(at: stored)
    }

    @Test func damagedRecordsAreExplained() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.damagedRecords = ["documents-doc-1-AAAA.json", "documents-doc-2-BBBB.json", "chats-document-x-CCCC.json", "settings-DDDD.json"]
        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        let dialog = try #require(f.library.dialog)
        #expect(dialog.message.contains("the details of 2 documents, 1 chat, and some settings"))
    }

    @Test func twoThousandDocumentsRefreshQuickly() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.documents = (0..<2000).map { Document(name: "Paper \($0 * 7919 % 2000) on something.pdf", kind: .pdf) }
        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        await f.library.factsLoaded()
        f.library.sortOrder = [KeyPathComparator(\.name, comparator: .localizedStandard)]
        let clock = ContinuousClock()
        let sort = clock.measure { f.library.refreshRows() }
        f.library.query = "paper 19"
        let search = clock.measure { f.library.refreshRows() }
        print("2000 documents: sort \(sort), search \(search)")
        #expect(f.library.rows.count > 100)
        #expect(sort < .milliseconds(500))
    }

    /// The shelf holds what was begun and not finished, wherever the table is sorted or searched.
    @Test func theShelfHoldsUnfinishedDocuments() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.projects = [Project(id: "p", name: "P")]
        snapshot.documents = ["new", "begun", "done", "slides", "talk"].enumerated().map { Document(id: $1, name: $1, kind: ["slides", "talk"].contains($1) ? .pptx : .pdf, projectID: $1 == "begun" ? "p" : nil, addedAt: .now.addingTimeInterval(Double(-$0) * 100)) }
        snapshot.readingPositions = ["begun": 3, "done": 10, "slides": 2, "talk": 3]
        let store = InMemoryStore(snapshot)
        for document in snapshot.documents where document.kind == .pdf {
            let url = store.fileURL(for: document)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: TestPDF.numbered(10), to: url)
        }
        let talk = store.fileURL(for: snapshot.documents[4])
        try FileManager.default.createDirectory(at: talk.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: TestDeck.make((1...3).map { .init(title: "\($0)", paragraphs: []) }), to: talk)
        let f = try LibraryFixture(store: store)
        await f.library.start()
        #expect(await eventually { f.library.unfinished.count == 2 })
        #expect(f.library.unfinished.map(\.id) == ["begun", "slides"] && f.library.showsShelf)
        f.library.noteOpened("slides")
        #expect(f.library.unfinished.map(\.id) == ["slides", "begun"], "the last one opened comes first")
        f.library.query = "new"
        f.library.refreshRows()
        #expect(!f.library.showsShelf, "not while searching")
        f.library.query = ""
        f.library.scope = .project("p")
        f.library.refreshRows()
        #expect(!f.library.showsShelf)
    }

    @Test func coversComeFromTheFirstPage() async throws {
        let document = Document(id: "c", name: "a.pdf", kind: .pdf), url = try TestPDF.numbered(2)
        let cover = try #require(await CoverStore.shared.cover(of: document, at: url))
        #expect(cover.width == 260 && cover.height > 260)
        let second = try #require(await CoverStore.shared.cover(of: document, at: url, page: 2))
        #expect(second !== cover)
        #expect(await CoverStore.shared.cover(of: document, at: url, page: 1) === cover)
        #expect(await CoverStore.shared.cover(of: document, at: url, page: 3) == nil)
        let broken = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString + ".pdf")
        try Data("not a pdf".utf8).write(to: broken)
        defer { try? FileManager.default.removeItem(at: broken) }
        #expect(await CoverStore.shared.cover(of: document, at: broken) == nil)
    }

    @Test(arguments: [("a.pdf", DocumentKind.pdf, "a"), ("v1.2 draft.PDF", .pdf, "v1.2 draft"), ("On .net", .web, "On .net"), ("archive.tar", .text, "archive.tar"), (".md", .markdown, ".md")])
    func shortNames(name: String, kind: DocumentKind, short: String) {
        #expect(Document(name: name, kind: kind).shortName == short)
    }
}
