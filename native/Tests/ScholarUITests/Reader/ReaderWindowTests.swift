import AppKit
import PDFKit
import ScholarCore
import Testing
@testable import ScholarUI

/// Where the viewers, the sidebar and the side panel meet: all of it in the real window.
/// They need the application's key window for themselves, so they run on their own, one suite at a time:
/// `SCHOLAR_INTERACTION=1 swift test --filter ReaderWindowTests`
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_INTERACTION"] != nil))
struct ReaderWindowTests {
    private static let html = Data(("<h1>Start</h1><p>Alpha beta gamma delta.</p>" + (1...80).map { "<p>Paragraph \($0) of many.</p>" }.joined()).utf8)

    private func three(_ h: ReaderHost) async throws -> (pdf: Document, deck: Document, article: Document) {
        (await h.add("paper.pdf", .pdf, try Data(contentsOf: TestPDF.numbered(9))),
         await h.add("deck.pptx", .pptx, try Data(contentsOf: TestDeck.make((1...5).map { .init(title: "Title \($0)", paragraphs: ["Body \($0)"]) }))),
         await h.add("page.html", .html, Self.html))
    }

    private func editor(_ h: ReaderHost) -> NSTextView? { h.views(NSTextView.self).first { $0.isEditable && !$0.isFieldEditor } }

    @Test func switchingFormatsQuicklyLeavesOneWorkingViewer() async throws {
        let h = try await ReaderHost()
        let (pdf, deck, article) = try await three(h)
        weak var last: ReaderSession?
        for round in 0..<12 {
            for document in [pdf, deck, article] {
                h.library.open(document.id)
                last = h.app.reader
                await h.wait([0, 0.005, 0.03, 0.08][round % 4])
            }
        }
        for document in [deck, article, pdf, article, deck] {
            await h.open(document)
            #expect(h.railWidth == 0, "an empty notebook leaves the page room")
            #expect(h.window.title == document.shortName)
        }
        #expect(last == nil, "a session that was left is let go")
        await h.right()
        #expect(h.app.reader?.currentPage == 2)
        await h.open(pdf)
        await h.right()
        #expect(h.app.reader?.currentPage == 2)
        #expect(h.app.readingPositions[deck.id] == 2, "keys reach only the open document")
        await h.close()
    }

    @Test func keysTurnSlidesButNotWhileTypingInTheSidePanel() async throws {
        let h = try await ReaderHost()
        let (_, deck, _) = try await three(h)
        await h.open(deck)
        let session = try #require(h.app.reader)
        await h.right(); await h.right(); await h.left()
        #expect(session.currentPage == 2)
        session.railTab = .document
        await h.until { self.editor(h) != nil }
        let composer = try #require(editor(h))
        h.window.makeFirstResponder(composer)
        await h.right()
        await h.key("f", 3)
        #expect(session.currentPage == 2 && h.window.fullScreenRequests == 0)
        h.window.makeFirstResponder(nil)
        await h.key("f", 3)
        #expect(h.window.fullScreenRequests == 1)
        await h.key("f", 3, .control)
        await h.key("f", 3, .option)
        #expect(h.window.fullScreenRequests == 1)
        await h.close()
    }

    /// With Korean chosen, the F key types ㄹ.
    @Test func shortcutsWorkWithAnotherKeyboardLayout() async throws {
        let h = try await ReaderHost()
        let (_, deck, article) = try await three(h)
        for document in [deck, article] {
            await h.open(document)
            await h.wait()
            let before = h.window.fullScreenRequests
            await h.key("ㄹ", 3)
            #expect(h.window.fullScreenRequests == before + 1, "\(document.name)")
            await h.key("ㄹ", 3, .command)
            #expect(await eventually { h.window.firstResponder is NSTextView }, "\(document.name)")
            h.window.makeFirstResponder(nil)
        }
        await h.close()
    }

    @Test func defineInAnArticleOpensItsThreadAndUndoes() async throws {
        let h = try await ReaderHost()
        let (_, deck, article) = try await three(h)
        h.library.showsRail = false
        await h.open(article)
        await h.wait()
        #expect(h.railWidth == 0)
        _ = await h.js("reader.select(7, 17)")
        await h.until { h.app.reader?.selection?.text == "Alpha beta" }
        await h.until { h.views(SelectionActionsBar.self).first?.isHidden == false }
        await h.key("l", 37, [.control, .command])
        await h.until { h.app.annotations(for: article.id).count == 1 }
        #expect(await eventually { h.railWidth > 0 })
        await h.until { h.chat.calls.count == 1 }
        h.chat.calls.first?.feed.yield(.text("A definition."))
        h.chat.calls.first?.feed.finish()
        await h.until { h.app.annotations(for: article.id).first?.messages.count == 2 }
        await h.until { await h.painted("thread-active") == "Alpha beta" }
        #expect(h.chat.calls.count == 1)

        // Undo takes the thread away from the page and the panel, and redo brings its answer back.
        h.window.undoManager?.undo()
        #expect(h.app.annotations(for: article.id).isEmpty && h.app.reader?.activeAnnotationID == nil)
        await h.until { await h.painted("thread-active").isEmpty }
        h.window.undoManager?.redo()
        #expect(h.app.annotations(for: article.id).first?.messages.count == 2)
        await h.until { await (h.painted("thread") + h.painted("thread-active")) == "Alpha beta" }
        #expect(h.chat.calls.count == 1, "not asked again")

        // Another document: nothing left to undo here.
        await h.open(deck)
        #expect(h.window.undoManager?.canUndo == false)
        h.window.undoManager?.undo()
        #expect(h.app.annotations(for: article.id).count == 1)
        await h.close()
    }

