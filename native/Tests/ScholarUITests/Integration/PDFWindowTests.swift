import AppKit
import PDFKit
import ScholarCore
import Testing
@testable import ScholarUI

/// The page, its annotations, the side panel and the window together.
extension WholeWindow { @MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct PDFWindowTests {
    private func paper(_ pages: Int = 6) throws -> URL {
        try TestPDF.make((1...pages).map { "This is page \($0).\nAlpha beta gamma on sheet \($0).\nDelta epsilon zeta." })
    }

    /// ANN-24. Slides cannot be marked, and nothing on screen may say that they can.
    @Test func slidesOfferNoAnnotations() async throws {
        let extractor = DocumentExtractor(readPresentation: { try PPTXParser().documentText(from: $0) })
        let w = try await WholeWindowHost(extractor: extractor)
        let deck = Document(name: "Deck.pptx", kind: .pptx)
        #expect(await w.app.addDocument(deck, data: try Data(contentsOf: TestDeck.make([.init(title: "Alpha beta", paragraphs: ["Gamma delta"])]))))
        w.app.open(deck)
        #expect(await eventually { !w.views(SlideNSTextView.self).isEmpty })
        await w.wait()
        #expect(!w.library.library.showsRail)
        #expect(await w.press("Notes and chat"))
        #expect(w.shows("No notes on presentations") && !w.shows("Select text in the document"))
        let text = try #require(w.views(SlideNSTextView.self).first { $0.string.contains("Alpha") })
        w.window.makeFirstResponder(text)
        text.selectAll(nil)
        await w.wait()
        #expect(w.bar == nil)
        let center = CommandCenter(app: w.app, library: w.library.library)
        for command in [AppCommand.highlightYellow, .highlightGreen, .highlightBlue, .highlightPink, .comment, .define, .explain, .crossReference, .addNote, .deleteAnnotation, .exportAnnotations] {
            #expect(!center.isEnabled(command), "\(command)")
            center.run(command)
        }
        for key in ["1", "l", "e"] { await w.key(key, [.command, .control]) }
        #expect(w.annotations.isEmpty && w.chat.calls.isEmpty)
        w.snapshot("window-slides-notes")
        await w.close()
    }

    @Test func theReadingMapNavigatesAndReturnsWithoutReplacingThePDFView() async throws {
        let w = try await WholeWindowHost(size: .init(width: 900, height: 560))
        let session = try await w.open(w.add(paper(8)))
        let original = try #require(w.pdfView)
        let map = try #require(AccessibleNode(w.host).all.first { $0.label == "Reading map" })
        #expect(map.frame.width > 100 && map.frame.height >= 28)
        let target = w.window.convertPoint(fromScreen: CGPoint(x: map.frame.minX + map.frame.width * 0.69, y: map.frame.midY))
        await w.click(target)
        #expect(session.currentPage == 6 && session.commands?.returnPage == 1)
        #expect(await w.press("Return to page 1"))
        #expect(session.currentPage == 1 && session.commands?.returnPage == nil)
        #expect(w.pdfView === original)
        await w.close()
    }

    @Test func highlightsFromTheKeyboard() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        try await w.select("Alpha beta")
        #expect(w.bar != nil)
        w.snapshot("window-selection")
        await w.key("2", code: 19, [.command, .control])
        #expect(w.annotations.map(\.text) == ["Alpha beta"])
        #expect(w.annotations.first?.color == HighlightColor.allCases[1])
        #expect(w.bar == nil)
        w.snapshot("window-highlight")
        await w.close()
    }

