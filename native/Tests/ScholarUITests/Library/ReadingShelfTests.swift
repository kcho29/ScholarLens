import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor struct ReadingShelfTests {
    @Test func aSlidePreviewUsesTheSavedSlideAndSkipsSpeakerNotes() throws {
        let deck = try TestDeck.make([
            .init(title: "Opening", paragraphs: ["First point"]),
            .init(title: "Experiment", paragraphs: ["Measure latency."], notes: "private presenter notes"),
        ])
        defer { try? FileManager.default.removeItem(at: deck) }
        let parser = PPTXParser()
        #expect(try parser.previewText(ofSlide: 2, in: deck) == "Experiment\nMeasure latency.")
        #expect(try parser.previewText(ofSlide: 0, in: deck) == nil)
        #expect(try parser.previewText(ofSlide: 3, in: deck) == nil)
    }

    @Test func shelfKeepsLatestReadFirstRegardlessOfSidebar() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.projects = [Project(id: "p1", name: "Sequence models")]
        let base = Date.now
        snapshot.documents = [
            Document(id: "active", name: "Attention Is All You Need.pdf", kind: .pdf, projectID: "p1", addedAt: base),
            Document(id: "second", name: "BERT.pdf", kind: .pdf, projectID: "p1", addedAt: base.addingTimeInterval(-100)),
            Document(id: "finished", name: "ResNet.pdf", kind: .pdf, addedAt: base.addingTimeInterval(-200)),
            Document(id: "unread", name: "GPT-3.pdf", kind: .pdf, addedAt: base.addingTimeInterval(-300)),
        ]
        snapshot.readingPositions = ["active": 4, "second": 7, "finished": 12]

        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        f.library.setFacts(FileFacts(bytes: 2_000, pageCount: 15, countedPages: true), for: "active")
        f.library.setFacts(FileFacts(bytes: 1_500, pageCount: 16, countedPages: true), for: "second")
        f.library.setFacts(FileFacts(bytes: 1_200, pageCount: 12, countedPages: true), for: "finished")
        f.library.setFacts(FileFacts(bytes: 4_000, pageCount: 75, countedPages: true), for: "unread")
        f.library.refreshRows()

        f.library.showsSidebar = true
        #expect(f.library.shelf.map(\.id) == ["active", "second"])
        #expect(f.library.showsShelf)

        f.library.showsSidebar = false
        #expect(f.library.shelf.map(\.id) == ["active", "second"])

        f.library.noteOpened("second")
        f.library.showsSidebar = true
        #expect(f.library.shelf.map(\.id) == ["second", "active"])

        // Primary click resumes the saved page.
        f.library.open("active")
        #expect(f.app.reader?.document.id == "active")
        #expect(f.app.reader?.currentPage == 4)
    }

    @Test func shelfIncludesScrolledArticlesWithoutFakePageNumbers() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.projects = [Project(id: "p1", name: "Sequence models")]
        snapshot.documents = [
            Document(id: "web", name: "Why momentum really works", kind: .web, projectID: "p1", article: ArticleInfo(siteName: "Distill")),
            Document(id: "notes", name: "Reading notes.md", kind: .markdown),
        ]
        snapshot.readingPositions = ["web": 1]

        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        #expect(f.library.shelf.map(\.id) == ["web"])

        let positions = ArticlePositions(defaults: f.defaults)
        let ids = Set(snapshot.documents.map(\.id))
        positions.save(320, for: "notes", keeping: ids)
        f.library.refreshRows()
        #expect(Set(f.library.shelf.map(\.id)) == ["web", "notes"])

        positions.save(0, for: "notes", keeping: ids)
        f.library.refreshRows()
        #expect(f.library.shelf.map(\.id) == ["web"])

        let webRow = try #require(f.library.shelf.first { $0.id == "web" })
        let display = ReadingDisplay(row: webRow, savedPage: 1)
        #expect(display.fraction == nil)
        #expect(display.tableText == nil)
        #expect(display.coverText == "Distill")
        #expect(display.shelfText == "Distill · Sequence models")
    }

    @Test func contextPrefersNearbyReaderCommentAndHonestAttribution() {
        let pdf = Document(id: "d0", name: "Attention Is All You Need.pdf", kind: .pdf)
        let annotations = [
            Annotation(kind: .highlight, page: 2, text: "Recurrent models typically factor computation."),
            Annotation(kind: .comment, page: 3, text: "An attention function maps a query.", note: "Compare with the memory networks paper."),
            Annotation(kind: .assistant(.explain), page: 4, text: "We suspect that for large values of dk, the dot products grow large."),
            Annotation(kind: .comment, page: 9, text: "Future section", note: "Should not leak ahead of saved page."),
        ]

        let atFour = ShelfContext.resolve(for: pdf, savedPage: 4, annotations: annotations)
        #expect(atFour == ShelfContext(
            text: "Compare with the memory networks paper.",
            isComment: true,
            attribution: "p. 3",
            accessibleAttribution: "page 3"
        ))

        let highlightsOnly = [annotations[0], annotations[2], annotations[3]]
        let passageAtFour = ShelfContext.resolve(for: pdf, savedPage: 4, annotations: highlightsOnly)
        #expect(passageAtFour == ShelfContext(
            text: "We suspect that for large values of dk, the dot products grow large.",
            isComment: false,
            attribution: "p. 4",
            accessibleAttribution: "page 4"
        ))

        // Far past earlier notes with nothing nearby: leave context out rather than showing stale copy.
        #expect(ShelfContext.resolve(for: pdf, savedPage: 14, annotations: [annotations[0], annotations[1]]) == nil)

        // Presentations attribute slides honestly; unpaginated articles omit fake page numbers.
        let deck = Document(id: "s0", name: "Seminar.pptx", kind: .pptx)
        let slideContext = ShelfContext.resolve(
            for: deck,
            savedPage: 5,
            annotations: [Annotation(kind: .comment, page: 4, note: " revisit complexity plot \n on board ")]
        )
        #expect(slideContext?.text == "revisit complexity plot on board")
        #expect(slideContext?.attribution == "slide 4")

        let article = Document(id: "w0", name: "Momentum", kind: .web)
        let articleContext = ShelfContext.resolve(
            for: article,
            savedPage: 1,
            annotations: [Annotation(kind: .comment, page: 1, note: "Check step-size bound.")]
        )
        #expect(articleContext?.text == "Check step-size bound.")
        #expect(articleContext?.attribution == nil)
    }

    @Test func readingDisplayLabelsPagesAndSlidesWithoutRepeatingCounts() {
        let pdf = Document(id: "p", name: "BERT.pdf", kind: .pdf)
        let deck = Document(id: "s", name: "Week 4.pptx", kind: .pptx)

        let pdfRow = LibraryRow(document: pdf, projectName: "Sequence models", facts: FileFacts(pageCount: 16), page: 7, lastOpened: nil)
        let pdfDisplay = ReadingDisplay(row: pdfRow, savedPage: 7)
        #expect(pdfDisplay.fraction == 7.0 / 16.0)
        #expect(pdfDisplay.shelfText == "Page 7 of 16 · Sequence models")
        #expect(pdfDisplay.coverText == "Page 7 of 16")
        #expect(pdfDisplay.tableText == "Page 7")

        let deckRow = LibraryRow(document: deck, projectName: "", facts: FileFacts(pageCount: 20), page: 3, lastOpened: nil)
        let deckDisplay = ReadingDisplay(row: deckRow, savedPage: 3)
        #expect(deckDisplay.coverText == "Slide 3 of 20")
        #expect(deckDisplay.tableText == "Slide 3")

        let doneRow = LibraryRow(document: pdf, projectName: "", facts: FileFacts(pageCount: 12), page: 12, lastOpened: nil)
        let doneDisplay = ReadingDisplay(row: doneRow, savedPage: 12)
        #expect(doneDisplay.fraction == 1)
        #expect(doneDisplay.coverText == "12 pages · Read")
        #expect(doneDisplay.tableText == "Read")
    }
}
