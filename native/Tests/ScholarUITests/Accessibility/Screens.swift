import AppKit
import Foundation
import ScholarCore
import SwiftUI
@testable import ScholarUI

/// Every screen of the app with something on it, for checks that must hold everywhere.
@MainActor enum Screens {
    struct Screen {
        var name: String
        var view: AnyView
        var width: CGFloat
        var height: CGFloat
        /// Keeps alive what the view only borrows, and ends it.
        var close: () -> Void = {}
    }

    nonisolated static let names = [
        "library", "library-importing", "library-empty", "library-sidebar", "reader-documents", "reader-contents", "reader-pages", "link",
        "pdf", "pdf-locked", "pdf-failed", "slides", "article",
        "notes", "notes-empty", "note", "note-editing", "thread", "document-chat", "document-chat-answering", "project-chat", "tutor-form", "tutor", "tutor-done", "setup",
        "settings-general", "settings-models", "settings-server", "settings-gemini", "settings-library", "settings-imported",
        "quick-open", "selection", "selection-comment", "sections", "citation",
    ]

    static func make(_ name: String) async throws -> Screen {
        switch name {
        case let name where name.hasPrefix("library") || name.hasPrefix("reader-") || name == "link": try await library(name)
        case let name where name.hasPrefix("pdf"): try await pdf(name)
        case "slides": try await slides()
        case "article": try await article()
        case "notes", "notes-empty", "note", "note-editing", "thread", "setup": await notes(name)
        case "document-chat", "document-chat-answering", "project-chat": try await chat(name)
        case "tutor-form", "tutor", "tutor-done": try await tutor(name)
        case let name where name.hasPrefix("settings"): try await settings(name)
        case "quick-open": try await quickOpen()
        case "selection", "selection-comment":
            Screen(name: name, view: AnyView(SelectionActionsView(state: .init(input: name == "selection" ? nil : .comment), perform: { _ in }, dismiss: {}).padding()), width: 560, height: 160)
        case "sections":
            Screen(name: name, view: AnyView(SectionList(sections: outline, chosen: .constant([1]))), width: 320, height: 200)
        default:
            Screen(name: name, view: AnyView(PeekView(content: PeekContent(title: "References", entries: [ReferenceEntry(number: 3, text: "Bahdanau, D. Neural machine translation.", page: 9), ReferenceEntry(number: 4, text: "Kingma, D. Adam.", page: 9)], page: 9), goToPage: {})), width: 380, height: 160)
        }
    }

    private static let outline = [
        DocumentSection(title: "Introduction", startPage: 1, endPage: 1, level: 0, isHeuristic: true),
        DocumentSection(title: "Model architecture", startPage: 2, endPage: 6, level: 0, isHeuristic: true),
    ]

    private static func library(_ name: String) async throws -> Screen {
        var snapshot = LibrarySnapshot()
        if name != "library-empty" {
            snapshot.projects = [Project(id: "p", name: "Attention and memory"), Project(id: "q", name: "Reading group", folderPath: "/tmp/Reading group")]
            snapshot.documents = [Document(id: "a", name: "Attention Is All You Need.pdf", kind: .pdf, projectID: "p"), Document(id: "b", name: "Momentum", kind: .web), Document(id: "c", name: "Week 4.pptx", kind: .pptx, projectID: "p")]
            snapshot.readingPositions = ["a": 3]
        }
        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        await f.library.start()
        f.library.selection = ["a"]
        if name == "library-importing" { f.library.progress = .init(done: 2, total: 9) }
        if name.hasPrefix("reader-") {
            f.library.open("a")
            f.app.reader?.pageCount = 3
            f.app.reader?.thumbnail = { _ in nil }
            f.library.readerTab = name == "reader-documents" ? .documents : name == "reader-contents" ? .contents : .pages
            // After the stub reader has finished with its empty answer.
            _ = await eventually { f.app.reader?.loading != .loading }
            f.app.reader?.finishLoading(.init(text: .init(pages: []), sections: outline))
        }
        let isSidebar = name.hasPrefix("reader-") || name == "library-sidebar"
        let content = name == "link" ? AnyView(LinkSheet(destination: .init())) : isSidebar ? AnyView(SidebarView()) : AnyView(LibraryView())
        return Screen(name: name, view: AnyView(content.environment(f.app).environment(f.library)), width: isSidebar ? 280 : name == "link" ? 460 : 860, height: 440) { _ = f }
    }

