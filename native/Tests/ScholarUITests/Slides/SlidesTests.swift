import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite(.serialized) struct SlidesTests {
    struct Fixture {
        let model: AppModel
        let session: ReaderSession
        let slides: SlidesController
    }

    private func open(_ url: URL, page: Int = 1) async throws -> Fixture {
        let model = AppModel(services: .stub())
        await model.load()
        let document = Document(name: "deck.pptx", kind: .pptx)
        #expect(await model.addDocument(document, data: Data()))
        let session = ReaderSession(document: document, fileURL: url, page: page)
        let slides = SlidesController(session: session, model: model)
        await slides.open()
        return Fixture(model: model, session: session, slides: slides)
    }

    private func host(_ f: Fixture, width: CGFloat = 1000, height: CGFloat = 760, dark: Bool = false) async -> Hosted<some View> {
        let view = Hosted(SlidesContent(slides: f.slides, session: f.session).environment(f.model), width: width, height: height, dark: dark)
        await f.slides.picturesLoaded()
        await view.settle(12)
        return view
    }

    private func deck(_ count: Int) throws -> URL {
        try TestDeck.make((1...count).map { .init(title: "Slide title \($0)", paragraphs: ["Body of \($0)"]) })
    }

    private func key(_ characters: String, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0))
    }
    private static let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!), right = String(UnicodeScalar(NSRightArrowFunctionKey)!)

    // MARK: Moving between slides

    @Test func stopsAtBothEnds() async throws {
        let f = try await open(deck(3))
        #expect(f.session.pageCount == 3 && f.slides.number == 1)
        #expect(!f.slides.canGoBack && f.slides.canGoForward)
        f.slides.previousSlide()
        #expect(f.slides.number == 1)
        for _ in 0..<5 { f.slides.nextSlide() }
        #expect(f.slides.number == 3 && !f.slides.canGoForward)
        f.slides.go(to: 99)
        #expect(f.slides.number == 3)
        f.slides.go(to: -4)
        #expect(f.slides.number == 1)
        f.slides.close()
    }

    @Test func keysMoveBetweenSlidesButNotWhileTyping() async throws {
        let f = try await open(deck(3))
        let view = await host(f)
        #expect(f.slides.handle(try key(Self.right, in: view.window)))
        #expect(f.slides.number == 2)
        // Selected slide text has the focus but is not being typed in.
        let text = try #require(view.views(SlideNSTextView.self).first)
        #expect(view.window.makeFirstResponder(text))
        #expect(f.slides.handle(try key(Self.left, in: view.window)))
        #expect(f.slides.number == 1)

        let field = NSTextView(frame: CGRect(x: 0, y: 0, width: 50, height: 20))
        view.host.addSubview(field)
        #expect(view.window.makeFirstResponder(field))
        #expect(!f.slides.handle(try key(Self.right, in: view.window)))
        #expect(f.slides.number == 1)
        field.removeFromSuperview()

        let other = NSWindow(contentRect: .init(x: 0, y: 0, width: 50, height: 50), styleMask: [.borderless], backing: .buffered, defer: false)
        other.isReleasedWhenClosed = false
        #expect(!f.slides.handle(try key(Self.right, in: other)))
        #expect(!f.slides.perform(.escape))
        #expect(!f.slides.perform(.zoomIn))
        f.slides.close()
        #expect(!f.slides.handle(try key(Self.right, in: view.window)))
    }

    @Test func navigationRequestsAreFollowedAlsoBeforeOpening() async throws {
        let session = ReaderSession(document: Document(name: "d.pptx", kind: .pptx), fileURL: try deck(9), page: 2)
        let slides = SlidesController(session: session, model: AppModel(services: .stub()))
        slides.go(to: 7)
        await slides.open()
        #expect(slides.number == 7)
        slides.close()
    }

    // MARK: Position

    @Test func positionIsSavedAndRestored() async throws {
        let url = try deck(5)
        let f = try await open(url)
        #expect(f.model.readingPositions.isEmpty)
        f.slides.nextSlide()
        f.slides.nextSlide()
        f.slides.nextSlide()
        f.slides.close()
        #expect(f.model.readingPositions[f.session.document.id] == 4)
        await f.model.flush()
        #expect(try await f.model.services.store.load().readingPositions[f.session.document.id] == 4)

        let again = try await open(url, page: 4)
        #expect(again.slides.number == 4)
        #expect(again.model.readingPositions.isEmpty, "Opening never writes a position")
        again.slides.close()
        // The deck was replaced by a shorter one.
        let shorter = try await open(deck(2), page: 4)
        #expect(shorter.slides.number == 2)
        shorter.slides.close()
    }

    @Test func aDeletedDocumentGetsNoPosition() async throws {
        let f = try await open(deck(3))
        f.slides.nextSlide()
        f.model.deleteDocument(f.session.document.id)
        f.slides.nextSlide()
        f.slides.close()
        #expect(f.model.readingPositions.isEmpty)
    }

    // MARK: Files that cannot be shown

    @Test func damagedFilesExplainThemselves() async throws {
        func failure(_ url: URL) async throws -> SlidesFailure? {
            let f = try await open(url)
            defer { f.slides.close() }
            #expect(f.session.renderCurrentPage == nil)
            if case .failed(let failure) = f.slides.phase { return failure }
            return nil
        }
        #expect(try await failure(TestDeck.raw(Data("plain text".utf8)))?.title == "This presentation can’t be opened")
        #expect(try await failure(TestDeck.raw(Data()))?.advice.contains("damaged") == true)
        #expect(try await failure(TestDeck.raw(Data([0xD0, 0xCF, 0x11, 0xE0]) + Data(count: 600)))?.advice.contains("password") == true)
        #expect(try await failure(URL(filePath: "/nonexistent/deck.pptx")) == .missing)
        let whole = try Data(contentsOf: deck(4))
        #expect(try await failure(TestDeck.raw(whole.prefix(whole.count / 2))) != nil)
    }

    @Test func tryingAgainOpensARepairedFile() async throws {
        let url = try TestDeck.raw(Data("broken".utf8))
        let f = try await open(url)
        try Data(contentsOf: deck(2)).write(to: url)
        await f.slides.open()
        #expect(f.slides.phase == .ready && f.slides.slideCount == 2)
        f.slides.close()
    }

    @Test func aDeckWithoutSlidesStillShows() async throws {
        let f = try await open(TestDeck.make([]))
        #expect(f.slides.phase == .ready && f.slides.slide == nil)
        #expect(f.session.renderCurrentPage == nil && f.session.pageCount == 0)
        let view = await host(f)
        for shortcut in [ReaderShortcut.nextPage, .previousPage, .findNext, .escape] { f.slides.perform(shortcut) }
        f.slides.go(to: 3)
        await view.settle()
        view.snapshot("slides-none")
        f.slides.close()
    }

    // MARK: Pictures

    @Test func damagedPicturesAndSlidesLeaveTheRestAlone() async throws {
        let good = TestDeck.picture(400, 300)
        let f = try await open(TestDeck.make([
            .init(paragraphs: ["Text"], pictures: [good, Data("junk".utf8), good.prefix(60), good]),
            .init(isDamaged: true),
            .init(title: "After"),
        ]))
        await f.slides.picturesLoaded()
        let pictures = try #require(f.slides.pictures[1])
        #expect(pictures.count == 4)
        func isShown(_ index: Int) -> Bool { if case .image = pictures[index] { true } else { false } }
        #expect(isShown(0) && !isShown(1) && isShown(3))
        #expect(await f.session.renderCurrentPage?() != nil)
        f.slides.nextSlide()
        #expect(f.slides.slide?.text == "Error loading slide 2")
        #expect(await f.session.renderCurrentPage?() != nil)
        f.slides.nextSlide()
        #expect(f.slides.slide?.title == "After")
        f.slides.close()
    }

    @Test func aVeryLargePictureIsDecodedSmall() async throws {
        let f = try await open(TestDeck.make([.init(pictures: [TestDeck.picture(12_000, 9_000)])]))
        await f.slides.picturesLoaded()
        guard case .image(let image) = f.slides.pictures[1]?[0] else { Issue.record("Not decoded"); return }
        #expect(image.height <= 601 && image.width <= 1921 && image.height > 500)
        f.slides.close()
    }

    @Test func picturesFarAwayAreReleased() async throws {
        let f = try await open(TestDeck.make((0..<100).map { _ in .init(pictures: [TestDeck.picture(40, 30)]) }))
        await f.slides.picturesLoaded()
        #expect(Set(f.slides.pictures.keys) == [1, 2])
        f.slides.go(to: 50)
        #expect(f.slides.pictures.isEmpty)
        await f.slides.picturesLoaded()
        #expect(Set(f.slides.pictures.keys) == [49, 50, 51])
        for _ in 0..<30 { f.slides.nextSlide() }
        await f.slides.picturesLoaded()
        #expect(Set(f.slides.pictures.keys) == [79, 80, 81])
        f.slides.close()
        #expect(f.slides.pictures.isEmpty)
    }

    @Test func thePictureForModelsIsOfTheCurrentSlide() async throws {
        let f = try await open(TestDeck.make([.init(pictures: [TestDeck.picture(800, 600, .red)]), .init(pictures: [TestDeck.picture(800, 600, .blue)])]))
        func middle() async throws -> NSColor {
            let data = try #require(await f.session.renderCurrentPage?())
            #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
            let bitmap = try #require(NSBitmapImageRep(data: data))
            #expect(bitmap.pixelsWide == 1600 && bitmap.pixelsHigh == 900)
            return try #require(bitmap.colorAt(x: 800, y: 280)?.usingColorSpace(.sRGB))
        }
        #expect(try await middle().redComponent > 0.8)
        f.slides.nextSlide()
        #expect(try await middle().blueComponent > 0.8)
        f.slides.close()
        #expect(f.session.renderCurrentPage == nil && f.session.thumbnail == nil)
    }

    // MARK: Layout

    @Test func picturesFollowTheSizeRules() {
        func layout(_ sizes: [CGSize?], _ paragraphs: [String] = [], width: CGFloat = 900) -> SlideLayout {
            let image = Presentation.Image(name: "a", data: Data(), type: "image/png")
            return .make(for: .init(number: 1, paragraphs: paragraphs, images: sizes.map { _ in image }), pictureSizes: sizes, width: width)
        }
        let wide = layout([CGSize(width: 4000, height: 1000)])
        #expect(abs((wide.pictures.first?.width ?? 0) - 820 * 0.8) < 0.5)
        #expect(layout([CGSize(width: 1000, height: 4000)]).pictures.first?.height == 300)
        #expect(layout([CGSize(width: 50, height: 20)]).pictures.first?.size == CGSize(width: 50, height: 20))
        #expect(layout([CGSize(width: 4000, height: 1000), CGSize(width: 4000, height: 1000)]).pictures.allSatisfy { $0.width <= 820 * 0.45 + 0.5 })
        for count in [1, 2, 5, 40] {
            for width: CGFloat in [280, 900, 1200] {
                let result = layout(Array(repeating: CGSize(width: 800, height: 600), count: count), ["One", "Two"], width: width)
                let bounds = CGRect(origin: .zero, size: result.size)
                #expect(result.pictures.count == count && result.pictures.allSatisfy(bounds.contains))
                #expect(result.pictures.allSatisfy { $0.maxY <= result.text.minY } && bounds.contains(result.text))
                for (index, frame) in result.pictures.enumerated() { #expect(!result.pictures.dropFirst(index + 1).contains { $0.intersects(frame) }) }
            }
        }
        #expect(layout(Array(repeating: CGSize(width: 800, height: 600), count: 5)).size.height == 506)
    }

    @Test func longTextShrinksThenGrowsTheCard() {
        let line = String(repeating: "word ", count: 20)
        let short = SlideLayout.make(for: .init(number: 1, paragraphs: ["One"]), pictureSizes: [], width: 900)
        let dense = SlideLayout.make(for: .init(number: 1, paragraphs: Array(repeating: line, count: 9)), pictureSizes: [], width: 900)
        let endless = SlideLayout.make(for: .init(number: 1, paragraphs: Array(repeating: line, count: 200)), pictureSizes: [], width: 900)
        #expect(short.fontSize == 20 && short.size.height == 506)
        #expect(dense.fontSize < 20 && dense.size.height == 506)
        #expect(endless.fontSize == 13 && endless.size.height > 2000 && endless.text.maxY < endless.size.height)
    }

    @Test func titlesAreFoundWhereverTheyAre() {
        #expect(SlideText.titleRange(in: .init(number: 1, title: "A B", paragraphs: ["x", "A", "B", "y"])) == 1..<3)
        #expect(SlideText.titleRange(in: .init(number: 1, title: "A B", paragraphs: ["A", "x", "B"])).isEmpty)
        #expect(SlideText.titleRange(in: .init(number: 1, paragraphs: ["A"])).isEmpty)
    }

    // MARK: Find

    @Test func findCoversTextAndNotes() async throws {
        let f = try await open(TestDeck.make([
            .init(title: "Alpha", paragraphs: ["beta end"], notes: "start gamma"),
            .init(paragraphs: ["nothing"]),
            .init(paragraphs: ["Gamma again"], notes: "beta"),
        ]))
        f.slides.perform(.find)
        #expect(f.slides.find.isPresented)
        f.slides.find.query = "gamma"
        await f.slides.find.finished()
        #expect(f.slides.find.matches.map(\.page) == [1, 3])
        #expect(f.slides.highlights.notes.current == NSRange(location: 6, length: 5))
        #expect(f.slides.highlights.text.ranges.isEmpty)
        f.slides.perform(.findNext)
        #expect(f.slides.number == 3)
        #expect(f.slides.highlights.text.current == NSRange(location: 0, length: 5))
        f.slides.perform(.findNext)
        #expect(f.slides.number == 1)
        f.slides.find.query = "end start"
        await f.slides.find.finished()
        #expect(f.slides.find.matches.isEmpty, "Slide text and notes are separate")
        f.slides.find.query = "alpha beta"
        await f.slides.find.finished()
        #expect(f.slides.find.matches.count == 1)
        #expect(f.slides.perform(.escape))
        #expect(!f.slides.find.isPresented && f.slides.find.query.isEmpty)
        f.slides.close()
    }

    @Test func findScrollsToAMatchFarDown() async throws {
        let f = try await open(TestDeck.make([.init(title: "First"), .init(paragraphs: (1...150).map { "Paragraph number \($0) with some words" } + ["needle"])]))
        let view = await host(f)
        f.slides.showFind()
        f.slides.find.query = "needle"
        await f.slides.find.finished()
        await view.settle(20)
        #expect(f.slides.number == 2)
        let text = try #require(view.views(SlideNSTextView.self).first { $0.string.contains("needle") })
        let visible = text.visibleRect
        #expect(visible.maxY > text.bounds.height - 80, "\(visible) of \(text.bounds)")
        view.snapshot("slides-find-far")
        f.slides.close()
    }

    // MARK: Full screen

    // Not by posting the window's notification: AppKit believes it, and stops delivering events to other tests.
    @Test func fullScreenHidesNotesAndTellsTheWindow() async throws {
        let f = try await open(TestDeck.make([.init(title: "One", notes: "A secret note")]))
        let view = await host(f)
        #expect(view.views(SlideNSTextView.self).contains { $0.string == "A secret note" })
        f.slides.fullScreenChanged(true)
        await view.settle()
        #expect(f.session.isFullScreen && f.slides.isFullScreen)
        #expect(!view.views(SlideNSTextView.self).contains { $0.string == "A secret note" })
        f.slides.showFind()
        f.slides.find.query = "secret"
        await f.slides.find.finished()
        await view.settle()
        #expect(view.views(SlideNSTextView.self).contains { $0.string == "A secret note" })
        // The first Escape closes find and stays in full screen.
        #expect(f.slides.perform(.escape))
        #expect(f.slides.isFullScreen)
        f.slides.fullScreenChanged(false)
        #expect(!f.session.isFullScreen)
        f.slides.close()
    }

    // MARK: Closing

    @Test func closingReleasesEverything() async throws {
        weak var slides: SlidesController?
        weak var text: SlideNSTextView?
        weak var session: ReaderSession?
        let url = try TestDeck.make((0..<4).map { .init(title: "T\($0)", pictures: [TestDeck.picture(300, 200)], notes: "n") })
        let model = AppModel(services: .stub())
        await model.load()
        var view: Hosted<AnyView>?
        do {
            let opened = ReaderSession(document: Document(name: "d.pptx", kind: .pptx), fileURL: url, page: 1)
            session = opened
            view = Hosted(AnyView(SlidesView(session: opened).environment(model)), width: 900, height: 700)
            for _ in 0..<100 where opened.pageCount == 0 { await view?.settle(2) }
            await view?.settle(20)
            #expect(opened.pageCount == 4)
            text = view?.views(SlideNSTextView.self).first
            #expect(text != nil)
            #expect(await opened.renderCurrentPage?() != nil)
            view?.host.rootView = AnyView(EmptyView())
            await view?.settle(20)
            #expect(opened.renderCurrentPage == nil && opened.thumbnail == nil)
        }
        // Controllers are private to the view, so follow one made here as well.
        do {
            let f = try await open(url)
            slides = f.slides
            f.slides.showFind()
            f.slides.nextSlide()
            f.slides.close()
            #expect(f.slides.deck == nil)
        }
        for _ in 0..<100 where slides != nil || text != nil || session != nil { await view?.settle(2) }
        #expect(slides == nil)
        #expect(text == nil)
        #expect(session == nil)
    }

    @Test func closingWhileOpeningLeavesNothingBehind() async throws {
        let session = ReaderSession(document: Document(name: "d.pptx", kind: .pptx), fileURL: try deck(60), page: 1)
        let slides = SlidesController(session: session, model: AppModel(services: .stub()))
        let opening = Task { await slides.open() }
        await Task.yield()
        slides.close()
        await opening.value
        #expect(slides.deck == nil && session.renderCurrentPage == nil && session.pageCount == 0)
    }

    // MARK: Pictures of the view

    @Test(arguments: [false, true]) func snapshots(dark: Bool) async throws {
        let suffix = dark ? "dark" : "light"
        let photo = TestDeck.picture(1600, 900), tall = TestDeck.picture(600, 900, .systemOrange)
        let bullets = ["Recurrent models process one position at a time", "Attention relates any two positions in a constant number of steps", "한국어 문장도 함께 보여 줍니다"]
        var deck: [TestDeck.Slide] = [
            .init(title: "Attention is all you need", paragraphs: bullets, notes: "Open with the motivation.\nThen show the timing table, and leave two minutes for questions."),
            .init(title: "Results", paragraphs: ["Training cost fell by a factor of four"], pictures: [photo]),
            .init(pictures: [photo, tall, photo, tall, photo]),
            .init(paragraphs: Array(repeating: "A dense line of text that somebody pasted in from their paper without editing it down at all, so it goes on for a while.", count: 14)),
            .init(paragraphs: ["One of these is damaged"], pictures: [photo, Data("junk".utf8)]),
            .init(),
            .init(isDamaged: true),
        ]
        deck += (8...100).map { .init(title: "Slide \($0)", paragraphs: bullets) }
        let f = try await open(TestDeck.make(deck))
        let view = await host(f, dark: dark)
        for (number, name) in [(1, "text"), (2, "picture"), (3, "five"), (4, "dense"), (5, "damaged-picture"), (6, "empty"), (7, "damaged-slide"), (60, "sixty")] {
            f.slides.go(to: number)
            await f.slides.picturesLoaded()
            await view.settle(16)
            view.snapshot("slides-\(name)-\(suffix)")
        }
        f.slides.go(to: 1)
        f.slides.showFind()
        f.slides.find.query = "po"
        await f.slides.find.finished()
        await view.settle(16)
        view.snapshot("slides-find-\(suffix)")
        f.slides.find.close()
        f.slides.fullScreenChanged(true)
        f.slides.go(to: 2)
        await f.slides.picturesLoaded()
        await view.settle(16)
        view.snapshot("slides-full-screen-\(suffix)")
        view.window.setContentSize(CGSize(width: 1440, height: 900))
        await view.settle(16)
        view.snapshot("slides-full-screen-wide-\(suffix)")
        if let folder = ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"], !dark {
            for number in [2, 5] {
                f.slides.go(to: number)
                try await f.session.renderCurrentPage?()?.write(to: URL(filePath: folder).appending(path: "slides-model-\(number).png"))
            }
        }
        f.slides.close()

        let broken = try await open(TestDeck.raw(Data("x".utf8)))
        let failed = await host(broken, dark: dark)
        failed.snapshot("slides-failed-\(suffix)")
        let narrow = try await open(TestDeck.make(Array(deck.prefix(3))), page: 1)
        let small = await host(narrow, width: 330, height: 500, dark: dark)
        small.snapshot("slides-narrow-\(suffix)")
        narrow.slides.close()
    }
}
