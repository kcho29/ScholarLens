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

        @Test func theSystemLookIsFollowedWhileRunning() async throws {
            let w = try await WholeWindowHost()
            defer { NSApp.appearance = nil }
            for (chosen, shown) in [(Appearance.dark, NSAppearance.Name.darkAqua), (.light, .aqua)] {
                w.app.updateSettings { $0.appearance = chosen }
                #expect(await eventually { w.window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == shown })
            }
            w.app.updateSettings { $0.appearance = .system }
            #expect(await eventually { NSApp.appearance == nil && w.window.appearance == nil })
            await w.close()
        }

        @Test func theSidePanelButtonHidesAndShowsIt() async throws {
            let w = try await WholeWindowHost()
            let document = try await w.add(TestPDF.make(["One.", "Two."]))
            let session = try await w.open(document)
            session.go(to: 2)
            await w.wait()
            #expect(w.shows("No annotations yet"))
            #expect(await w.press("Side panel"))
            #expect(await eventually { !w.shows("No annotations yet") })
            #expect(await w.press("Side panel"))
            #expect(await eventually { w.shows("No annotations yet") })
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