    @Test func clickingAHighlightAgainShowsTheClosedPanel() async throws {
        let h = try await ReaderHost()
        let (_, _, article) = try await three(h)
        h.app.setAnnotations([Annotation(id: "a", kind: .highlight, page: 1, text: "beta gamma")], for: article.id)
        h.library.showsRail = false
        await h.open(article)
        await h.until { await h.painted("yellow") == "beta gamma" }
        let web = try #require(h.views(ArticleWebView.self).first)
        for _ in 0..<2 {
            let numbers = await h.js("(() => { const r = [...(CSS.highlights.get('yellow') ?? CSS.highlights.get('yellow-active'))][0].getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; })()").split(separator: ",").compactMap { Double($0) }
            await h.click(web, CGPoint(x: numbers[0], y: numbers[1]))
            await h.until { h.app.reader?.activeAnnotationID == "a" }
            #expect(await eventually { h.library.showsRail })
            h.library.showsRail = false
            await h.wait()
        }
        await h.close()
    }

    @Test func openingAnArticleLeavesTheKeyboardWhereItIs() async throws {
        let h = try await ReaderHost()
        let (_, deck, article) = try await three(h)
        await h.open(deck)
        h.app.reader?.railTab = .document
        await h.until { self.editor(h) != nil }
        let old = editor(h)
        h.library.open(article.id)
        h.app.reader?.railTab = .document
        await h.until { self.editor(h) != nil && self.editor(h) !== old }
        let composer = try #require(editor(h))
        h.window.makeFirstResponder(composer)
        await h.until { h.isShowing(article) }
        await h.wait(0.4)
        #expect(h.window.firstResponder === composer, "typing goes on: \(String(describing: h.window.firstResponder))")

        // Stepping through the sidebar with the arrow keys goes on past an article.
        AccessibleNode.turnOn()
        h.library.readerTab = .documents
        await h.wait()
        let deckRow = try #require(AccessibleNode(h.window.contentView!).all.first { $0.role == "AXButton" && $0.label.hasPrefix("deck.pptx,") })
        let point = h.window.convertPoint(fromScreen: CGPoint(x: deckRow.frame.midX, y: deckRow.frame.midY))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let click = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: h.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            h.window.sendEvent(click)
        }
        try #require(await eventually { h.isShowing(deck) })
        await h.key(String(UnicodeScalar(NSUpArrowFunctionKey)!), 126, [.function, .numericPad])
        try #require(await eventually { h.isShowing(article) })
        await h.wait(0.4)
        await h.key(String(UnicodeScalar(NSDownArrowFunctionKey)!), 125, [.function, .numericPad])
        #expect(await eventually { h.isShowing(deck) })

