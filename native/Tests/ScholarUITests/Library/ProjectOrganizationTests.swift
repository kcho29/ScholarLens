import Foundation
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor struct ProjectOrganizationTests {
    private func sampleLibrary() async throws -> LibraryFixture {
        var snapshot = LibrarySnapshot()
        let base = Date.now
        snapshot.projects = [
            Project(id: "p1", name: "Sequence models", createdAt: base),
            Project(id: "p2", name: "Reading group", createdAt: base.addingTimeInterval(-60), folderPath: "/tmp/Reading group"),
        ]
        snapshot.documents = [
            Document(id: "d1", name: "Attention.pdf", kind: .pdf, projectID: "p1", addedAt: base),
            Document(id: "d2", name: "BERT.pdf", kind: .pdf, projectID: "p1", addedAt: base.addingTimeInterval(-10)),
            Document(id: "d3", name: "ResNet.pdf", kind: .pdf, projectID: "p2", addedAt: base.addingTimeInterval(-20), sourceName: "ResNet.pdf"),
            Document(id: "d4", name: "Unfiled Paper.pdf", kind: .pdf, projectID: nil, addedAt: base.addingTimeInterval(-30)),
            Document(id: "d5", name: "Notes.md", kind: .markdown, projectID: nil, addedAt: base.addingTimeInterval(-40)),
        ]
        snapshot.readingPositions = ["d1": 4, "d2": 16]
        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        f.library.setFacts(FileFacts(bytes: 2000, pageCount: 15, countedPages: true), for: "d1")
        f.library.setFacts(FileFacts(bytes: 1500, pageCount: 16, countedPages: true), for: "d2")
        f.library.refreshRows()
        return f
    }

    @Test func newProjectCanPullExistingLibraryDocumentsAtCreation() async throws {
        let f = try await sampleLibrary()
        f.library.present(.newProject(moving: []))
        f.library.draftName = "Thesis"
        f.library.draftSelection = ["d4", "d5"]
        f.library.confirm(.newProject(moving: []))

        let created = try #require(f.app.projects.first { $0.name == "Thesis" })
        #expect(f.library.scope == .project(created.id))
        #expect(Set(f.library.rows.map(\.id)) == ["d4", "d5"])
        #expect(f.library.draftSelection.isEmpty)
    }

    @Test func addToProjectListsUnfiledFirstAndMovesCheckedDocuments() async throws {
        let f = try await sampleLibrary()
        let p1 = try #require(f.library.project("p1"))
        let outside = f.library.documentsOutside(p1.id)
        #expect(outside.map(\.id) == ["d4", "d5", "d3"])

        f.library.present(.addToProject(p1))
        f.library.draftSelection = ["d4", "d3"]
        f.library.confirm(.addToProject(p1))

        #expect(f.library.document("d4")?.projectID == "p1")
        #expect(f.library.document("d3")?.projectID == "p1")
        #expect(f.library.document("d3")?.sourceName == nil)
        #expect(f.library.notice?.contains("Sequence models") == true)
        #expect(f.library.undoMove != nil)

        f.library.undoLastMove()
        #expect(f.library.document("d4")?.projectID == nil)
        #expect(f.library.document("d3")?.projectID == "p2")
        #expect(f.library.document("d3")?.sourceName == "ResNet.pdf")
        #expect(f.library.undoMove == nil)
    }

    @Test func unlinkFolderKeepsProjectAndDocumentsIntact() async throws {
        let f = try await sampleLibrary()
        let p2 = try #require(f.library.project("p2"))
        f.library.unlinkFolder(of: p2)

        #expect(f.library.project("p2")?.folderPath == nil)
        #expect(f.library.document("d3")?.projectID == "p2")
        #expect(f.library.document("d3")?.sourceName == nil)
        #expect(f.library.notice?.contains("unlinked") == true)
    }

    @Test func projectSectionsGroupAllDocumentsWithUnfiledLast() async throws {
        let f = try await sampleLibrary()
        f.library.scope = .all
        f.library.groupByProject = true
        #expect(f.library.showsProjectSections)

        let sections = f.library.projectSections
        #expect(sections.map(\.title) == ["Sequence models", "Reading group", "Unfiled"])
        #expect(Set(sections[0].rows.map(\.id)) == ["d1", "d2"])
        #expect(sections[1].rows.map(\.id) == ["d3"])
        #expect(Set(sections[2].rows.map(\.id)) == ["d4", "d5"])
    }

    @Test func projectSummaryCountsReadAndInProgressAccurately() async throws {
        let f = try await sampleLibrary()
        let p1 = try #require(f.library.project("p1"))
        f.library.scope = .project(p1.id)
        let summary = f.library.summary(for: p1)
        #expect(summary.total == 2)
        #expect(summary.read == 1)
        #expect(summary.inProgress == 1)
        #expect(summary.fraction == 0.5)
        #expect(summary.label == "2 documents · 1 read · 1 in progress")
    }

    // MARK: Undo

    @Test func uncheckingEverythingInTheNewProjectSheetMovesNothing() async throws {
        let f = try await sampleLibrary()
        f.library.present(.newProject(moving: ["d3"]))
        #expect(f.library.draftSelection == ["d3"])
        f.library.draftName = "Empty"
        f.library.draftSelection = []
        f.library.confirm(.newProject(moving: ["d3"]))
        #expect(f.app.projects.contains { $0.name == "Empty" })
        #expect(f.library.document("d3")?.projectID == "p2" && f.library.document("d3")?.sourceName == "ResNet.pdf")
        #expect(f.library.undoMove == nil)
    }

    @Test func theNewProjectSheetCanBeUndone() async throws {
        let f = try await sampleLibrary()
        f.library.present(.newProject(moving: ["d1", "d4"]))
        f.library.draftName = "Thesis"
        f.library.confirm(.newProject(moving: ["d1", "d4"]))
        #expect(f.library.notice == "Moved 2 documents to “Thesis”")
        // What a rescan has to say waits, so that Undo stays within reach.
        f.library.showNotice("Added 3")
        #expect(f.library.undoMove != nil)
        f.library.undoLastMove()
        #expect(f.library.document("d1")?.projectID == "p1" && f.library.document("d4")?.projectID == nil)
        #expect(f.library.notice == "Added 3")
    }

    @Test func aMoveFromAllDocumentsKeepsTheSelectionAndCanBeUndone() async throws {
        let f = try await sampleLibrary()
        let manager = UndoManager()
        manager.groupsByEvent = false
        f.library.undoManager = { manager }
        f.library.selection = ["d3", "d4"]
        manager.beginUndoGrouping()
        f.library.move(["d3", "d4"], to: "p1", announce: true)
        manager.endUndoGrouping()
        #expect(f.library.selection == ["d3", "d4"] && f.library.undoMove != nil)
        #expect(manager.undoActionName == "Move")

        manager.undo()
        #expect(f.library.document("d3")?.projectID == "p2" && f.library.document("d3")?.sourceName == "ResNet.pdf")
        #expect(f.library.document("d4")?.projectID == nil)
        #expect(f.library.notice == nil)
        manager.redo()
        #expect(f.library.document("d3")?.projectID == "p1" && f.library.document("d4")?.projectID == "p1")
        // The button leaves nothing behind in the menu.
        f.library.undoLastMove()
        #expect(f.library.document("d4")?.projectID == nil)
        #expect(!manager.canUndo)
    }

    @Test func undoLeavesLaterChangesAlone() async throws {
        let f = try await sampleLibrary()
        f.library.move(["d3", "d4"], to: "p1", announce: true)
        f.library.move(["d4"], to: "p2")
        var p2 = try #require(f.library.project("p2"))
        p2.folderPath = "/tmp/Another"
        f.app.update(p2)
        f.library.undoLastMove()
        #expect(f.library.document("d4")?.projectID == "p2")
        #expect(f.library.document("d3")?.projectID == "p2" && f.library.document("d3")?.sourceName == nil, "its file was in the other folder")
    }

    @Test func unlinkingCanBeUndone() async throws {
        let f = try await sampleLibrary()
        f.library.unlinkFolder(of: try #require(f.library.project("p2")))
        f.library.undoLastMove()
        #expect(f.library.project("p2")?.folderPath == "/tmp/Reading group")
        #expect(f.library.document("d3")?.sourceName == "ResNet.pdf")
    }

    // MARK: Covers

    /// By date they are d1 to d5. In groups, p1 has d1, d3 and d5, p2 has d2, and d4 is unfiled.
    private func grouped() async throws -> LibraryFixture {
        let f = try await sampleLibrary()
        f.library.move(["d3", "d5"], to: "p1")
        f.library.move(["d2"], to: "p2")
        f.library.groupByProject = true
        f.library.layout = .covers
        #expect(f.library.visibleRows.map(\.id) == ["d1", "d3", "d5", "d2", "d4"])
        return f
    }

    @Test func shiftClickTakesWhatLiesBetweenOnScreen() async throws {
        let f = try await grouped()
        f.library.click("d1")
        f.library.click("d3", extending: true)
        #expect(f.library.selection == ["d1", "d3"], "not d2, which lies between them by date")
        f.library.click("d2", extending: true)
        #expect(f.library.selection == ["d1", "d3", "d5", "d2"])
        f.library.click("d3", adding: true)
        #expect(f.library.selection == ["d1", "d5", "d2"])
        #expect(f.library.selectedDocuments.map(\.id) == ["d1", "d5", "d2"])
        f.library.groupByProject = false
        f.library.click("d1")
        f.library.click("d3", extending: true)
        #expect(f.library.selection == ["d1", "d2", "d3"])
    }

    @Test func arrowKeysFollowTheGroups() async throws {
        let f = try await grouped()
        func press(_ direction: MoveCommandDirection) -> Set<String> {
            f.library.moveSelection(direction, columns: 2)
            return f.library.selection
        }
        // d1 d3 / d5, then d2, then d4.
        #expect(press(.down) == ["d1"])
        #expect(press(.right) == ["d3"])
        #expect(press(.down) == ["d5"])
        #expect(press(.down) == ["d2"])
        #expect(press(.up) == ["d5"])
        #expect(press(.right) == ["d2"])
        #expect(press(.down) == ["d4"])
        #expect(press(.down) == ["d4"] && press(.right) == ["d4"])
        #expect(press(.left) == ["d2"])
        #expect(press(.up) == ["d5"] && press(.up) == ["d1"] && press(.up) == ["d1"] && press(.left) == ["d1"])
    }

    @Test(arguments: [
        // A wide header shows everything. Then the project becomes its symbol, and the title keeps its least width.
        (600.0, 180.0, 121.0), (280, 151, 121), (260, 180, 26), (180, 146, 26),
    ]) func theTitleOutlastsTheProjectPill(width: Double, title: Double, project: Double) {
        let shown = TitleAndProject.widths(title: 180, project: 121, symbol: 26, in: width)
        #expect(shown.title == title && shown.project == project)
    }
}
