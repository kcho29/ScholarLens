import AppKit
import PDFKit
import ScholarCore
import Testing
@testable import ScholarUI

/// Smaller behaviours of the reader and its panels, in the whole window.
extension WholeWindow { @MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct ReaderRowsTests {
    private func paper(_ pages: Int = 6) throws -> URL {
        try TestPDF.make((1...pages).map { "This is page \($0).\nAlpha beta gamma on sheet \($0).\nDelta epsilon zeta." })
    }
    private let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)

    // MARK: Contents

    @Test func theContentsListTheOutline() async throws {
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>"
        let file = try TestPDF.raw([
            "<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R >>",
            "<< /Type /Pages /Count 4 /Kids [3 0 R 4 0 R 5 0 R 6 0 R] >>", page, page, page, page,
            "<< /Type /Outlines /First 8 0 R /Last 11 0 R /Count 4 >>",
            "<< /Title (Part one) /Parent 7 0 R /Next 11 0 R /First 9 0 R /Last 9 0 R /Count 2 /Dest [3 0 R /Fit] >>",
            "<< /Title (Chapter) /Parent 8 0 R /First 10 0 R /Last 10 0 R /Count 1 /Dest [4 0 R /Fit] >>",
            "<< /Title (Detail) /Parent 9 0 R /Dest [5 0 R /Fit] >>",
            "<< /Title () /Parent 7 0 R /Prev 8 0 R /Dest [6 0 R /Fit] >>",
        ])
        let w = try await WholeWindowHost()
        w.library.library.readerTab = .contents
        let session = try await w.open(w.add(file))
        #expect(session.sections.map(\.title) == ["Part one", "Chapter", "Detail", "Untitled"])
        #expect(session.sections.map(\.level) == [0, 1, 2, 0])
        #expect(await w.press("Detail, page 3"))
        #expect(session.currentPage == 3)
        #expect(await w.press("Untitled, page 4"))
        #expect(session.currentPage == 4)
        #expect(!w.shows("Found from headings"))
        await w.close()
    }

    @Test func contentsAreGuessedOrMissedOpenly() async throws {
        let w = try await WholeWindowHost()
        w.library.library.readerTab = .contents
        let session = try await w.open(w.add(TestPDF.make(SamplePaper.pages)))
        #expect(await w.press("Method, page 2"))
        #expect(session.currentPage == 2)
        #expect(w.shows("Found from headings"))
        try await w.open(w.add(paper()))
        #expect(w.shows("No contents"))
        await w.close()
    }

    // MARK: Files

    @Test func aBrokenFileDoesNotStopTheNext() async throws {
        let w = try await WholeWindowHost()
        let empty = TestPDF.url(), junk = TestPDF.url()
        try Data().write(to: empty)
        try Data("this is not a pdf".utf8).write(to: junk)
        for file in [empty, junk] {
            w.app.open(try await w.add(file))
            #expect(await eventually { w.control("Try again") != nil })
            #expect(w.app.reader != nil)
        }
        let locked = try TestPDF.edit(paper(), options: [.userPasswordOption: "open", .ownerPasswordOption: "own"]) { _ in }
        w.app.open(try await w.add(locked))
        #expect(await eventually { w.control("Unlock") != nil })
        let session = try await w.open(w.add(paper()))
        #expect(session.pageCount == 6)
        await w.close()
    }

    @Test func aScanOpensWithoutText() async throws {
        let w = try await WholeWindowHost()
        let session = try await w.open(w.add(TestPDF.make(["", "", ""])))
        #expect(session.pageCount == 3 && session.text?.hasText == false)
        await w.key("f", code: 3, .command)
        try await w.type("word")
        #expect(await eventually { w.shows("No matches") })
        await w.escape()
        session.railTab = .document
        await w.wait()
        #expect(w.shows("no readable text"))
        session.railTab = .tutor
        await w.wait()
        #expect(w.shows("No text to ask about"))
        await w.close()
    }

    // MARK: Pages and zoom