    private static func pdf(_ name: String) async throws -> Screen {
        let model = AppModel(services: .stub())
        await model.load()
        let document = Document(id: "d", name: "Paper.pdf", kind: .pdf)
        await model.addDocument(document, data: Data())
        let url = name == "pdf-failed" ? try TestDeck.raw(Data("x".utf8))
            : name == "pdf-locked" ? try TestPDF.edit(TestPDF.numbered(2), options: [.userPasswordOption: "x", .ownerPasswordOption: "y"]) { _ in }
            : try TestPDF.numbered(6)
        model.setAnnotations([
            Annotation(id: "h", kind: .highlight, page: 1, text: "This is page 1.", rects: [PercentRect(x: 10, y: 8, width: 20, height: 2)]),
            Annotation(id: "n", kind: .textBox, page: 1, frame: PercentRect(x: 50, y: 50, width: 20, height: 10), note: "Remember this"),
        ], for: "d")
        let session = ReaderSession(document: document, fileURL: url, page: 2)
        let reader = PDFReaderController(session: session, model: model, preferences: .none)
        await reader.open()
        if name == "pdf" {
            reader.showFind()
            reader.find.query = "page"
            await reader.find.finished()
        }
        return Screen(name: name, view: AnyView(VStack(spacing: 0) {
            // In a window these are in its toolbar. This is their row for full screen.
            ReaderBar { ReaderControls(reader: reader, showsView: .constant(false), isCompact: true) }
            PDFReaderContent(reader: reader, session: session)
        }.environment(model)), width: 860, height: 600) { reader.close() }
    }

    private static func slides() async throws -> Screen {
        let model = AppModel(services: .stub())
        await model.load()
        let url = try TestDeck.make([.init(title: "Results", paragraphs: ["Cost fell"], pictures: [TestDeck.picture(320, 180), Data("junk".utf8)], notes: "Say hello"), .init(title: "Two")])
        let session = ReaderSession(document: Document(name: "Week 4.pptx", kind: .pptx), fileURL: url, page: 1)
        let slides = SlidesController(session: session, model: model)
        await slides.open()
        await slides.picturesLoaded()
        return Screen(name: "slides", view: AnyView(VStack(spacing: 0) {
            ReaderBar { SlideControls(slides: slides) }
            SlidesContent(slides: slides, session: session)
        }.environment(model)), width: 860, height: 640) { slides.close() }
    }

    private static func article() async throws -> Screen {
        let info = ArticleInfo(url: "https://distill.pub/2017/momentum", siteName: "Distill")
        let f = try await ArticleFixture("<h2>One</h2><p>Text</p><h2>Two</h2><p>More</p>", .web, info: info)
        return Screen(name: "article", view: AnyView(VStack(spacing: 0) {
            ReaderBar { ArticleControls(article: f.article) }
            ArticleContentView(article: f.article)
        }.environment(f.model)), width: 860, height: 500) { f.close() }
    }

    private static func notes(_ name: String) async -> Screen {
        let m = await Marginalia(engine: FakeEngine(.notInstalled, catalog: [.small, .large]))
        if name != "notes-empty" {
            m.create(.highlight(.yellow), "a highlighted passage", page: 1)
            let note = m.create(.comment("My own remark"), "a passage with a remark")
            let thread = m.create(.define, "bank")
            _ = await m.requests(1)
            m.chat.calls.first?.feed.yield(.text("A **bank** is a lender, see page 2."))
            m.chat.calls.first?.feed.finish()
            _ = await eventually { !m.reply(thread).isActive }
            if name == "notes" { m.session.activeAnnotationID = nil }
            if name == "note" || name == "note-editing" { m.session.activeAnnotationID = note }
            if name == "note-editing", let annotation = m.thread(note) { m.app.marginalia.beginNoteEdit(of: annotation, with: m.editor) }
            if name == "thread" || name == "setup" { m.session.activeAnnotationID = thread }
            if name == "thread" { m.session.pendingQuote = "a lender" }
        }
        if name == "setup" { m.app.updateSettings { $0.provider = .builtIn } }
        await m.app.modelManager.start()
        return Screen(name: name, view: AnyView(RailView(session: m.session).environment(m.app)), width: 340, height: 640) { _ = m }
    }

