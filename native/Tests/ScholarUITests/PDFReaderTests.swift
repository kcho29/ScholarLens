import AppKit
import PDFKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

extension WholeWindow { @MainActor @Suite(.serialized) struct PDFReaderTests {
    /// A reader in an offscreen window, opened and ready unless the file prevents it.
    struct Fixture {
        let model: AppModel
        let session: ReaderSession
        let reader: PDFReaderController
        let window: NSWindow
    }

    private func open(_ url: URL, page: Int = 1, layout: PageLayout = .paired, size: CGSize = CGSize(width: 900, height: 700)) async throws -> Fixture {
        
        let model = AppModel(services: .stub())
        await model.load()
        let document = Document(name: "paper.pdf", kind: .pdf)
        #expect(await model.addDocument(document, data: Data()))
        let session = ReaderSession(document: document, fileURL: url, page: page)
        let reader = PDFReaderController(session: session, model: model, preferences: .none)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        reader.setLayout(layout)
        reader.pdfView.frame = CGRect(origin: .zero, size: size)
        window.contentView?.addSubview(reader.pdfView)
        await reader.open()
        return Fixture(model: model, session: session, reader: reader, window: window)
    }

    private func visiblePages(_ reader: PDFReaderController) -> [Int] {
        reader.pdfView.visiblePages.compactMap { reader.pdfView.document?.index(for: $0) }.map { $0 + 1 }
    }

    // MARK: Pages

    @Test func opensWithOneUncroppedPage() async throws {
        let session = ReaderSession(document: Document(name: "a.pdf", kind: .pdf), fileURL: try TestPDF.numbered(3), page: 1)
        let reader = PDFReaderController(session: session, model: AppModel(services: .stub()), preferences: .none)
        #expect(reader.layout == .single)
        #expect(reader.crop == 0)
    }

    @Test func cropAndLayoutAreRemembered() throws {
        // A path keeps the file out of the user's own preferences.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "preferences").path
        func reader() throws -> PDFReaderController {
            let session = ReaderSession(document: Document(name: "a.pdf", kind: .pdf), fileURL: try TestPDF.numbered(3), page: 1)
            return PDFReaderController(session: session, model: AppModel(services: .stub()), preferences: ReaderPreferences(defaults: UserDefaults(suiteName: path)))
        }
        let first = try reader()
        first.setCrop(8)
        first.setLayout(.book)
        let second = try reader()
        #expect(second.crop == 8 && second.layout == .book)
    }

    @Test func theReaderDrawsAndMakesAnnotations() async throws {
        let f = try await open(TestPDF.numbered(4))
        let annotations = try #require(f.reader.annotations)
        try await wait { annotations.overlays[0] != nil }
        #expect(annotations.overlays[0] != nil)
        let match = try #require(f.reader.pdfView.document?.page(at: 0)?.selection(for: NSRange(location: 0, length: 4)))
        f.reader.pdfView.setCurrentSelection(match, animate: false)
        annotations.perform(.highlight(.blue))
        let saved = try #require(f.model.annotations(for: f.session.document.id).first)
        #expect(saved.color == .blue && saved.page == 1 && saved.text == match.string)
        f.reader.close()
        #expect(f.reader.annotations == nil && annotations.overlays.isEmpty)
    }

    @Test func turnsBySpread() async throws {
        let f = try await open(TestPDF.numbered(6))
        #expect(f.session.pageCount == 6)
        #expect(visiblePages(f.reader) == [1, 2])
        f.reader.nextPage()
        #expect(f.session.currentPage == 3)
        #expect(visiblePages(f.reader) == [3, 4])
        f.reader.setLayout(.book)
        #expect(f.session.currentPage == 3)
        #expect(visiblePages(f.reader) == [2, 3])
        f.reader.nextPage()
        f.reader.nextPage()
        #expect(visiblePages(f.reader) == [6])
        #expect(!f.reader.canGoForward)
        f.reader.nextPage()
        #expect(f.session.currentPage == 6)
        f.reader.go(to: 1)
        #expect(visiblePages(f.reader) == [1])
        f.reader.setLayout(.single)
        f.reader.nextPage()
        #expect(visiblePages(f.reader) == [2])
    }

    @Test func navigationKeepsTheRequestedPageOfASpread() async throws {
        let f = try await open(TestPDF.numbered(6))
        f.reader.go(to: 4)
        #expect(f.session.currentPage == 4)
        #expect(visiblePages(f.reader) == [3, 4])
        f.reader.go(to: 400)
        #expect(f.session.currentPage == 6)
        f.reader.go(to: -2)
        #expect(f.session.currentPage == 1)
        f.reader.go(toTyped: "3–4")
        #expect(f.session.currentPage == 3)
        f.reader.go(toTyped: "99999999999999999999")
        f.reader.go(toTyped: "nope")
        #expect(f.session.currentPage == 3)
    }

