import CryptoKit
import Foundation
import Testing
@testable import ScholarCore

/// Compares against results of the web app's own code; see `Fixtures/Retrieval/generate.mjs`.
struct WebParityTests {
    let web = Fixture.shared

    @Test func relevantPages() {
        // The web app sent a blank page 1 alone when nothing else matched.
        for item in web.relevantPages where item.output != "[Page 1]\n" && !leavesOutTheBestPage(item.document, item.query, limit: item.limit) {
            let text = web.text(item.document), found = ContextBuilder.relevantPages(text, query: item.query, limit: item.limit).text
            // Without a keyword the web app sent the opening pages and did not say which they were.
            if text.pages.count > 1, item.output == Fixture.shortened(UTF16Text(text.webFullText).prefix(item.limit).string) {
                #expect(found.hasPrefix("[Page ") && found.utf16.count <= item.limit)
                continue
            }
            expectSame(found, item.output, "\(item.document) \(item.query)")
        }
    }

    @Test func sectionTextAndDocumentChat() {
        for item in web.sectionText { expectSame(ContextBuilder.sectionText(web.text(item.document), sections: item.sections), item.output) }
        // The web app sent only a label for sections without text.
        for item in web.documentChat where item.output.utf16.count > 10 && !(item.sections.isEmpty && leavesOutTheBestPage(item.document, item.query ?? "", limit: 8000)) {
            expectSame(ContextBuilder.documentContext(web.text(item.document), sections: item.sections, query: item.query ?? "").text, item.output)
        }
    }

    /// The web app then sent the first page and not the one with the answer. The Mac app sends that one, and the
    /// start of the first; see `theBestPageIsNeverLeftOut`.
    private func leavesOutTheBestPage(_ document: Int, _ query: String, limit: Int) -> Bool {
        let pages = web.text(document).pages
        // Only the one document with full pages has pages that do not fit together.
        return document == 1 && !ContextBuilder.relevantPages(DocumentText(pages: pages), query: query, limit: limit).text.contains(pages[0].text)
    }

    @Test func precedingText() {
        var identical = 0
        for item in web.preceding {
            let actual = ContextBuilder.precedingText(web.text(item.document), selection: item.selection, page: item.page, limit: item.limit)
            // Punctuation is ignored when matching, so "7]" may match an earlier "7" and stop sooner. Never later.
            if Array(Fixture.shortened(actual).utf16) == Array(item.output.utf16) { identical += 1 }
            #expect(UTF16Text(actual).count <= Fixture.length(item.output), "“\(item.selection)”")
        }
        #expect(identical * 100 >= web.preceding.count * 90, "\(identical) of \(web.preceding.count)")
        for item in web.marginalia where item.selection.count > 30 {
            expectSame(ContextBuilder.spoilerSafeContext(web.text(item.document), selection: item.selection, page: item.page), item.output)
        }
    }

    @Test func surroundingContext() {
        for item in web.surrounding {
            expectSame(ContextBuilder.surroundingContext(web.text(item.document).webFullText, selection: item.selection, radius: item.radius), item.output)
        }
    }

    @Test func scopesChunksAndOutline() throws {
        for item in web.scopes {
            let text = web.text(item.document), last = text.pages.count
            // Pages past the end and scopes without a number are refused; see PageScopeTests.
            guard item.startPage <= last, item.scope != "the introduction" else { continue }
            #expect(try PageScope.pages(for: item.scope, in: text) == IndexSet(item.startPage...min(item.endPage, last)), "\(item.scope)")
        }
        for item in web.chunks where item.start <= item.end {
            let text = web.text(item.document)
            let chunks = ContextBuilder.chunks(text, pages: IndexSet(item.start...item.end), size: item.size, overlap: item.overlap)
            #expect(chunks.map(Fixture.shortened) == item.output)
            expectSame(ContextBuilder.scopeOutline(text, pages: IndexSet(item.start...item.end), maxWords: item.size), item.outline)
        }
    }

    @Test func crossDocumentSearch() {
        for item in web.search {
            let matches = DocumentSearch.search(item.query, in: web.sources(item.ids), maxResults: item.maxResults, windowSize: item.windowSize)
            #expect(matches.map(\.documentID) == item.results.map(\.pdfId))
            #expect(matches.map(\.page) == item.results.map(\.pageNum))
            #expect(matches.map(\.score) == item.results.map(\.score))
            #expect(matches.map(\.keywords) == item.results.map(\.matchedKeywords))
            #expect(matches.map { Fixture.shortened($0.text) } == item.results.map(\.text))
            expectSame(DocumentSearch.format(matches), item.formatted)
        }
    }