    private static func chat(_ name: String) async throws -> Screen {
        let f = await ChatFixture(), p = f.app.addProject(name: "Attention and memory")
        let a = await f.add("Attention Is All You Need.pdf", ["one", "two"], sections: outline, project: p)
        await f.add("Scan.pdf", nil, kind: .pdf, project: p)
        let session = await f.open(a)
        let history = [ChatMessage(role: .user, content: "How does attention scale?"), ChatMessage(role: .assistant, content: "It divides by $\\sqrt{d_k}$, as page 1 says.\n\n```\nq @ k\n```\n\n| A | B |\n|--|--|\n| 1 | 2 |")]
        session.railTab = name == "project-chat" ? .project : .document
        for key in [DocumentChat.of(a.id, in: f.app).key, ProjectChat.of(p.id, in: f.app).key] { f.app.setChat(history, for: key) }
        if name == "document-chat-answering" { DocumentChat.of(a.id, in: f.app).ask("And memory?", in: session) }
        await f.app.modelManager.start()
        return Screen(name: name, view: AnyView(RailView(session: session).environment(f.app)), width: 340, height: 640) { f.app.conversations.stopAll() }
    }

    private static func tutor(_ name: String) async throws -> Screen {
        let f = await TutorFixture([.raw(tagged("What does attention compute?"))], sections: outline)
        f.reader.railTab = .tutor
        if name != "tutor-form" {
            try f.start()
            await f.settled()
            if name == "tutor-done", var session = f.session {
                session.phase = .completed
                session.isActive = false
                f.model.setTutorSession(session, for: f.document.id)
            }
        }
        return Screen(name: name, view: AnyView(RailView(session: f.reader).environment(f.model)), width: 340, height: 640) { f.model.conversations.stopAll() }
    }

    private static func settings(_ name: String) async throws -> Screen {
        let engine = FakeEngine(.stopped, models: [.gemma, .qwen], catalog: [.small, .large])
        let app = await makeApp(engine: engine, tunnel: FakeTunnel(failure: "Permission denied"), chat: FakeChat(failure: "Nothing answered.")) {
            $0.provider = name == "settings-server" ? .endpoint : name == "settings-gemini" ? .gemini : .builtIn
            $0.tunnel.isEnabled = name == "settings-server"
            $0.tunnel.host = "gpu.local"
            $0.tunnel.user = "me"
        }
        app.settingsEditor.start()
        await app.modelManager.start()
        if name == "settings-imported" {
            let web = try makeWebLibrary(), done = WebLibraryImport()
            await done.start(web, into: app)
            return Screen(name: name, view: AnyView(LibrarySettings(webImport: done).environment(app)), width: 580, height: 580) { try? FileManager.default.removeItem(at: web) }
        }
        app.settingsEditor.tab = name == "settings-general" ? .general : name == "settings-library" ? .library : .models
        if name == "settings-server" || name == "settings-gemini" { app.settingsEditor.testConnection() }
        return Screen(name: name, view: AnyView(SettingsView(height: name == "settings-server" ? 1000 : 600).environment(app)), width: 600, height: name == "settings-server" ? 1000 : 600)
    }

    private static func quickOpen() async throws -> Screen {
        let f = try LibraryFixture()
        await f.library.start()
        await f.app.addDocument(Document(id: "a", name: "Attention.pdf", kind: .pdf), data: Data("a".utf8))
        f.app.quickOpen.recentDocuments = { f.library.recentDocuments }
        f.app.quickOpen.registry.add(UUID()) { AppQuickCommands.all(app: f.app, library: f.library) {} }
        f.app.quickOpen.present()
        return Screen(name: "quick-open", view: AnyView(QuickOpenView(model: f.app.quickOpen)), width: QuickOpenView.width, height: 440) { f.app.quickOpen.dismiss() }
    }
}