    @Test func pdfKitsOwnNavigationUpdatesTheSession() async throws {
        let f = try await open(TestPDF.numbered(6))
        f.reader.pdfView.goToNextPage(nil)
        try await wait { f.session.currentPage == 3 }
        #expect(f.session.currentPage == 3)
    }

    @Test func restoresAndSavesThePosition() async throws {
        let f = try await open(TestPDF.numbered(6), page: 4)
        #expect(f.session.currentPage == 4)
        #expect(visiblePages(f.reader) == [3, 4])
        // Opening and laying out write nothing.
        f.reader.setLayout(.book)
        f.reader.setCrop(5)
        f.reader.setZoom(.fitPage)
        f.reader.setLayout(.single)
        #expect(f.session.currentPage == 4)
        #expect(f.model.readingPositions.isEmpty)
        f.model.setReadingPosition(9, for: "another")
        for page in [1, 2, 3, 5] { f.reader.go(to: page) }
        // Coalesced: the first of a burst is written, the last follows.
        #expect(f.model.readingPositions[f.session.document.id] == 1)
        f.reader.close()
        #expect(f.model.readingPositions == [f.session.document.id: 5, "another": 9])
    }

    @Test func positionBeyondTheEndIsClamped() async throws {
        let f = try await open(TestPDF.numbered(2), page: 50)
        #expect(f.session.currentPage == 2)
    }

    @Test func deletingTheOpenDocumentDoesNotBringItsPositionBack() async throws {
        let f = try await open(TestPDF.numbered(6))
        f.reader.go(to: 5)
        f.model.deleteDocument(f.session.document.id)
        f.reader.close()
        #expect(f.model.readingPositions.isEmpty)
    }

    // MARK: Zoom and crop

    @Test func zooms() async throws {
        let f = try await open(TestPDF.numbered(4), size: CGSize(width: 652, height: 500))
        f.reader.setLayout(.single)
        #expect(abs(f.reader.scale - 1) < 0.03)
        f.reader.setZoom(.fitPage)
        #expect(abs(f.reader.scale - 500.0 / 832) < 0.01)
        f.reader.setZoom(.scale(1))
        f.reader.zoomIn()
        #expect(abs(f.reader.scale - 1.2) < 0.001)
        f.reader.zoomOut()
        f.reader.zoomOut()
        #expect(abs(f.reader.scale - 0.8) < 0.001)
        f.reader.setZoom(.fitWidth)
        let narrow = f.reader.scale
        f.reader.pdfView.setFrameSize(CGSize(width: 1304, height: 500))
        #expect(abs(f.reader.scale - narrow * 2) < 0.05)
        // What a pinch does.
        f.reader.pdfView.scaleFactor = 1.7
        #expect(f.reader.zoom == .scale(1.7))
        #expect(f.reader.scale == 1.7)
    }

    @Test func fitPageShowsTheWholeSpread() async throws {
        let f = try await open(TestPDF.numbered(4))
        f.reader.setZoom(.fitPage)
        let content = try #require(f.reader.pdfView.documentView)
        #expect(content.frame.width * f.reader.scale <= 901)
        #expect(content.frame.height * f.reader.scale <= 701)
    }

    @Test func cropLeavesAnnotationCoordinatesAlone() async throws {
        let f = try await open(TestPDF.numbered(4))
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let before = PageGeometry(page: page)
        let uncropped = f.reader.scale
        f.reader.setCrop(10)
        #expect(PageGeometry(page: page) == before)
        #expect(f.reader.pdfView.displayBox == .trimBox)
        #expect(abs(page.bounds(for: .trimBox).width - 612 * 0.9) < 0.01)
        #expect(f.reader.scale > uncropped)
        f.reader.setCrop(0)
        #expect(f.reader.pdfView.displayBox == .cropBox)
        #expect(abs(f.reader.scale - uncropped) < 0.001)
        f.reader.setCrop(99)
        #expect(f.reader.crop == 15)
    }

    // MARK: Selection