    @Test func projectChatBudget() {
        for item in web.project {
            // The Mac app adds page numbers, which take a little of the space of documents that are cut.
            let sources = web.sources(item.ids)
            guard sources.allSatisfy({ UTF16Text($0.text.webFullText).count < 20_000 / sources.count - 20 * $0.text.pages.count }) else { continue }
            let text = ContextBuilder.projectContext(sources, query: item.query).text
            expectSame(text.replacing(#/\[Page \d+\]\n/#, with: ""), item.output)
        }
    }

    @Test func referenceStripping() {
        for item in web.references {
            let pages = item.pages.enumerated().map { DocumentText.Page(number: $0.offset + 1, text: $0.element) }
            let kept = References.strip(from: pages, pageCount: pages.count).map { DocumentText.Page(number: $0.number, text: UTF16Text($0.text).collapsingWhitespace().string) }
            #expect(kept.map(\.number) == item.output.pages.map(\.pageNum))
            #expect(kept.map(\.text) == item.output.pages.map(\.text))
        }
    }

    @Test func headingsAndEndPages() {
        for item in web.headings {
            let headings = HeadingDetector.headings(in: HeadingDetector.lines(in: item.pages.map { .init(number: $0.pageNum, text: $0.text) }))
            let closed = OutlineBuilder.closeSections(headings, pageCount: item.pages.count)
            #expect(closed == item.output.map { DocumentSection(title: $0.title, startPage: $0.startPage, endPage: $0.endPage, level: $0.level, isHeuristic: true) })
        }
        for item in web.outlines {
            let sections = item.starts.map { DocumentSection(title: "S\($0)", startPage: $0, endPage: $0, level: 0) }
            #expect(OutlineBuilder.closeSections(sections, pageCount: item.pageCount).map(\.endPage) == item.output.map(\.endPage))
        }
    }

    /// Compares code units, because Swift treats differently encoded accents as equal.
    private func expectSame(_ actual: String, _ expected: String, _ comment: String = "", at location: SourceLocation = #_sourceLocation) {
        #expect(Array(Fixture.shortened(actual).utf16) == Array(expected.utf16), "\(comment)\n\(actual.suffix(300))", sourceLocation: location)
    }
}

struct Fixture: Decodable, Sendable {
    struct Page: Decodable { var pageNum: Int; var text: String }
    struct Text: Decodable { var pages: [Page] }
    struct Section: Decodable { var title: String; var startPage, endPage, level: Int }
    struct Relevant: Decodable { var document: Int; var query: String; var limit: Int; var output: String }
    struct Sections: Decodable {
        var document: Int; var ranges: [[Int]]; var query: String?; var output: String
        var sections: [DocumentSection] { ranges.map { DocumentSection(title: "", startPage: $0[0], endPage: $0[1], level: 0) } }
    }
    struct Preceding: Decodable { var document, page: Int; var selection: String; var limit: Int; var output: String }
    struct Marginalia: Decodable { var document, page: Int; var selection, output: String }
    struct Surrounding: Decodable { var document: Int; var selection: String; var radius: Int; var output: String }
    struct Scope: Decodable { var document: Int; var scope: String; var startPage, endPage: Int }
    struct Chunks: Decodable { var document, start, end, size, overlap: Int; var output: [String]; var outline: String }
    struct Result: Decodable { var pdfId: String; var pageNum: Int; var text: String; var score: Double; var matchedKeywords: [String] }
    struct Search: Decodable { var query: String; var ids: [Int]; var maxResults, windowSize: Int; var results: [Result]; var formatted: String }
    struct Project: Decodable { var query: String; var ids: [Int]; var output: String }
    struct References: Decodable { var pages: [String]; var output: Text }
    struct Headings: Decodable { var pages: [Page]; var output: [Section] }
    struct Outline: Decodable { var starts: [Int]; var pageCount: Int; var output: [Section] }

    var documents: [Text]
    var relevantPages: [Relevant]
    var sectionText, documentChat: [Sections]
    var preceding: [Preceding]
    var marginalia: [Marginalia]
    var surrounding: [Surrounding]
    var scopes: [Scope]
    var chunks: [Chunks]
    var search: [Search]
    var project: [Project]
    var references: [References]
    var headings: [Headings]
    var outlines: [Outline]

    static let folder = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Fixtures/Retrieval")
    static let shared: Fixture = {
        do { return try JSONDecoder().decode(Fixture.self, from: Data(contentsOf: folder.appending(path: "expected.json"))) }
        catch { fatalError("Run generate.mjs first: \(error)") }
    }()

    func text(_ index: Int) -> DocumentText { DocumentText(pages: documents[index].pages.map { .init(number: $0.pageNum, text: $0.text) }) }
    func sources(_ ids: [Int]) -> [DocumentSearch.Source] { ids.map { .init(id: "\($0)", name: "Paper \($0).pdf", text: text($0)) } }

    /// The length of a result that may have been shortened.
    static func length(_ value: String) -> Int {
        value.hasPrefix("sha256:") ? Int(value.split(separator: ":")[1]) ?? 0 : value.utf16.count
    }

    /// The same shortening `generate.mjs` applies to long results.
    static func shortened(_ value: String) -> String {
        guard value.utf16.count > 320 else { return value }
        return "sha256:\(value.utf16.count):" + SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