    @Test func aThreadOpensInThePanelAndIsAnswered() async throws {
        let w = try await WholeWindowHost()
        w.library.library.showsRail = false
        let document = try await w.add(paper())
        try await w.open(document)
        w.session?.railTab = .tutor
        try await w.select("gamma")
        await w.key("l", code: 37, [.command, .control])
        #expect(w.library.library.showsRail)
        #expect(w.session?.railTab == .marginalia)
        #expect(w.session?.activeAnnotationID == w.annotations.first?.id)
        try #require(await eventually { w.chat.calls.count == 1 })
        #expect(w.chat.calls[0].request.messages.last?.content.hasPrefix("Define \"gamma\".") == true)
        #expect(w.chat.calls[0].request.context.hasSuffix("Alpha beta gamma"))
        w.chat.calls[0].feed.yield(.text("It is a letter. See [Page 5]."))
        w.chat.calls[0].feed.finish()
        #expect(await eventually { w.annotations.first?.messages.count == 2 })
        await w.wait(0.5)
        w.snapshot("window-thread")
        // The panel has just slid in, and text must not keep the width it had meanwhile.
        for text in w.views(ChatTextView.self) {
            let layout = try #require(text.layoutManager), container = try #require(text.textContainer)
            var right: CGFloat = 0
            layout.enumerateLineFragments(forGlyphRange: layout.glyphRange(for: container)) { _, _, _, glyphs, _ in
                // Without the line break, which reaches to the container's edge.
                let last = layout.characterIndexForGlyph(at: NSMaxRange(glyphs) - 1), isBreak = (text.string as NSString).character(at: last) == 0x0A
                right = max(right, layout.boundingRect(forGlyphRange: isBreak ? NSRange(location: glyphs.location, length: glyphs.length - 1) : glyphs, in: container).maxX)
            }
            #expect(right > 0 && right < text.frame.width + 1)
        }

        // The page in the answer leads there.
        let text = try #require(w.views(NSTextView.self).first { $0.string.contains("See") })
        let at = (text.string as NSString).range(of: "Page 5").location
        let link = try #require(text.textStorage?.attribute(.link, at: at, effectiveRange: nil))
        text.clicked(onLink: link, at: at)
        #expect(await eventually { w.session?.currentPage == 5 })
        #expect(w.pdfView?.visiblePages.contains { $0.string?.contains("page 5") == true } == true)
        await w.close()
    }