    @Test(arguments: [0, 90, 180, 270])
    func selectionRectsFollowRotationAndCropBox(rotation: Int) async throws {
        let url = try TestPDF.edit(TestPDF.make(["First line of text\nSecond line of text"])) { document in
            document.page(at: 0)?.setBounds(CGRect(x: 40, y: 200, width: 500, height: 580), for: .cropBox)
            document.page(at: 0)?.rotation = rotation
        }
        let f = try await open(url, layout: .single)
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let range = try #require(page.string.map { NSRange(location: 0, length: $0.utf16.count) })
        let selection = try #require(page.selection(for: range))
        let result = try #require(PDFReaderController.textSelection(selection, in: f.reader.pdfView.document))
        #expect(result.page == 1)
        #expect(result.rects.count == 2)
        // The first baseline is at (72, 720): 32 from the left and 60 from the top of the crop box.
        let first = try #require(result.rects.first)
        let (left, top) = (32.0 / 500 * 100, 60.0 / 580 * 100)
        switch rotation {
        case 90: #expect(abs(first.y - left) < 1 && abs(first.x + first.width - (100 - top)) < 3 && first.height > first.width)
        case 180: #expect(abs(first.x + first.width - (100 - left)) < 1 && abs(first.y - (100 - top)) < 3)
        case 270: #expect(abs(first.y + first.height - (100 - left)) < 1 && abs(first.x - top) < 3)
        default: #expect(abs(first.x - left) < 1 && abs(first.y + first.height - top) < 3)
        }
    }

    @Test func publishesAndClearsTheSelection() async throws {
        let f = try await open(TestPDF.numbered(3))
        let page = try #require(f.reader.pdfView.document?.page(at: 1))
        f.reader.pdfView.setCurrentSelection(page.selection(for: NSRange(location: 0, length: 4)), animate: false)
        try await wait { f.session.selection != nil }
        #expect(f.session.selection?.text == "This")
        #expect(f.session.selection?.page == 2)
        f.reader.pdfView.clearSelection()
        try await wait { f.session.selection == nil }
    }

    @Test func selectionAcrossPagesStartsOnTheFirst() async throws {
        let f = try await open(TestPDF.numbered(3))
        let all = try #require(f.reader.pdfView.document?.selectionForEntireDocument)
        let result = try #require(PDFReaderController.textSelection(all, in: f.reader.pdfView.document))
        #expect(result.page == 1)
        #expect(result.rects.count == 1)
        #expect(result.text.contains("page 3"))
    }

    @Test func textBeforeTheSelectionTellsRepeatedWordsApart() async throws {
        let f = try await open(TestPDF.make([String(repeating: "word ", count: 14) + "\nthe cat saw\nthe dog and the bird"]))
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let last = try #require(page.string.map { ($0 as NSString).range(of: "the", options: .backwards) })
        let selection = try #require(page.selection(for: last))
        let before = try #require(PDFReaderController.textSelection(selection, in: f.reader.pdfView.document)?.before)
        #expect(before.hasSuffix("the cat saw\nthe dog and "))
        #expect(before.utf16.count == min(100, last.location))
    }

    @Test func zoomCarriesOverUntilTheReaderIsLeft() async throws {
        PDFReaderController.sharedZoom = .fitWidth
        let first = try await open(TestPDF.numbered(2))
        first.model.open(first.session.document)
        first.reader.setZoom(.scale(1.6))
        first.reader.close()
        let second = try await open(TestPDF.numbered(2))
        #expect(second.reader.scale == 1.6)
        second.reader.close()
        #expect(PDFReaderController.sharedZoom == .fitWidth)
    }

    // MARK: Find

    @Test func findsAcrossTheDocumentAndWraps() async throws {
        let f = try await open(TestPDF.numbered(20))
        f.reader.find.query = "page 1"
        await f.reader.find.finished()
        // 1 and 10 to 19.
        #expect(f.reader.find.matches.map(\.page) == [1] + Array(10...19))
        #expect(f.reader.find.status == "1 of 11")
        f.reader.find.previous()
        #expect(f.session.currentPage == 19)
        #expect(f.reader.find.status == "11 of 11")
        f.reader.find.next()
        #expect(f.session.currentPage == 1)
        #expect(f.reader.pdfView.highlightedSelections?.compactMap(\.string) == ["page 1"])
        f.reader.go(to: 11)
        // Pages 11 and 12 match; neither is the current match.
        #expect(f.reader.pdfView.highlightedSelections?.map { $0.pages.count } == [2])
        f.reader.find.query = "zebra"
        await f.reader.find.finished()
        #expect(f.reader.find.status == "No matches")
        #expect(f.reader.pdfView.highlightedSelections == nil)
        f.reader.find.close()
        #expect(f.reader.find.query.isEmpty)
    }

