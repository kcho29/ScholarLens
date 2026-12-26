import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite(.serialized) struct WebFeaturesIntegrationTests {
    @Test func kindFilterSlicesMixedFormatLibraryAndMatchesFormatKeywords() async throws {
        let model = AppModel(services: .stub())
        await model.load()
        let library = LibraryModel(app: model, defaults: UserDefaults(suiteName: "WebFeaturesIntegrationTests-\(UUID().uuidString)")!)
        await library.start()

        let pdf = Document(name: "attention.pdf", kind: .pdf)
        let deck = Document(name: "lecture1.pptx", kind: .pptx)
        let web = Document(name: "Transformer Explained", kind: .web, article: ArticleInfo(url: "https://distill.pub/post", byline: "A. Author", siteName: "Distill"))
        let md = Document(name: "notes.md", kind: .markdown)
        for doc in [pdf, deck, web, md] {
            #expect(await model.addDocument(doc, data: Data("sample".utf8)))
        }
        library.refreshRows()

        #expect(library.rows.count == 4)
        #expect(library.availableKindFilters.map(\.filter) == [.all, .pdf, .slides, .web, .notes])
        #expect(library.availableKindFilters.first { $0.filter == .slides }?.count == 1)

        library.kindFilter = .slides
        library.refreshRows()
        #expect(library.rows.map(\.id) == [deck.id])

        library.kindFilter = .web
        library.refreshRows()
        #expect(library.rows.map(\.id) == [web.id])

        library.kindFilter = .notes
        library.refreshRows()
        #expect(library.rows.map(\.id) == [md.id])

        // Searching by format label or badge finds presentations and web articles.
        library.kindFilter = .all
        library.query = "pptx"
        library.refreshRows()
        #expect(library.rows.map(\.id) == [deck.id])

        library.query = "web"
        library.refreshRows()
        #expect(library.rows.map(\.id) == [web.id])

        // Changing scope clears active format filter.
        library.kindFilter = .slides
        library.scope = .unfiled
        #expect(library.kindFilter == .all)
    }

    @Test func slidesPublishPerSlideOutlineSectionsAndNavigate() async throws {
        let model = AppModel(services: .stub())
        await model.load()
        let url = try TestDeck.make([
            .init(title: "Introduction", paragraphs: ["Welcome"]),
            .init(paragraphs: ["Untitled body slide"]),
            .init(title: "Results", paragraphs: ["Latency dropped 4x"], notes: "Highlight the baseline."),
        ])
        let document = Document(name: "talk.pptx", kind: .pptx)
        #expect(await model.addDocument(document, data: Data()))
        let session = ReaderSession(document: document, fileURL: url, page: 1)
        let slides = SlidesController(session: session, model: model)
        await slides.open()
        defer { slides.close() }

        #expect(session.sections.map(\.title) == ["Introduction", "Slide 2", "Results"])
        #expect(session.sections.map(\.startPage) == [1, 2, 3])
        #expect(session.currentSection == 0)

        session.go(toSection: 2)
        if let target = session.navigation?.page { slides.go(to: target) }
        #expect(slides.number == 3)
        #expect(session.currentSection == 2)
    }

    @Test func webArticlePublishesSidebarOutlineAndUsesAstryxStoneCSS() async throws {
        let info = ArticleInfo(url: "https://example.org/essay", byline: "Grace Reader", siteName: "Example Journal")
        let html = "<p>Intro paragraph.</p><h2>Architecture</h2><p>Details here.</p><h3>Attention</h3><p>More text.</p>"
        let fixture = try await ArticleFixture(html, .web, info: info)
        defer { fixture.close() }

        #expect(fixture.session.sections.map(\.title) == ["An article", "Architecture", "Attention"])
        #expect(fixture.session.sections.map(\.level) == [0, 1, 2])
        #expect(fixture.session.onSectionSelect != nil)

        let surfaceVar = await fixture.js("getComputedStyle(document.documentElement).getPropertyValue('--surface').trim()")
        let inkVar = await fixture.js("getComputedStyle(document.documentElement).getPropertyValue('--ink').trim()")
        #expect(!surfaceVar.isEmpty && !inkVar.isEmpty)
        let actual = try #require(fixture.article.canvas.webView.underPageBackgroundColor.usingColorSpace(.sRGB))
        var expected: NSColor?
        fixture.article.canvas.webView.effectiveAppearance.performAsCurrentDrawingAppearance {
            expected = NSColor.sheet.usingColorSpace(.sRGB)
        }
        let target = try #require(expected)
        #expect(abs(actual.redComponent - target.redComponent) < 0.02)
        #expect(abs(actual.greenComponent - target.greenComponent) < 0.02)
        #expect(abs(actual.blueComponent - target.blueComponent) < 0.02)
    }
}
