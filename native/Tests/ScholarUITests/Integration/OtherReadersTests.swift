import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

extension WholeWindow {
    /// Decks and articles in the whole window, clicked with the mouse.
    @MainActor struct OtherReadersTests {
        @Test func clickingAThumbnailShowsThatSlide() async throws {
            let w = try await WholeWindowHost(extractor: DocumentExtractor(readPresentation: { try PPTXParser().documentText(from: $0) }))
            let deck = Document(name: "Deck.pptx", kind: .pptx)
            #expect(await w.app.addDocument(deck, data: try Data(contentsOf: TestDeck.make((1...6).map { .init(title: "Title \($0)", paragraphs: ["Text \($0)"]) }))))
            w.app.open(deck)
            try #require(await eventually { w.session?.pageCount == 6 && !w.views(SlideNSTextView.self).isEmpty })
            await w.wait()
            for number in [4, 2, 1] {
                await w.click(try w.middle(of: "Slide \(number)"))
                #expect(await eventually { w.session?.currentPage == number })
                #expect(w.views(SlideNSTextView.self).contains { $0.string.contains("Title \(number)") })
            }
            await w.close()
        }

        @Test func theOriginalOfAnArticleOpensInTheBrowser() async throws {
            let w = try await WholeWindowHost()
            let address = "https://example.org/essays/one?part=2"
            let article = Document(name: "Essay", kind: .web, article: .init(url: address, siteName: "Example"))
            #expect(await w.app.addDocument(article, data: Data("<h1>Essay</h1><p>Some words.</p>".utf8)))
            w.app.open(article)
            try #require(await eventually { !w.views(ArticleWebView.self).isEmpty && w.session?.loading != .loading })
            await w.wait(1)
            let controller = try #require(w.session?.commands as? ArticleController)
            var opened: [URL] = []
            controller.openLink = { opened.append($0) }
            #expect(await w.press("Open original article"))
            #expect(opened.map(\.absoluteString) == [address])
            await w.close()
        }

        /// The narrowest window with the side panel open. Tools give way, and nothing is pushed out at either end.
        @Test(arguments: [900.0, 1400]) func theHeaderFitsTheTools(width: Double) async throws {
            let w = try await WholeWindowHost(size: CGSize(width: width, height: 700), extractor: DocumentExtractor(readPresentation: { try PPTXParser().documentText(from: $0) }))
            w.library.library.showsRail = true
            w.library.library.showsSidebar = width > 1000
            let deck = Document(name: "A long name for a deck about attention.pptx", kind: .pptx)
            #expect(await w.app.addDocument(deck, data: try Data(contentsOf: TestDeck.make((1...12).map { .init(title: "Title \($0)") }))))
            let article = Document(name: "A long name for an article about attention", kind: .web, article: .init(url: "https://example.org/a", siteName: "Proceedings of the National Academy of Sciences"))
            #expect(await w.app.addDocument(article, data: Data("<h1>Essay</h1><p>Words.</p><h2>More</h2><p>Words.</p>".utf8)))
            for document in [deck, article] {
                w.app.open(document)
                try #require(await eventually { w.session?.document.id == document.id && w.session?.loading != .loading })
                await w.wait(1)
                let start = try w.middle(of: "Library"), end = try w.middle(of: "Notes and chat")
                #expect(start.x > (width > 1000 ? 216 : Shell.windowButtons))
                // The narrow article has a menu instead, which does not describe itself inside the app.
                let hasTools = document.kind == .pptx || width > 1000
                #expect((w.control("Full screen") != nil) == hasTools)
                if hasTools {
                    let tool = try w.middle(of: "Full screen")
                    #expect(start.x < tool.x && tool.x < end.x)
                }
                // The side panel is at least 300 wide.
                #expect(end.x < width - 300, "\(document.kind) \(start.x) \(end.x)")
            }
            await w.close()
        }