    /// The text given to the assistant stops at the references; find must not.
    @Test func findsTextInTheReferences() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        f.reader.find.query = "adler"
        await f.reader.find.finished()
        #expect(f.reader.find.matches.map(\.page) == [3])
    }

    @Test func aNewQueryReplacesARunningSearch() async throws {
        let f = try await open(TestPDF.numbered(60))
        for query in ["p", "pa", "pag", "page 6"] { f.reader.find.query = query }
        await f.reader.find.finished()
        #expect(f.reader.find.matches.map(\.page) == [6, 60])
    }

    // MARK: Peek

    @Test func namedDestinationsResolve() async throws {
        let f = try await open(TestPDF.withOutline())
        try click(CGPoint(x: 150, y: 610), page: 0, onLink: true, in: f)
        try await wait { f.reader.lastPeek != nil }
        #expect(f.reader.lastPeek?.page == 4)
        #expect(f.session.currentPage == 1)
    }

    private func click(_ text: String, page index: Int, onLink: Bool = false, in f: Fixture) throws {
        let page = try #require(f.reader.pdfView.document?.page(at: index))
        let range = try #require(page.string.map { ($0 as NSString).range(of: text) })
        let bounds = try #require(page.selection(for: range)).bounds(for: page)
        try click(CGPoint(x: bounds.midX, y: bounds.midY), page: index, onLink: onLink, in: f)
    }

    /// On text PDFView runs its own event loop inside mouseDown, which ends the test process,
    /// so those clicks are handed on where the view would.
    private func click(_ place: CGPoint, page index: Int, onLink: Bool = false, in f: Fixture) throws {
        let view = f.reader.pdfView
        let page = try #require(view.document?.page(at: index))
        guard onLink else { return f.reader.peekCitation(at: place, on: page) }
        let point = view.convert(view.convert(place, from: page), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: f.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
        }
    }

