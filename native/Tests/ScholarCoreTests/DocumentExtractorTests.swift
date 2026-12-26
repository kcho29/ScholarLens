import Foundation
import PDFKit
import Testing
@testable import ScholarCore

struct DocumentExtractorTests {
    private func write(_ data: Data, _ ending: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + "." + ending)
        try data.write(to: url)
        return url
    }

    private func extract(_ kind: DocumentKind, _ url: URL) async throws -> ExtractedDocument {
        try await DocumentExtractor().extract(Document(name: "Test", kind: kind), at: url)
    }

    // MARK: PDF

    @Test func readsPagesAndDropsReferences() async throws {
        var pages = (1...10).map { ["Page \($0) opens here", "and   continues on a new line."] }
        pages[8] = ["Closing words.", "References", "[1] A. Author."]
        pages[9] = ["[2] B. Author."]
        let url = try PDFMaker.write(pages)
        let result = try await extract(.pdf, url)
        #expect(result.text.pages.map(\.number) == Array(1...9))
        #expect(result.text.pages[0].text == "Page 1 opens here and continues on a new line.")
        #expect(result.text.pages[8].text == "Closing words.")
    }

    @Test func aShortDocumentOpeningWithReferencesIsKept() async throws {
        let result = try await extract(.pdf, PDFMaker.write([["References available on request", "Ten years of teaching"]]))
        #expect(result.text.fullText == "References available on request Ten years of teaching")
    }

    @Test func outlineHasRealPagesAndChaptersIncludeSubsections() async throws {
        let url = try PDFMaker.write((1...12).map { "Text \($0)" }, outline: [
            .page("Introduction", 1),
            .page("Méthodes 方法", 3, [.page("Setup", 3), .init(title: " Data\n", target: "/A << /S /GoTo /D [\(PDFMaker.object(ofPage: 5)) 0 R /Fit] >>")]),
            .init(title: "Results", target: "/Dest /results"),
            .init(title: "Appendices", children: [.page("Proofs", 11)]),
            .init(title: "", target: "/A << /S /URI /URI (https://example.com) >>"),
        ], names: "/Dests << /results [\(PDFMaker.object(ofPage: 8)) 0 R /Fit] >>")
        let sections = try await extract(.pdf, url).sections
        #expect(sections == [
            .init(title: "Introduction", startPage: 1, endPage: 2, level: 0),
            .init(title: "Méthodes 方法", startPage: 3, endPage: 7, level: 0),
            .init(title: "Setup", startPage: 3, endPage: 4, level: 1),
            .init(title: "Data", startPage: 5, endPage: 7, level: 1),
            .init(title: "Results", startPage: 8, endPage: 10, level: 0),
            .init(title: "Appendices", startPage: 11, endPage: 11, level: 0),
            .init(title: "Proofs", startPage: 11, endPage: 11, level: 1),
            .init(title: "Untitled", startPage: 11, endPage: 12, level: 0),
        ])
    }

    @Test func aSectionKeepsThePageWhereTheNextStartsPartwayDown() {
        func section(_ start: Int, _ offset: Double?, level: Int = 0) -> DocumentSection {
            var section = DocumentSection(title: "S", startPage: start, endPage: start, level: level)
            section.startOffset = offset
            return section
        }
        let sections = [section(1, nil), section(3, 9), section(5, 60), section(5, 80, level: 1), section(8, nil)]
        #expect(OutlineBuilder.closeSections(sections, pageCount: 9).map(\.endPage) == [2, 5, 7, 7, 9])
    }

    @Test func headingsOnOnePageKeepTheirOwnDestinations() async throws {
        let page = PDFMaker.object(ofPage: 1)
        let file = try PDFMaker.write(["One page"], outline: [
            .init(title: "Method", target: "/Dest [\(page) 0 R /XYZ 72 594 null]"),
            .init(title: "Experiment", target: "/A << /S /GoTo /D [\(page) 0 R /XYZ 72 198 null] >>"),
            .page("Whole page", 1),
        ])
        let sections = try await extract(.pdf, file).sections
        #expect(sections.map(\.startPage) == [1, 1, 1])
        #expect(sections.map(\.startOffset) == [25, 75, nil])
    }

    @Test func theLastSectionEndsOnTheLastPageDespiteStrippedReferences() async throws {
        var pages = (1...10).map { "Text \($0)" }
        pages[7] = "References"
        let result = try await extract(.pdf, PDFMaker.write(pages, outline: [.page("All", 1)]))
        #expect(result.text.pages.count == 7)
        #expect(result.sections.map(\.endPage) == [10])
    }

    @Test func anOutlineThatContainsItselfEnds() async throws {
        // Two pages make the outline root object 8 and its first entry object 9.
        let url = try PDFMaker.write(["One", "Two"], outline: [.init(title: "Loop", target: "/First 9 0 R /Last 9 0 R /Count 1")])
        let result = try await extract(.pdf, url)
        #expect(result.text.pages.count == 2)
        #expect(result.sections.count <= 5000)
    }

    @Test func manyPDFsCanBeReadAtOnce() async throws {
        let urls = try (0..<24).map { index in try PDFMaker.write((1...15).map { "Paper \(index) page \($0)" }, outline: [.page("Start", 1)]) }
        let extractor = DocumentExtractor()
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask { (index, try await extractor.extract(Document(name: "\(index)", kind: .pdf), at: url).text.pages[14].text) }
            }
            for try await (index, text) in group { #expect(text == "Paper \(index) page 15") }
        }
    }

    @Test func findsHeadingsWithoutAnOutline() async throws {
        let url = try PDFMaker.write([
            ["A Study of Things", "1 Department of Physics", "2 Some Company", "ABSTRACT", "We study 3 things.", "1 Introduction", "Text follows here."],
            ["2 Related Work", "2.1 Early models", "9 Apples and pears", "Not a heading."],
            ["4 Results, with GPT-4", "2 Bananas"],
            ["5 Conclusion"],
        ])
        let sections = try await extract(.pdf, url).sections
        #expect(sections.map(\.title) == ["ABSTRACT", "Introduction", "Related Work", "Early models", "Results, with GPT-4", "Conclusion"])
        #expect(sections.map(\.startPage) == [1, 1, 2, 2, 3, 4])
        #expect(sections.map(\.endPage) == [1, 1, 2, 2, 3, 4])
        #expect(sections.allSatisfy { $0.isHeuristic })
    }

    @Test func aScannedPDFHasPagesButNoText() async throws {
        let result = try await extract(.pdf, PDFMaker.write([[], [], []]))
        #expect(result.text.pages.count == 3)
        #expect(!result.text.hasText)
        #expect(ContextBuilder.documentContext(result.text, query: "Which attention model?").text == "")
        #expect(ContextBuilder.projectContext([.init(id: "a", name: "Scan", text: result.text)], query: "x") == .init(text: "", unreadable: ["Scan"]))
    }

    @Test func badPDFsExplainThemselves() async throws {
        let locked = try PDFMaker.write([["Secret"]], options: [kCGPDFContextUserPassword: "pw", kCGPDFContextOwnerPassword: "owner"])
        await #expect(throws: ExtractionError.lockedPDF) { try await extract(.pdf, locked) }
        await #expect(throws: ExtractionError.emptyFile) { try await extract(.pdf, write(Data(), "pdf")) }
        await #expect(throws: ExtractionError.damagedPDF) { try await extract(.pdf, write(Data("%PDF-1.7 not really".utf8), "pdf")) }
        await #expect(throws: ExtractionError.damagedPDF) { try await extract(.pdf, write(Data("<html>".utf8), "pdf")) }
        await #expect(throws: ExtractionError.missingFile) { try await extract(.pdf, URL(filePath: "/nowhere/\(UUID().uuidString).pdf")) }
    }

    @Test func aPDFThatOnlyRestrictsCopyingCanBeRead() async throws {
        let url = try PDFMaker.write([["Readable words"]], options: [kCGPDFContextOwnerPassword: "owner", kCGPDFContextAllowsCopying: false])
        #expect(try await extract(.pdf, url).text.fullText == "Readable words")
    }

    @Test func aTruncatedPDFDoesNotCrash() async throws {
        let whole = try Data(contentsOf: PDFMaker.write((1...20).map { ["Text \($0)"] }))
        for share in [4, 2, 1] {
            _ = try? await extract(.pdf, write(whole.prefix(whole.count - whole.count / (share * 2)), "pdf"))
        }
    }

    // MARK: Spoiler Guard on a real PDF

    /// Selects with PDFKit, as the reader does, across lines, words and the page end.
    @Test func selectionsFromPDFKitNeverRevealWhatFollows() async throws {
        let lines = (0..<40).map { line in (0..<9).map { "w\(line)x\($0)" }.joined(separator: " ") + (line % 5 == 0 ? " trans-" : " eﬃcient") }
        let url = try PDFMaker.write([["First page"], lines, ["Last page secret"]])
        let text = try await extract(.pdf, url).text
        let page = try #require(PDFDocument(url: url)?.page(at: 1))
        let length = page.numberOfCharacters
        var checked = 0
        for start in stride(from: 0, to: length - 200, by: 37) {
            let before = page.selection(for: NSRange(location: 0, length: start))?.string
            for size in [5, 30, 190] {
                guard let selection = page.selection(for: NSRange(location: start, length: size))?.string, let last = selection.split(whereSeparator: \.isWhitespace).last(where: { $0.hasPrefix("w") }) else { continue }
                let context = ContextBuilder.precedingText(text, selection: selection.trimmingCharacters(in: .whitespacesAndNewlines), page: 2, before: before, limit: 100_000)
                #expect(context.hasPrefix("[Page 1]\nFirst page\n\n[Page 2]\n"))
                #expect(!context.contains("secret"))
                // The context stops at the selection's last word.
                #expect(context.split(whereSeparator: \.isWhitespace).last(where: { $0.hasPrefix("w") }) == last, "“\(selection)”")
                checked += 1
            }
        }
        #expect(checked > 100)
    }

    // MARK: Other formats

    @Test func readsTextAsWrittenAndMarkdownAsShown() async throws {
        let source = "# Title\r\n\r\nSome *text* 😀\n"
        #expect(try await extract(.text, write(Data(source.utf8), "txt")).text.fullText == source)
        #expect(try await extract(.markdown, write(Data(source.utf8), "md")).text.fullText == "Title\n\nSome text 😀")
        #expect(try await extract(.text, write(Data(), "txt")).text == DocumentText(pages: [.init(number: 1, text: "")]))
    }

    @Test func htmlAndWebGiveVisibleTextOnly() async throws {
        let html = "<!doctype html><html><head><title>T</title><style>p{}</style></head><body><article><p>One <b>bold</b>word</p><script>var secret</script><p hidden>gone</p></article></body></html>"
        for kind in [DocumentKind.html, .web] {
            #expect(try await extract(kind, write(Data(html.utf8), "html")).text.fullText == "One boldword")
        }
    }

    @Test func presentationsUseTheInjectedReader() async throws {
        let url = try write(Data([1]), "pptx")
        let expected = DocumentText(pages: [.init(number: 1, text: "Slide")])
        let extractor = DocumentExtractor(readPresentation: { _ in expected })
        #expect(try await extractor.extract(Document(name: "a", kind: .pptx), at: url).text == expected)
        await #expect(throws: NotImplemented.self) { try await extract(.pptx, url) }
    }

    @Test func realPresentationsAreRead() async throws {
        let url = try Deck.write(single: Deck.slide(Deck.shape("Attention")))
        let extractor = DocumentExtractor(readPresentation: { try PPTXParser().documentText(from: $0) })
        #expect(try await extractor.extract(Document(name: "a", kind: .pptx), at: url).text.fullText.contains("Attention"))
    }

    @Test func everyDocumentInAProjectIsRead() async throws {
        let good = try write(Data("Some notes".utf8), "txt"), bad = try write(Data("junk".utf8), "pdf")
        let documents = (0..<9).map { Document(id: "\($0)", name: "Doc \($0)", kind: $0 == 4 ? .pdf : .text) }
        let steps = Steps()
        let sources = try await DocumentExtractor().sources(for: documents, at: { $0.kind == .pdf ? bad : good }, lastReadPages: ["2": 7]) { done, total in await steps.add(done, total) }
        #expect(sources.map(\.id) == documents.map(\.id))
        #expect(sources.map(\.text.hasText) == documents.map { $0.kind == .text })
        #expect(sources[2].lastReadPage == 7 && sources[3].lastReadPage == nil)
        #expect(await steps.seen == Array(1...9))
        #expect(ContextBuilder.projectContext(sources, query: "notes").unreadable == ["Doc 4"])
        #expect(try await DocumentExtractor().sources(for: [], at: { _ in good }).isEmpty)
    }

    private actor Steps {
        private(set) var seen: [Int] = []
        func add(_ done: Int, _ total: Int) { if total == 9 { seen.append(done) } }
    }

    // MARK: Caching and cancellation

    /// Counts reads, and holds each one until it is released or cancelled.
    private actor Gate {
        private(set) var reads = 0
        private(set) var cancelled = 0
        private var isOpen = false
        func open() { isOpen = true }
        func read() async throws -> DocumentText {
            reads += 1
            while !isOpen {
                do { try await Task.sleep(for: .milliseconds(5)) } catch {
                    cancelled += 1
                    throw error
                }
            }
            return DocumentText(pages: [.init(number: 1, text: "read \(reads)")])
        }
    }

    private func wait(until condition: () async -> Bool) async throws {
        for _ in 0..<400 where await !condition() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(await condition())
    }

    @Test func readsOnceUntilTheFileChanges() async throws {
        let gate = Gate(), url = try write(Data([1]), "pptx"), document = Document(name: "a", kind: .pptx)
        let extractor = DocumentExtractor(readPresentation: { _ in try await gate.read() })
        async let first = extractor.extract(document, at: url)
        async let second = extractor.extract(document, at: url)
        try await wait { await gate.reads == 1 }
        await gate.open()
        let texts = try await [first.text.fullText, second.text.fullText]
        #expect(texts == ["read 1", "read 1"])
        #expect(try await extractor.extract(document, at: url).text.fullText == "read 1")
        #expect(await extractor.cached(document.id)?.text.fullText == "read 1")

        try Data([1, 2]).write(to: url)
        #expect(try await extractor.extract(document, at: url).text.fullText == "read 2")
        await extractor.forget(document.id)
        #expect(await extractor.cached(document.id) == nil)
        #expect(try await extractor.extract(document, at: url).text.fullText == "read 3")
    }

    @Test func workStopsOnlyWhenEveryCallerCancels() async throws {
        let gate = Gate(), url = try write(Data([1]), "pptx"), document = Document(name: "a", kind: .pptx)
        let extractor = DocumentExtractor(readPresentation: { _ in try await gate.read() })
        let one = Task { try await extractor.extract(document, at: url) }
        let two = Task { try await extractor.extract(document, at: url) }
        try await wait { await extractor.waiting(for: document.id) == 2 }
        one.cancel()
        try await wait { await extractor.waiting(for: document.id) == 1 }
        #expect(await gate.cancelled == 0)
        two.cancel()
        try await wait { await gate.cancelled == 1 }
        await #expect(throws: CancellationError.self) { try await one.value }
        await #expect(throws: CancellationError.self) { try await two.value }
        // A new request starts again.
        await gate.open()
        #expect(try await extractor.extract(document, at: url).text.fullText == "read 2")
    }

    @Test func failuresAreNotCached() async throws {
        let url = try write(Data("junk".utf8), "pdf"), extractor = DocumentExtractor(), document = Document(name: "a", kind: .pdf)
        await #expect(throws: ExtractionError.damagedPDF) { try await extractor.extract(document, at: url) }
        try FileManager.default.removeItem(at: url)
        try FileManager.default.copyItem(at: PDFMaker.write([["Fixed"]]), to: url)
        #expect(try await extractor.extract(document, at: url).text.fullText == "Fixed")
    }

    @Test func aLongPDFIsQuickAndCancellable() async throws {
        let line = "Attention networks map a query and a set of key value pairs to an output vector here"
        let url = try PDFMaker.write((1...300).map { page in (0..<48).map { "\(page).\($0) \(line)" } })
        let extractor = DocumentExtractor(), document = Document(name: "Long", kind: .pdf), clock = ContinuousClock()

        let start = clock.now
        let cancelled = Task { try await extractor.extract(document, at: url) }
        try await Task.sleep(for: .milliseconds(20))
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        let stopped = clock.now - start

        var result: ExtractedDocument?
        let first = try await clock.measure { result = try await extractor.extract(document, at: url) }
        let second = try await clock.measure { _ = try await extractor.extract(document, at: url) }
        let text = try #require(result?.text)
        #expect(text.pages.count == 300)
        var context = ""
        let search = clock.measure { context = ContextBuilder.documentContext(text, query: "How do attention networks use query vectors?").text }
        #expect(!context.isEmpty)
        print("300 pages, \(text.fullText.count) characters: read \(first), cached \(second), cancelled after \(stopped), context \(search)")
        #expect(first < .seconds(30))
    }
}