        // Coming from the library there is nothing else to type in.
        h.app.closeReader()
        await h.wait()
        h.window.makeFirstResponder(nil)
        await h.open(article)
        #expect(await eventually { h.window.firstResponder is ArticleWebView })
        await h.close()
    }

    @Test func closingFindGivesTheKeyboardBackToTheArticle() async throws {
        let h = try await ReaderHost()
        let (_, _, article) = try await three(h)
        await h.open(article)
        await h.until { h.window.firstResponder is ArticleWebView }
        await h.key("f", 3, .command)
        await h.until { h.window.firstResponder is NSTextView }
        (h.window.firstResponder as? NSTextView)?.insertText("many", replacementRange: NSRange(location: NSNotFound, length: 0))
        await h.until { await h.painted("current") == "many" }
        await h.escape()
        await h.until { await h.painted("current").isEmpty }
        #expect(await eventually { h.window.firstResponder is ArticleWebView }, "\(String(describing: h.window.firstResponder))")
        #expect(h.window.fullScreenRequests == 0)
        await h.close()
    }

    /// The whole way from what was typed in Command-K, with the real index, into a document that is not open yet.
    @Test func aTextMatchFromCommandKIsPointedOut() async throws {
        let h = try await ReaderHost(index: true)
        let (pdf, deck, article) = try await three(h)
        let index = try #require(h.app.services.index)
        for (document, query, page, expected) in [(pdf, "page 7", 7, "page 7"), (deck, "Body 4", 4, "Body 4"), (article, "Paragraph 60", 1, "Paragraph 60")] {
            // Twice: from elsewhere, and again with the document already open.
            for _ in 0..<2 {
                let model = QuickOpenModel(app: h.app)
                await h.until { (try? await index.search("\"\(query)\""))?.hits.contains { $0.documentID == document.id } == true }
                model.present()
                model.query = "\"\(query)\""
                await h.until { model.settledQuery == model.query }
                let item = try #require(model.items.first { if case .passage(document, page, _) = $0.target { true } else { false } }, "\(document.name)")
                model.activate(item)
                await h.until { h.isShowing(document) }
                #expect(h.app.reader?.currentPage == page)
                switch document.kind {
                case .pdf:
                    let view = try #require(h.views(PDFView.self).first)
                    await h.until { view.highlightedSelections?.last?.string?.lowercased() == expected }
                    #expect(view.currentPage.flatMap { view.document?.index(for: $0) } == page - 1)
                    try h.picture("passage-pdf")
                    await h.until { view.highlightedSelections?.isEmpty != false }
                case .pptx:
                    func marked() -> [String] {
                        h.views(SlideNSTextView.self).flatMap { view in
                            (0..<view.string.utf16.count).filter { view.layoutManager?.temporaryAttribute(.backgroundColor, atCharacterIndex: $0, effectiveRange: nil) != nil }
                                .map { (view.string as NSString).substring(with: NSRange(location: $0, length: 1)) }
                        }
                    }
                    await h.until { marked().joined() == expected }
                    try h.picture("passage-deck")
                    await h.until { marked().isEmpty }
                default:
                    await h.until { await h.painted("current") == expected }
                    let place = await h.js("(() => { const r = [...CSS.highlights.get('current')][0].getBoundingClientRect(); return scrollY > 0 && r.top >= 0 && r.bottom <= innerHeight; })()")
                    #expect(place == "true", "scrolled to it")
                    await h.wait(0.5)
                    try h.picture("passage-article")
                    await h.until { await h.painted("current").isEmpty }
                }
            }
        }
        await h.close()
    }

    @Test func aDocumentThatDoesNotOpenLetsFullScreenGo() async throws {
        let h = try await ReaderHost()
        let empty = await h.add("empty.html", .html, Data("<p> </p>".utf8))
        let damaged = await h.add("bad.pptx", .pptx, Data("not a deck".utf8))
        for document in [empty, damaged] {
            h.library.open(document.id)
            await h.wait(0.6)
            let before = h.window.fullScreenRequests
            await h.key("f", 3)
            #expect(h.window.fullScreenRequests == before + 1, "\(document.name)")
        }
        await h.close()
    }

    @Test func fullScreenHidesTheSidebarAndBringsItBack() async throws {
        let h = try await ReaderHost()
        let (pdf, deck, article) = try await three(h)
        await h.open(article)
        func sidebar() -> CGFloat {
            h.views(PanelDividerView.self).first { $0.side == .sidebar }?.panelWidth ?? 0
        }
        #expect(sidebar() > 100)
        h.app.reader?.isFullScreen = true
        #expect(await eventually { sidebar() == 0 }, "\(sidebar())")
        h.app.reader?.isFullScreen = false
        #expect(await eventually { sidebar() > 100 }, "\(sidebar())")
        // Left while in full screen, by any way out.
        for document in [deck, pdf] {
            h.app.reader?.isFullScreen = true
            #expect(await eventually { sidebar() == 0 })
            await h.open(document)
            #expect(await eventually { sidebar() > 100 }, "\(sidebar())")
        }
        h.app.reader?.isFullScreen = true
        #expect(await eventually { sidebar() == 0 })
        h.app.closeReader()
        #expect(await eventually { sidebar() > 100 })
        await h.close()
    }

    /// Set SCHOLARLENS_SNAPSHOTS to a folder to keep the pictures.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"] != nil), arguments: [false, true])
    func pictures(dark: Bool) async throws {
        let h = try await ReaderHost(dark: dark)
        let look = dark ? "dark" : "light"
        let (_, deck, _) = try await three(h)
        let article = await h.add("Light.web", .web, Data(ArticleSample.article.utf8), article: ArticleInfo(url: "https://news.example/a", byline: "Ada Writer", siteName: "Example News"))
        await h.open(article)
        await h.key("f", 3, .command)
        await h.until { h.window.firstResponder is NSTextView }
        (h.window.firstResponder as? NSTextView)?.insertText("light", replacementRange: NSRange(location: NSNotFound, length: 0))
        await h.wait()
        _ = await h.js("reader.select(60, 75)")
        await h.until { h.views(SelectionActionsBar.self).first?.isHidden == false }
        await h.wait(0.6)
        try h.picture("window-article-\(look)")
        await h.open(deck)
        await h.wait(0.6)
        try h.picture("window-deck-\(look)")
        await h.close()
    }
}