    @Test func clickingACitationShowsItsEntry() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        try click("[2]", page: 0, in: f)
        try await wait { f.reader.lastPeek != nil }
        #expect(f.reader.lastPeek?.entries.map(\.text) == ["B. Baker. A history of the book. Press, 2001."])
        #expect(f.session.currentPage == 1)
    }

    @Test func clickingInsideAGroupPicksThatNumber() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let group = try #require(page.string.map { ($0 as NSString).range(of: "[1, 3]") })
        let bounds = try #require(page.selection(for: NSRange(location: group.location + 4, length: 1))).bounds(for: page)
        let hit = PDFReaderController.citation(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page)
        #expect(hit?.1 == [3])
    }

    @Test func unsureClicksDoNothing() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        for (text, page) in [("∈ [1, 3]", 0), ("a[2]", 0), ("history", 0), ("[9]", 1)] { try click(text, page: page, in: f) }
        f.reader.go(to: 3)
        try click("[2]", page: 2, in: f)
        try await Task.sleep(for: .milliseconds(300))
        #expect(f.reader.lastPeek == nil)
    }

    @Test func internalLinksPeekInsteadOfJumping() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        // Added here because PDFKit drops the target page when it writes such links to a file.
        let document = try #require(f.reader.pdfView.document)
        let page = try #require(document.page(at: 0))
        for (text, target) in [("details", 1), ("[2]", 2)] {
            let range = try #require(page.string.map { ($0 as NSString).range(of: text) })
            let bounds = try #require(page.selection(for: range)).bounds(for: page)
            let link = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
            link.action = PDFActionGoTo(destination: PDFDestination(page: try #require(document.page(at: target)), at: CGPoint(x: 0, y: 740)))
            page.addAnnotation(link)
        }
        try click("details", page: 0, onLink: true, in: f)
        try await wait { f.reader.lastPeek != nil }
        #expect(f.reader.lastPeek?.title == "Page 2")
        #expect(f.reader.lastPeek?.image != nil)
        #expect(f.session.currentPage == 1)
        try click("[2]", page: 0, onLink: true, in: f)
        try await wait { f.reader.lastPeek?.entries.isEmpty == false }
        #expect(f.reader.lastPeek?.entries.map(\.number) == [2])
        #expect(f.session.currentPage == 1)
    }

    @Test func onlyWebAndMailLinksOpen() {
        for (link, allowed) in [("https://a.org", true), ("mailto:a@b.c", true), ("file:///etc/passwd", false), ("ssh://host", false)] {
            #expect(URL(string: link).map(LinkOpener.allows) == allowed)
        }
    }

    @Test func snippetStaysInsideThePage() {
        let size = CGSize(width: 1000, height: 1300)
        for y in [-10.0, 0, 50, 99, 140] {
            #expect(CGRect(origin: .zero, size: size).contains(PDFReaderController.snippet(around: CGPoint(x: 0, y: y), in: size)))
        }
    }

    // MARK: Files that will not open

    @Test func asksForAPassword() async throws {
        let url = try TestPDF.edit(TestPDF.numbered(4), options: [.userPasswordOption: "open sesame", .ownerPasswordOption: "owner"]) { _ in }
        let f = try await open(url, page: 3)
        #expect(f.reader.phase == .locked(wrongPassword: false))
        f.reader.unlock("wrong")
        #expect(f.reader.phase == .locked(wrongPassword: true))
        #expect(f.session.pageCount == 0)
        f.reader.unlock("open sesame")
        #expect(f.reader.phase == .ready)
        #expect(f.session.currentPage == 3)
        try await wait { f.session.text?.pages.count == 4 }
        #expect(f.session.text?.pages.last?.text.contains("page 4") == true)
        #expect(f.session.loading == .ready)
        f.reader.find.query = "page 2"
        await f.reader.find.finished()
        #expect(f.reader.find.matches.count == 1)
    }

    @Test func explainsFilesItCannotOpen() async throws {
        let empty = TestPDF.url(), junk = TestPDF.url(), cut = TestPDF.url()
        try Data().write(to: empty)
        try Data("this is not a pdf".utf8).write(to: junk)
        try Data(contentsOf: TestPDF.numbered(3)).prefix(40).write(to: cut)
        for (url, error) in [(TestPDF.url(), PDFOpenError.missing), (empty, .empty), (junk, .damaged), (cut, .damaged)] {
            let f = try await open(url)
            #expect(f.reader.phase == .failed(error))
            f.reader.nextPage()
            // Full screen can still be left, but there is no page to turn.
            #expect(!f.reader.perform(.nextPage))
        }
    }

    // MARK: Session

    @Test func navigationBeforeOpeningIsKept() async throws {
        let model = AppModel(services: .stub())
        let session = ReaderSession(document: Document(name: "a.pdf", kind: .pdf), fileURL: try TestPDF.numbered(9), page: 2)
        let reader = PDFReaderController(session: session, model: model, preferences: .none)
        reader.go(to: 7)
        await reader.open()
        #expect(session.currentPage == 7)
    }

    /// Through the real view: it opens, stays open, and follows the file when it is replaced.
    @Test func theViewOpensAndFollowsAReplacedFile() async throws {
        let model = AppModel(services: .stub())
        await model.load()
        let document = Document(name: "a.pdf", kind: .pdf)
        try await model.importDocument(document, data: Data(contentsOf: TestPDF.numbered(5)))
        model.setReadingPosition(3, for: document.id)
        model.open(document)

        struct Host: View {
            let model: AppModel
            var body: some View { if let session = model.reader { ReaderView(session: session).id(session.document.id).environment(model) } }
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.layoutIfNeeded()
        try await wait { model.reader?.thumbnail != nil }
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.reader?.thumbnail != nil)
        #expect(model.reader?.pageCount == 5 && model.reader?.currentPage == 3)

        try await model.replaceContents(of: document, with: Data(contentsOf: TestPDF.numbered(2)))
        window.layoutIfNeeded()
        try await wait { model.reader?.pageCount == 2 }
        #expect(model.reader?.currentPage == 2)
        window.contentView = nil
        window.close()
    }

    /// A closed document must give its memory back.
    @Test func closingReleasesTheDocument() async throws {
        weak var reader: PDFReaderController?
        weak var document: PDFDocument?
        do {
            let f = try await open(TestPDF.numbered(20))
            f.reader.find.query = "page"
            await f.reader.find.finished()
            f.reader.pdfView.setCurrentSelection(f.reader.pdfView.document?.selectionForEntireDocument, animate: false)
            f.reader.publishSelection()
            reader = f.reader
            document = f.reader.pdfView.document
            f.reader.close()
            f.reader.pdfView.removeFromSuperview()
            f.window.close()
        }
        try await wait("The reader is still in memory") { reader == nil }
        // PDFKit's own work in the background can hold it for a while on a busy Mac.
        for _ in 0..<600 where document != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(document == nil, "The document is still in memory")
    }

    @Test func picturesTheCurrentPage() async throws {
        let f = try await open(TestPDF.numbered(3))
        let render = try #require(f.session.renderCurrentPage)
        let data = try #require(await render())
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsHigh == 1600)
        #expect(await f.session.thumbnail?(2)?.height == 240)
        #expect(await f.session.thumbnail?(9) == nil)
        f.reader.close()
        #expect(f.session.renderCurrentPage == nil)
    }
} }