        @Test func theSystemLookIsFollowedWhileRunning() async throws {
            let w = try await WholeWindowHost()
            defer { NSApp.appearance = nil }
            for (chosen, shown) in [(Appearance.dark, NSAppearance.Name.darkAqua), (.light, .aqua)] {
                w.app.updateSettings { $0.appearance = chosen }
                #expect(await eventually { w.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == shown })
            }
            w.app.updateSettings { $0.appearance = .system }
            #expect(await eventually { NSApp.appearance == nil && w.window.appearance == nil }, "app \(String(describing: NSApp.appearance?.name)) window \(String(describing: w.window.appearance?.name)) library \(w.library.library.appearance)")
            await w.close()
        }

        /// An open note low on the page must not pull the reader away from what was asked for.
        @Test func goingToAPageLeavesItsOpenNoteAlone() async throws {
            let w = try await WholeWindowHost()
            let document = try await w.add(TestPDF.numbered(6))
            let note = Annotation(id: "low", kind: .comment, page: 4, rects: [PercentRect(x: 10, y: 95, width: 20, height: 2)], note: "n")
            w.app.setAnnotations([note], for: document.id)
            let session = try await w.open(document), view = try #require(w.pdfView)
            session.commands?.perform(.layout(.single))
            for _ in 0..<3 { session.commands?.perform(.zoomIn) }
            await w.wait()
            func shownTop() throws -> CGFloat {
                let page = try #require(view.document?.page(at: 3))
                return view.convert(page.bounds(for: view.displayBox), from: page).maxY - view.bounds.maxY
            }
            session.showAnnotation(note)
            await w.wait(0.6)
            let atNote = try shownTop()
            #expect(atNote > 50, "the page is taller than the window, or this says nothing")
            session.go(to: 1)
            await w.wait(0.6)
            session.go(to: 4)
            await w.wait(0.6)
            let atTop = try shownTop()
            #expect(atTop < atNote - 50, "\(atTop) \(atNote) \(view.bounds) \(view.scaleFactor) \(session.navigationTarget ?? "")")
            session.showAnnotation(note)
            await w.wait(0.6)
            #expect(try shownTop() > atTop + 50, "asked for again")
            session.commands?.perform(.previousPage)
            session.commands?.perform(.nextPage)
            await w.wait()
            #expect(try shownTop() < atTop + 30, "a turned page starts at its top")
            w.app.closeReader()
            await w.wait()
            #expect(w.app.readingPositions[document.id] == 4)
            await w.close()
        }

        @Test func aPageOpenedFromASearchIsRemembered() async throws {
            let w = try await WholeWindowHost()
            let document = try await w.add(TestPDF.numbered(6))
            w.app.setReadingPosition(2, for: document.id)
            w.app.open(document)
            w.session?.go(to: 5)
            try await w.ready(document)
            #expect(w.session?.currentPage == 5)
            w.app.closeReader()
            #expect(await eventually { w.app.readingPositions[document.id] == 5 })
            await w.close()
        }

        @Test func theSidePanelButtonHidesAndShowsIt() async throws {
            let w = try await WholeWindowHost()
            let document = try await w.add(TestPDF.make(["One.", "Two."]))
            let session = try await w.open(document)
            session.go(to: 2)
            await w.wait()
            #expect(!w.library.library.showsRail)
            #expect(await w.press("Notes and chat"))
            #expect(await eventually { w.shows("No annotations yet") })
            #expect(await w.press("Notes and chat"))
            #expect(await eventually { !w.shows("No annotations yet") })
            #expect(w.session?.currentPage == 2)
            await w.close()
        }
    }
}

private extension WholeWindowHost {
    /// Window coordinates of the middle of a control.
    func middle(of label: String) throws -> CGPoint {
        let control = try #require(control(label) as? NSAccessibilityElementProtocol)
        let frame = control.accessibilityFrame()
        return window.convertPoint(fromScreen: CGPoint(x: frame.midX, y: frame.midY))
    }
}