    @Test func pagesAreDrawnAtEveryZoom() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        let view = try #require(w.pdfView)
        w.window.makeFirstResponder(view)
        await w.key("0", code: 29, .command)
        #expect(view.scaleFactor == 1)
        for _ in 0..<50 { await w.zoom("=") }
        #expect(abs(view.scaleFactor - 10) < 0.001)
        w.session?.go(to: 3)
        await w.wait(0.6)
        #expect(w.session?.currentPage == 3 && !view.visiblePages.isEmpty)
        for _ in 0..<50 { await w.zoom("-") }
        #expect(abs(view.scaleFactor - 0.5) < 0.001)
        #expect(w.session?.currentPage == 3)
        await w.close()
    }

    @Test func thePageFieldSaysWhatIsShown() async throws {
        let w = try await WholeWindowHost()
        let session = try await w.open(w.add(paper(5)))
        func field() -> String? { w.views(NSTextField.self).first { $0.isEditable && $0.frame.width > 40 && $0.frame.width < 90 }?.stringValue }
        #expect(field() == "1–2" && w.shows("of 5"))
        w.window.makeFirstResponder(w.pdfView)
        for _ in 0..<2 { await w.key(right, code: 124) }
        #expect(field() == "5" && session.currentPage == 5)
        await w.key("3", code: 20, .command)
        #expect(field() == "4–5")
        session.go(to: 1)
        await w.wait()
        #expect(field() == "1")
        await w.key("1", code: 18, .command)
        await w.key(right, code: 124)
        #expect(field() == "2")
        await w.close()
    }

    @Test func thumbnailsOfALongDocumentAreDrawnAsNeeded() async throws {
        let w = try await WholeWindowHost()
        w.library.library.readerTab = .pages
        let session = try await w.open(w.add(paper(500)))
        await w.wait(0.5)
        #expect(w.control("Page 2") != nil)
        let clock = ContinuousClock(), start = clock.now
        session.go(to: 480)
        await w.wait(0.05)
        #expect(clock.now - start < .seconds(1))
        #expect(await eventually { w.control("Page 480") != nil })
        #expect(await w.press("Page 479"))
        #expect(session.currentPage == 479)
        await w.close()
    }

    @Test func selectedWordsAreCopied() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        let view = try #require(w.pdfView), document = try #require(view.document), page = try #require(document.page(at: 0)), next = try #require(document.page(at: 1))
        view.setCurrentSelection(document.selection(from: page, atCharacterIndex: 0, to: next, atCharacterIndex: 14), animate: false)
        let board = NSPasteboard(name: .init("ScholarLensTests-\(UUID())"))
        defer { board.releaseGlobally() }
        try General.pasteboard(is: board) { view.copy(nil) }
        let words = board.string(forType: .string)?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        #expect(words == "This is page 1. Alpha beta gamma on sheet 1. Delta epsilon zeta. This is page 2.")
        await w.close()
    }

    // MARK: Find

    @Test func findFromTheKeyboard() async throws {
        let w = try await WholeWindowHost()
        let first = try await w.add(paper(), name: "First.pdf"), second = try await w.add(paper(), name: "Second.pdf")
        let session = try await w.open(first)
        session.railTab = .document
        await w.wait()
        func stepsAreEnabled() -> Bool {
            ["Previous match", "Next match"].allSatisfy { label in
                guard let control = w.control(label) else { return false }
                return AccessibleNode(control).isEnabled
            }
        }
        // From the panel's own field.
        let composer = try #require(w.views(ComposerTextView.self).first)
        w.window.makeFirstResponder(composer)
        await w.key("f", code: 3, .command)
        #expect(!stepsAreEnabled())
        try await w.type("sheet")
        #expect(await eventually { w.shows("1 of 6") })
        #expect(stepsAreEnabled())
        for shown in ["2 of 6", "3 of 6"] { await w.key("\r", code: 36); #expect(w.shows(shown)) }
        for shown in ["2 of 6", "1 of 6"] { await w.key("\r", code: 36, .shift); #expect(w.shows(shown)) }
        for shown in ["2 of 6", "3 of 6"] { await w.key("g", code: 5, .command); #expect(w.shows(shown)) }
        for shown in ["2 of 6", "1 of 6", "6 of 6"] { await w.key("G", code: 5, [.command, .shift]); #expect(w.shows(shown)) }
        #expect(session.currentPage == 6)
        await w.key("g", code: 5, .command)
        #expect(w.shows("1 of 6") && session.currentPage == 1)
        // Again: what is there is selected.
        await w.key("f", code: 3, .command)
        #expect((w.window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 5))
        w.window.makeFirstResponder(w.pdfView)
        await w.key("f", code: 3, .command)
        #expect((w.window.firstResponder as? NSTextView)?.selectedRange() == NSRange(location: 0, length: 5))

        await w.escape()
        #expect(w.pdfView?.highlightedSelections == nil && !w.shows("1 of 6") && w.window.firstResponder === w.pdfView)
        await w.key("f", code: 3, .command)
        #expect((w.window.firstResponder as? NSTextView)?.string == "")
        try await w.type("sheet")
        try await w.open(second)
        #expect(w.pdfView?.highlightedSelections == nil && !w.shows("1 of 6"))
        await w.close()
    }

    @Test func findTakesTheKeyboardWhileTheWindowIsBusy() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        let busy = Timer.scheduledTimer(withTimeInterval: 0.035, repeats: true) { _ in usleep(30_000) }
        for _ in 0..<10 {
            await w.key("f", code: 3, .command)
            try await w.type("sheet")
            #expect(await eventually { w.shows("1 of 6") })
            await w.escape()
        }
        busy.invalidate()
        await w.close()
    }

    @Test func findingInALongDocumentLeavesTheWindowFree() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper(400)))
        await w.key("f", code: 3, .command)
        // How long the main thread was ever busy while typing and searching.
        let clock = ContinuousClock()
        var longest = Duration.zero
        let pulse = Task {
            while !Task.isCancelled {
                let start = clock.now
                try? await Task.sleep(for: .milliseconds(5))
                longest = max(longest, clock.now - start)
            }
        }
        for letter in "sheet 39" { try await w.type(String(letter)) }
        #expect(await eventually { w.shows("1 of 11") })
        pulse.cancel()
        #expect(w.session?.currentPage == 39)
        print("PERF find in 400 pages, longest pause: \(longest)")
        #expect(longest < .milliseconds(500))
        await w.close()
    }

    @Test(arguments: [1, 4]) func theCurrentMatchIsInView(scale: Int) async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        let view = try #require(w.pdfView), document = try #require(view.document)
        for _ in 0..<(scale - 1) * 5 { await w.zoom("=") }
        await w.key("f", code: 3, .command)
        try await w.type("epsilon")
        for number in 1...6 {
            #expect(await eventually { w.shows("\(number) of 6") })
            await w.wait()
            let page = try #require(document.page(at: number - 1)), range = (try #require(page.string) as NSString).range(of: "epsilon")
            let shown = view.convert(try #require(page.selection(for: range)).bounds(for: page), from: page)
            #expect(view.bounds.contains(shown), "\(number)")
            await w.key("g", code: 5, .command)
        }
        await w.close()
    }

    // MARK: Annotations

    @Test func theAddNoteButtonPlacesOneNoteOrNone() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        await w.press("Add note")
        #expect(w.overlays.allSatisfy { $0.isPlacingNote })
        await w.press("Add note")
        #expect(!w.overlays.contains { $0.isPlacingNote })
        await w.press("Add note")
        await w.click(try w.point(of: "sheet 2", page: 2))
        // Keys that would turn the page or change the window are text here.
        try await w.type("a")
        await w.key("f", code: 3)
        await w.key(right, code: 124)
        #expect(w.session?.currentPage == 1 && !w.window.isInFullScreen)
        await w.click(try w.point(of: "Delta", page: 1))
        #expect(w.annotations.count == 1 && w.annotations.first?.page == 2)
        await w.click(try w.point(of: "Alpha", page: 1))
        #expect(w.annotations.count == 1)
        await w.close()
    }

    @Test func clickingElsewhereClosesTheActions() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        try await w.select("Alpha beta")
        let bar = try #require(w.bar)
        for label in ["Highlight in yellow", "Highlight in green", "Highlight in blue", "Highlight in pink", "Comment", "Define", "Explain", "Cross-reference"] { #expect(w.control(label) != nil, "\(label)") }
        await w.click(bar.convert(CGPoint(x: 3, y: bar.bounds.midY), to: nil))
        #expect(w.bar != nil && w.pdfView?.currentSelection?.string == "Alpha beta")
        await w.click(CGPoint(x: bar.convert(bar.bounds, to: nil).midX, y: bar.convert(bar.bounds, to: nil).minY - 150))
        #expect(w.bar == nil && w.pdfView?.currentSelection?.string?.isEmpty ?? true)
        await w.close()
    }

    @Test func theSelectionStaysWhileAskingForAnExplanation() async throws {
        let w = try await WholeWindowHost()
        try await w.open(w.add(paper()))
        try await w.select("Alpha beta")
        await w.key("e", code: 14, [.command, .control])
        try await w.type("simply")
        #expect(w.pdfView?.currentSelection?.string == "Alpha beta" && w.annotations.isEmpty && w.chat.calls.isEmpty)
        w.snapshot("window-explain")
        await w.key("\r", code: 36)
        try #require(await eventually { w.chat.calls.count == 1 })
        #expect(w.chat.calls[0].request.messages.last?.content == "Briefly explain this highlighted passage: \"Alpha beta\"\n\nFocus: simply")
        await w.close()
    }

    @Test func aHighlightAsksNobodyAndMovesTheEmphasis() async throws {
        let w = try await WholeWindowHost()
        let session = try await w.open(w.add(paper()))
        session.railTab = .tutor
        for (text, key, code) in [("Alpha", "1", 18), ("epsilon", "4", 21)] as [(String, String, UInt16)] {
            try await w.select(text)
            await w.key(key, code: code, [.command, .control])
            #expect(session.railTab == .marginalia && session.activeAnnotationID == w.annotations.last?.id)
        }
        await w.wait(0.7)
        await w.click(try w.point(of: "Alpha"))
        #expect(session.activeAnnotationID == w.annotations[0].id)
        #expect(w.overlays.allSatisfy { $0.activeID == w.annotations[0].id })
        await w.wait(0.7)
        await w.click(try w.point(of: "epsilon"))
        #expect(session.activeAnnotationID == w.annotations[1].id)
        #expect(w.chat.calls.isEmpty)
        await w.close()
    }

    // MARK: The notes panel

    @Test func theNotesPanelListsOpensAndDeletes() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper(60)), other = try await w.add(paper(), name: "Other.pdf")
        let rect = PercentRect(x: 11, y: 10, width: 20, height: 2)
        w.app.setAnnotations([Annotation(kind: .highlight, page: 1, text: "elsewhere", rects: [rect])], for: other.id)
        let session = try await w.open(document)
        #expect(await w.press("Notes and chat"))
        #expect(w.shows("No annotations yet"))
        w.app.setAnnotations([
            Annotation(id: "1", kind: .highlight, page: 55, text: "far away", rects: [rect]),
            Annotation(id: "2", kind: .comment, page: 1, text: "near", rects: [rect], note: "mine"),
            Annotation(id: "3", kind: .textBox, page: 2, frame: PercentRect(x: 20, y: 20, width: 0, height: 0), note: "a box"),
            Annotation(id: "4", kind: .assistant(.define), page: 3, text: "term", rects: [rect], messages: [ChatMessage(role: .user, content: "Define"), ChatMessage(role: .assistant, content: "Done")]),
        ], for: document.id)
        await w.wait()
        let texts = w.texts()
        for text in ["4 annotations", "Yellow highlight", "Note", "Margin note", "Define", "far away", "near", "mine", "a box", "term", "2 messages"] { #expect(texts.contains { $0.contains(text) }, "\(text)") }
        let order = ["near", "a box", "term", "far away"].compactMap { text in texts.firstIndex { $0.contains(text) } }
        #expect(order.count == 4 && order == order.sorted())

        session.showAnnotation(w.annotations[0])
        await w.wait(0.6)
        #expect(session.currentPage == 55 && session.activeAnnotationID == "1")
        #expect(w.shows("Highlight") && w.shows("Page 55") && w.shows("far away") && !w.shows("a box"))
        #expect(await w.press("Show selection"))
        #expect(w.shows("far away") && w.control("Hide selection") != nil)
        session.go(to: 1)
        await w.press("Show on page")
        #expect(session.currentPage == 55)
        await w.press("Back to list")
        #expect(session.activeAnnotationID == nil && w.shows("4 annotations"))

        // Deleting the open one goes back to the list, and undo puts it back on the page too.
        session.showAnnotation(w.annotations[1])
        await w.wait(0.6)
        func marks() -> [String] { w.overlays.flatMap(\.shapes).map(\.id) }
        #expect(marks().contains("2"))
        await w.press("Delete")
        #expect(w.annotations.count == 3 && w.shows("3 annotations") && !marks().contains("2"))
        w.undo.undo()
        await w.wait()
        #expect(w.annotations.map(\.id) == ["1", "2", "3", "4"] && marks().contains("2"))

        session.activeAnnotationID = nil
        await w.wait()
        w.library.library.isWindowActive = true
        let menu = CommandCenter(app: w.app, library: w.library.library)
        #expect(w.control("Delete all annotations…") == nil && menu.isEnabled(.deleteAllAnnotations))
        menu.run(.deleteAllAnnotations)
        await w.wait()
        #expect(await w.answerDialog("Cancel"))
        #expect(w.annotations.count == 4)
        menu.run(.deleteAllAnnotations)
        await w.wait()
        #expect(await w.answerDialog("Delete all"))
        #expect(w.annotations.isEmpty)
        #expect(await w.saved(document.id).isEmpty)
        #expect(await w.saved(other.id).count == 1)
        await w.close()
    }

    @Test func aChatIsClearedOnlyWhenConfirmed() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper()), session = try await w.open(document)
        let key = ChatKey.document(document.id)
        session.railTab = .document
        await w.wait()
        #expect(w.shows("Ask questions about this document") && !w.shows("full text"))
        w.app.setChat([ChatMessage(role: .user, content: "Hello")], for: key)
        await w.wait()
        w.library.library.isWindowActive = true
        let commands = CommandCenter(app: w.app, library: w.library.library)
        let menuLabels = AccessibleNode(w.host).all.map(\.label)
        #expect(menuLabels.contains("Chat options") && commands.isEnabled(.clearChat), "\(menuLabels)")
        commands.run(.clearChat)
        await w.wait()
        #expect(await w.answerDialog("Cancel"))
        #expect(w.app.chats[key]?.count == 1)
        commands.run(.clearChat)
        await w.wait()
        #expect(await w.answerDialog("Clear chat"))
        #expect(w.app.chats[key]?.isEmpty ?? true)
        await w.app.flush()
        #expect(await w.store.load().chats[key]?.isEmpty ?? true)
        await w.close()
    }

    // MARK: Chats

    @Test func theProjectChatSaysWhatItSearches() async throws {
        let w = try await WholeWindowHost()
        let project = w.app.addProject(name: "Papers")
        try await w.add(paper(), name: "Loose.pdf")
        let session = try await w.open(w.add(paper(), project: project))
        session.railTab = .project
        await w.wait()
        #expect(w.shows("Ask questions about your documents") && w.shows("1 document"))
        let scopeLabels = AccessibleNode(w.host).all.map(\.label)
        #expect(scopeLabels.contains("Searching in “Papers”"), "\(scopeLabels)")
        await w.close()
        let loose = try #require(w.app.documents.first { $0.name == "Loose.pdf" })
        let again = try await WholeWindowHost()
        again.app.addProject(name: "Papers")
        try await again.add(paper(), name: loose.name)
        try await again.open(again.add(paper(), name: "Second.pdf")).railTab = .project
        await again.wait()
        #expect(again.shows("Searching across all documents") && again.shows("2 documents"))
        await again.close()
    }

    @Test func quotingKeepsTheDraft() async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper()), session = try await w.open(document)
        w.app.setChat([ChatMessage(role: .user, content: "Hello"), ChatMessage(role: .assistant, content: (["One line", "Two lines", "Three lines"] + (0..<60).map { "Paragraph \($0)" }).joined(separator: "\n\n"))], for: .document(document.id))
        session.railTab = .document
        await w.wait()
        let field = try #require(w.views(ComposerTextView.self).first)
        w.window.makeFirstResponder(field)
        try await w.type("my draft")
        let answer = try #require(w.views(ChatTextView.self).first { $0.string.contains("Three lines") })
        let shown = answer.visibleRect
        #expect(shown.height > 0)
        w.window.makeFirstResponder(answer)
        let range = (answer.string as NSString).range(of: "One line\nTwo lines\nThree lines")
        answer.scrollRangeToVisible(range)
        await w.wait()
        answer.setSelectedRange(range)
        await w.wait()
        #expect(w.control("Quote") != nil)
        w.snapshot("window-quote")
        // Scrolling takes the button away and leaves the selection.
        let clip = try #require(answer.enclosingScrollView?.contentView)
        clip.scroll(to: CGPoint(x: 0, y: clip.bounds.minY + 40))
        await w.wait()
        #expect(w.control("Quote") == nil && answer.selectedRange() == range)
        answer.setSelectedRange(NSRange(location: 0, length: 0))
        answer.setSelectedRange(range)
        await w.wait()
        #expect(await w.press("Quote"))
        #expect(session.pendingQuote == "One line\nTwo lines\nThree lines")
        #expect(w.window.firstResponder === field && field.string == "my draft")
        await w.key("\r", code: 36)
        try #require(await eventually { w.chat.calls.count == 1 })
        #expect(w.app.chats[.document(document.id)]?.last?.content == "> One line\n> Two lines\n> Three lines\n\nmy draft")
        #expect(await eventually { w.shows("Answering") || w.shows("Thinking") })
        await w.close()
    }

    @Test(arguments: [RailTab.marginalia, .document, .project]) func stopKeepsWhatHasArrived(tab: RailTab) async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(paper()), session = try await w.open(document)
        if tab == .marginalia {
            try await w.select("gamma")
            await w.key("l", code: 37, [.command, .control])
        } else {
            session.railTab = tab
            await w.wait()
            w.window.makeFirstResponder(w.views(ComposerTextView.self).first)
            try await w.type("Why?")
            await w.key("\r", code: 36)
        }
        try #require(await eventually { w.chat.calls.count == 1 })
        #expect(await eventually { w.shows("Answering") })
        w.chat.calls[0].feed.yield(.text("The start"))
        await w.wait()
        #expect(await w.press("Stop"))
        #expect(await eventually { w.chat.ended == 1 })
        func messages() -> [ChatMessage] {
            switch tab {
            case .document: w.app.chats[.document(document.id)] ?? []
            case .project: w.app.chats[.wholeLibrary] ?? []
            default: w.annotations.first?.messages ?? []
            }
        }
        #expect(messages().last?.content == "The start" && messages().count == 2)
        #expect(w.control("Stop") == nil && w.control("Send") != nil)
        await w.close()
    }

    @Test func aTutorSessionInThePanel() async throws {
        func step(_ text: String, _ status: String = "CONTINUE") -> ScriptedTutor.Step { .raw(tagged(text, evaluation: "hidden", status)) }
        let tutor = ScriptedTutor([step("What do you know?"), step("Good.", "DIAGNOSTIC_COMPLETE"), step("First question?"), step("Right.", "CHUNK_MASTERED"), step("Second question?"), step("The end.", "CHUNK_MASTERED")])
        let w = try await WholeWindowHost(chat: tutor)
        // 1,000 words make two sections.
        let long = try TestPDF.make((0..<10).map { page in (0..<10).map { line in (0..<10).map { "w\(page)\(line)\($0)" }.joined(separator: " ") }.joined(separator: "\n") })
        let session = try await w.open(w.add(long))
        session.railTab = .tutor
        await w.wait()
        for text in ["Pages", "Depth", "Learning goal", "Leave blank for the whole document.", "Explain why ideas work and how they relate."] { #expect(w.shows(text), "\(text)") }
        #expect(await w.press("Start session"))
        #expect(await eventually { w.shows("What do you know?") })
        await w.wait()
        #expect(w.shows("Establishing baseline…") && w.shows("Pages 1-10") && w.shows("Comprehension"))
        func answer(_ text: String) async throws {
            w.window.makeFirstResponder(w.views(ComposerTextView.self).first)
            try await w.type(text)
            await w.key("\r", code: 36)
        }
        try await answer("A little")
        #expect(await eventually { w.shows("First question?") })
        await w.wait()
        #expect(!w.shows("Establishing baseline…") && w.shows("Section 1 of 2"))
        try await answer("Because")
        #expect(await eventually { w.shows("Section mastered") })
        #expect(await eventually { w.shows("Second question?") && w.shows("Section 2 of 2") })
        await w.wait(2.8)
        #expect(!w.shows("Section mastered"))
        try await answer("So")
        #expect(await eventually { w.shows("Mastery achieved") && w.shows("all 2 sections of pages 1-10") })
        let shown = w.texts().joined(separator: "\n")
        for hidden in ["hidden", "<response>", "[Session started]", "Let's begin", "I am ready"] { #expect(!shown.contains(hidden), "\(hidden)") }
        #expect(shown.contains("What do you know?"))
        session.tutorSetup.goal = "exam"
        #expect(await w.press("New session"))
        #expect(w.shows("Leave blank for the whole document.") && session.tutorSetup.goal.isEmpty)
        await w.close()
    }

    @Test func theTutorWaitsForTheText() async throws {
        let gate = Gate(open: false)
        let w = try await WholeWindowHost(extractor: SlowExtractor(gate: gate))
        let document = try await w.add(paper())
        w.app.open(document)
        #expect(await eventually { w.session?.pageCount == 6 })
        w.session?.railTab = .tutor
        await w.wait()
        #expect(w.shows("Waiting for the document’s text…"))
        await w.press("Start session")
        #expect(w.app.tutorSessions.isEmpty)
        w.session?.railTab = .document
        await w.wait()
        #expect(w.views(ComposerTextView.self).first?.isEditable == false && w.views(ComposerTextView.self).first?.accessibilityLabel() == "Reading the document…")
        await gate.open()
        #expect(await eventually { w.views(ComposerTextView.self).first?.isEditable == true })
        await w.close()
    }
} }