    /// A scan has no text for the rail. Recognizing it changes the stored copy and opens that at the same page.
    @Test func recognizingAScanGivesTheWholeAppItsText() async throws {
        let pages = try #require(PDFDocument(url: TestPDF.make(["The first page of an old article", "Attention made recurrent networks faster"], size: CGSize(width: 500, height: 300))))
        let scan = PDFDocument()
        for index in 0..<2 { scan.insert(try #require(PDFPage(image: pages.page(at: index)!.thumbnail(of: CGSize(width: 1500, height: 900), for: .mediaBox))), at: index) }
        let w = try await WholeWindowHost()
        let file = TestPDF.url()
        #expect(scan.write(to: file))
        let document = try await w.add(file)
        try await w.open(document)
        #expect(await eventually { w.session?.loading == .ready })
        #expect(w.session?.text?.hasText == false)
        w.session?.go(to: 2)
        let before = try #require(w.session), reader = try #require(before.commands as? PDFReaderController)
        #expect(reader.needsOCR)
        reader.runOCR()
        #expect(await eventually { w.session !== before && w.session?.text?.hasText == true })
        #expect(w.session?.text?.pages.last?.text.contains("recurrent networks") == true)
        #expect(w.session?.currentPage == 2)
        #expect((w.session?.commands as? PDFReaderController)?.needsOCR == false)
        await w.close()
    }

    @Test func clickingTheOpenHighlightBringsTheHiddenPanelBack() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        try await w.select("Alpha beta")
        await w.key("1", code: 18, [.command, .control])
        w.library.library.showsRail = false
        await w.wait(0.8)
        await w.click(try w.point(of: "Alpha beta"))
        #expect(w.session?.activeAnnotationID == w.annotations.first?.id)
        #expect(w.library.library.showsRail)
        await w.close()
    }

    @Test func aNotePlacedFromTheToolbarSurvivesQuitting() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper())
        try await w.open(document)
        #expect(await w.press("Add note"))
        await w.click(try w.point(of: "sheet 2", page: 2))
        try await w.type("Remember this")
        w.snapshot("window-note")
        // As the app delegate does. The note box is still open.
        w.app.conversations.stopAll()
        let saved = await w.saved(document.id)
        #expect(saved.map(\.note) == ["Remember this"])
        #expect(saved.first?.page == 2)
        await w.close()
        #expect(w.app.annotations(for: document.id).count == 1)
    }

    @Test func aPageTurnedJustBeforeQuittingIsRemembered() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper())
        try await w.open(document)
        w.window.makeFirstResponder(w.pdfView)
        for _ in 0..<2 { w.session?.go(to: (w.session?.currentPage ?? 0) + 2); await w.wait(0.05) }
        #expect(w.session?.currentPage == 5)
        await w.app.flush()
        #expect(await w.store.load().readingPositions[document.id] == 5)
        await w.close()
    }

    @Test func leavingADocumentSavesItsOpenNoteWhateverComesNext() async throws {
        let w = try await WholeWindowHost()
        let first = try await w.add(paper(), name: "First.pdf"), second = try await w.add(paper(), name: "Second.pdf")
        try await w.open(first)
        #expect(await w.press("Add note"))
        await w.click(try w.point(of: "sheet 1"))
        try await w.type("One")
        try await w.open(second)
        #expect(w.app.annotations(for: first.id).map(\.note) == ["One"])
        #expect(w.app.annotations(for: second.id).isEmpty)
        #expect(w.session?.activeAnnotationID == nil)

        #expect(await w.press("Add note"))
        await w.click(try w.point(of: "sheet 1"))
        try await w.type("Two")
        await w.close()
        #expect(w.app.annotations(for: second.id).map(\.note) == ["Two"])
    }

    @Test func deletingADocumentWithAnOpenNoteLeavesNothingBehind() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper())
        try await w.open(document)
        #expect(await w.press("Add note"))
        await w.click(try w.point(of: "sheet 1"))
        try await w.type("Doomed")
        w.app.deleteDocument(document.id)
        await w.wait(0.5)
        #expect(w.app.annotations[document.id] == nil)
        let saved = await w.saved(document.id)
        #expect(saved.isEmpty)
        await w.close()
    }

    @Test func undoGoesThroughPageAndPanelInOrder() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper())
        try await w.open(document)
        try await w.select("Alpha beta")
        await w.key("1", code: 18, [.command, .control])
        #expect(await w.press("Add a note"))
        try await w.type("From the panel")
        await w.key("\r", code: 36, .command)
        #expect(w.annotations.first?.note == "From the panel")
        try await w.select("epsilon")
        await w.key("3", code: 20, [.command, .control])
        #expect(w.annotations.count == 2)
        w.undo.undo()
        #expect(w.annotations.map(\.note) == ["From the panel"])
        w.undo.undo()
        #expect(w.annotations.map(\.note) == [""])
        w.undo.undo()
        #expect(w.annotations.isEmpty)
        w.undo.redo(); w.undo.redo(); w.undo.redo()
        #expect(w.annotations.map(\.note) == ["From the panel", ""])
        await w.wait()
        #expect(w.overlays.flatMap(\.shapes).count == 2)
        // Nothing can be undone in a document that is no longer open.
        await w.close()
        #expect(!w.undo.canUndo)
    }

    @Test func findingKeepsTheSelectionUsable() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        try await w.select("Alpha beta")
        await w.key("f", code: 3, .command)
        #expect(w.bar == nil)
        try await w.type("page 4")
        #expect(await eventually { w.session?.currentPage == 4 })
        await w.wait(0.7)
        w.snapshot("window-find")
        await w.key("g", code: 5, .command)
        #expect(w.session?.currentPage == 4)
        await w.escape()
        #expect(w.pdfView?.highlightedSelections == nil)
        try await w.select("gamma", page: 4)
        #expect(w.bar != nil)
        await w.key("4", code: 21, [.command, .control])
        #expect(w.annotations.map(\.page) == [4])
        await w.close()
    }

    @Test func turningThePageTakesTheActionsAway() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        try await w.select("Alpha beta")
        #expect(w.bar != nil)
        await w.key(String(UnicodeScalar(NSRightArrowFunctionKey)!), code: 124)
        #expect(w.session?.currentPage == 3)
        #expect(w.bar == nil)
        await w.close()
    }

    /// With a Korean layout the F key types ㄹ.
    @Test func shortcutsWorkWithAKoreanLayout() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        w.window.makeFirstResponder(w.pdfView)
        await w.key("ㄹ", code: 3, .command)
        #expect(await eventually { !w.views(FindField.Field.self).isEmpty })
        await w.escape()
        await w.key("ㄹ", code: 3)
        #expect(w.window.isInFullScreen)
        await w.close()
    }

    @Test func aPDFThatDoesNotOpenLetsFullScreenGo() async throws {
        let w = try await WholeWindowHost()
        let junk = TestPDF.url()
        try Data("not a PDF".utf8).write(to: junk)
        let good = try await w.add(paper()), bad = try await w.add(junk, name: "Bad.pdf")
        try await w.open(good)
        w.window.makeFirstResponder(w.pdfView)
        await w.key("f", code: 3)
        #expect(w.window.isInFullScreen)
        w.app.open(bad)
        #expect(await eventually { w.control("Try again") != nil })
        await w.wait()
        await w.escape()
        #expect(!w.window.isInFullScreen)
        await w.key("f", code: 3)
        #expect(w.window.isInFullScreen)
        await w.key("f", code: 3)
        #expect(!w.window.isInFullScreen)
        await w.close()
    }

    @Test func escapeClosesWhatIsInFrontFirst() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        w.window.makeFirstResponder(w.pdfView)
        await w.key("f", code: 3)
        #expect(w.window.isInFullScreen)
        try await w.select("Alpha beta")
        #expect(w.bar != nil)
        await w.escape()
        #expect(w.bar == nil)
        #expect(w.window.isInFullScreen)
        await w.key("f", code: 3, .command)
        try await w.type("beta")
        await w.escape()
        #expect(w.window.isInFullScreen)
        w.window.makeFirstResponder(w.pdfView)
        // Not by the button, because the bar in full screen hides after a while.
        (w.session?.commands as? PDFReaderController)?.annotations?.isPlacingNote = true
        await w.wait()
        await w.escape()
        #expect(w.window.isInFullScreen)
        await w.escape()
        #expect(!w.window.isInFullScreen)
        #expect(w.annotations.isEmpty)
        await w.close()
    }

    @Test func fullScreenHidesTheSidebarAndPutsItBack() async throws {
        let w = try await WholeWindowHost()
        let first = try await w.add(paper(), name: "First.pdf"), second = try await w.add(paper(), name: "Second.pdf")
        try await w.open(first)
        func sidebarIsShown() -> Bool { w.views(PanelDividerView.self).contains { $0.side == .sidebar && $0.panelWidth > 50 } }
        #expect(sidebarIsShown())
        w.window.makeFirstResponder(w.pdfView)
        await w.key("f", code: 3)
        await w.wait(0.8)
        #expect(w.session?.isFullScreen == true)
        #expect(!sidebarIsShown())
        w.snapshot("window-full-screen")
        // Another document from Quick Open, say, while in full screen.
        try await w.open(second)
        await w.wait(0.8)
        #expect(w.session?.isFullScreen == true)
        #expect(!sidebarIsShown())
        w.window.makeFirstResponder(w.pdfView)
        await w.key("f", code: 3)
        await w.wait(0.8)
        #expect(sidebarIsShown())
        await w.close()
    }

    @Test func switchingDocumentsQuicklyEndsAtTheLast() async throws {
        let w = try await WholeWindowHost()
        var documents: [Document] = []
        for count in 3...7 { documents.append(try await w.add(paper(count), name: "\(count).pdf")) }
        for round in 0..<12 {
            w.app.open(documents[round % documents.count])
            if round % 3 == 0 { await w.wait(0.02) }
        }
        let last = documents[11 % documents.count]
        let session = try await w.ready(last)
        #expect(session.pageCount == 4)
        #expect(w.pdfView?.document?.pageCount == 4)
        #expect(session.text?.pages.count == 4)
        #expect(session.renderCurrentPage != nil)
        await w.close()
    }

    @Test func aNewFileReplacesTheOpenOne() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper(3))
        try await w.open(document)
        try await w.select("Alpha beta")
        await w.key("1", code: 18, [.command, .control])
        #expect(await w.press("Add note"))
        await w.click(try w.point(of: "sheet 2", page: 2))
        try await w.type("Kept")
        w.session?.go(to: 3)
        await w.wait(0.7)
        try await w.app.replaceContents(of: document, with: Data(contentsOf: paper(5)))
        let session = try await w.ready(document)
        #expect(session.pageCount == 5)
        #expect(session.currentPage == 3)
        #expect(session.text?.pages.count == 5)
        #expect(w.annotations.map(\.note) == ["", "Kept"])
        await w.close()
    }

    @Test func quickOpenLeavesAnAnswerRunning() async throws {
        let w = try await WholeWindowHost()
        let first = try await w.add(paper(), name: "First.pdf"), second = try await w.add(paper(), name: "Second.pdf")
        try await w.open(first)
        try await w.select("gamma")
        await w.key("l", code: 37, [.command, .control])
        try #require(await eventually { w.chat.calls.count == 1 })
        w.chat.calls[0].feed.yield(.text("Half"))
        w.app.quickOpen.present()
        await w.wait()
        w.app.quickOpen.query = "second"
        try #require(await eventually { w.app.quickOpen.settledQuery == "second" })
        w.snapshot("window-quick-open")
        w.app.quickOpen.activateSelection()
        try await w.ready(second)
        #expect(!w.app.quickOpen.isPresented)
        #expect(w.annotations.isEmpty)
        w.chat.calls[0].feed.yield(.text(" and whole"))
        w.chat.calls[0].feed.finish()
        #expect(await eventually { w.app.annotations(for: first.id).first?.messages.last?.content == "Half and whole" })
        #expect(w.session?.document.id == second.id)
        await w.close()
    }

    @Test func quittingMidAnswerKeepsWhatArrived() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper())
        try await w.open(document)
        try await w.select("gamma")
        await w.key("l", code: 37, [.command, .control])
        try #require(await eventually { w.chat.calls.count == 1 })
        w.chat.calls[0].feed.yield(.text("The start of"))
        await w.wait()
        w.app.conversations.stopAll()
        let saved = await w.saved(document.id)
        #expect(saved.first?.messages.map(\.role) == [.user, .assistant])
        #expect(saved.first?.messages.last?.content == "The start of")
        await w.close()
    }

    @Test func anUnlockedPDFIsReadForItsThreads() async throws {
        let w = try await WholeWindowHost()
        let locked = try TestPDF.edit(paper(), options: [.userPasswordOption: "open", .ownerPasswordOption: "own"]) { _ in }
        let document = try await w.add(locked)
        w.app.open(document)
        await w.wait(0.6)
        w.snapshot("window-locked")
        try await w.type("open")
        #expect(await w.press("Unlock"))
        try await w.ready(document)
        #expect(await eventually { w.session?.text?.hasText == true })
        try await w.select("gamma")
        await w.key("l", code: 37, [.command, .control])
        try #require(await eventually { w.chat.calls.count == 1 })
        #expect(w.chat.calls[0].request.context.contains("This is page 1."))
        await w.close()
    }

    @Test func changingTheWindowKeepsThePlace() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        w.session?.go(to: 2)
        await w.wait()
        let view = w.pdfView
        w.window.makeFirstResponder(view)
        await w.key(String(UnicodeScalar(NSRightArrowFunctionKey)!), code: 124)
        await w.key(String(UnicodeScalar(NSRightArrowFunctionKey)!), code: 124)
        #expect(w.session?.currentPage == 5)
        w.library.library.showsRail.toggle()
        await w.wait(0.6)
        await w.key("f", code: 3)
        await w.wait(0.6)
        await w.key("f", code: 3)
        await w.wait(0.6)
        #expect(w.session?.currentPage == 5)
        #expect(w.pdfView === view)
        await w.close()
    }
} }