private struct SlowExtractor: TextExtracting {
    let gate: Gate
    func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
        try await gate.wait()
        return try await DocumentExtractor().extract(document, at: url)
    }
}

extension WholeWindowHost {
    /// Command-plus and the like, without the pauses of `key`.
    func zoom(_ character: String) async {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: character, charactersIgnoringModifiers: character, isARepeat: false, keyCode: 0)!
        NSApp.postEvent(event, atStart: false)
        await wait(0.02)
    }

    /// Presses a button of the sheet over the window.
    func answerDialog(_ title: String) async -> Bool {
        guard await eventually({ self.window.attachedSheet != nil }), let sheet = window.attachedSheet, let content = sheet.contentView else { return false }
        func buttons(_ view: NSView) -> [NSButton] { ((view as? NSButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons) }
        guard let button = buttons(content).first(where: { $0.title == title }) else { return false }
        button.performClick(nil)
        _ = await eventually { self.window.attachedSheet == nil }
        await wait()
        return true
    }
}

/// Lends the general pasteboard's name to another one, so that a test leaves the reader's clipboard alone.
@MainActor private enum General {
    static func pasteboard(is board: NSPasteboard, during work: () -> Void) throws {
        let method = try #require(class_getClassMethod(NSPasteboard.self, #selector(getter: NSPasteboard.general)))
        let replacement: @convention(block) (AnyClass) -> NSPasteboard = { _ in board }
        let original = method_setImplementation(method, imp_implementationWithBlock(replacement))
        defer { method_setImplementation(method, original) }
        work()
    }
}
