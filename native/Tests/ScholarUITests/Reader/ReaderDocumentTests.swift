import AppKit
import Network
import PDFKit
import ScholarCore
import Synchronization
import Testing
@testable import ScholarUI

/// Documents of every kind, good and bad, in the real window.
/// They need the application's key window for themselves, so they run on their own, one suite at a time:
/// `SCHOLAR_INTERACTION=1 swift test --filter ReaderDocumentTests`
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_INTERACTION"] != nil))
struct ReaderDocumentTests {
    /// LIB-01
    @Test func everyExtensionOpensInItsViewer() async throws {
        let h = try await ReaderHost()
        let pdf = try Data(contentsOf: TestPDF.numbered(2)), deck = try Data(contentsOf: TestDeck.make([.init(title: "One")]))
        let text = Data("Some *words* here.".utf8), html = Data("<p>Some words</p>".utf8)
        for (name, data, kind) in [
            ("A.PDF", pdf, DocumentKind.pdf), ("b.txt", text, .text), ("c.md", text, .markdown), ("d.Markdown", Data("# Other".utf8), .markdown),
            ("e.html", html, .html), ("B.HTM", Data("<p>Other</p>".utf8), .html), ("g.PPTX", deck, .pptx),
        ] {
            let file = h.root.appending(path: name)
            try data.write(to: file)
            await h.library.openFiles([file])
            let document = try #require(h.app.documents.first { $0.name == name }, "\(name)")
            #expect(document.kind == kind)
            await h.until { h.isShowing(document) }
        }
        await h.close()
    }

    /// ERR-01, ERR-02, ERR-07, BUG-56
    @Test func badFilesInARowLeaveTheNextOneWorking() async throws {
        let h = try await ReaderHost()
        let junk = Data([0x50, 0x4B, 3, 4, 0, 0xFF, 1, 2]), kinds: [(String, DocumentKind)] = [("pdf", .pdf), ("pptx", .pptx), ("html", .html), ("md", .markdown), ("txt", .text)]
        var bad: [Document] = []
        for (name, kind) in kinds {
            bad.append(await h.add("empty." + name, kind, Data()))
            let missing = await h.add("missing." + name, kind, Data("x".utf8))
            try FileManager.default.removeItem(at: h.app.services.store.fileURL(for: missing))
            bad.append(missing)
        }
        bad += [await h.add("damaged.pdf", .pdf, junk), await h.add("damaged.pptx", .pptx, junk)]
        let good = [
            await h.add("good.pdf", .pdf, try Data(contentsOf: TestPDF.numbered(2))),
            await h.add("good.pptx", .pptx, try Data(contentsOf: TestDeck.make([.init(title: "One")]))),
            await h.add("good.md", .markdown, Data("Fine".utf8)),
        ]
        for (index, document) in bad.enumerated() {
            h.library.open(document.id)
            if !document.name.hasPrefix("empty") {
                #expect(await eventually { if case .failed = h.app.reader?.loading { true } else { false } }, "\(document.name)")
            }
            await h.wait(0.3)
            #expect(h.app.reader?.document.id == document.id && h.app.reader?.pageCount == 0, "\(document.name)")
            #expect(h.railWidth == 0, "no empty panel on an unreadable document")
            try h.picture("bad-" + document.name)
            await h.open(good[index % good.count])
        }
        await h.close()
    }

    /// ERR-03
    @Test func nothingIsAskedAboutAFileThatCannotBeRead() async throws {
        let h = try await ReaderHost()
        let document = await h.add("damaged.pptx", .pptx, Data("no deck".utf8))
        h.library.open(document.id)
        h.app.reader?.railTab = .document
        await h.until { if case .failed = h.app.reader?.loading { true } else { false } }
        #expect(h.app.reader?.text == nil)
        await h.until { h.views(ComposerTextView.self).first?.isEditable == false }
        #expect(h.chat.calls.isEmpty)
        await h.close()
    }

    /// A height that never settles ends the process, so getting to the end is what is tested.
    @Test(arguments: [true, false]) func everyPanelSettlesForEveryKindOfFile(hasModel: Bool) async throws {
        let h = try await ReaderHost()
        if !hasModel { h.app.updateSettings { $0.provider = .builtIn } }
        let scan = PDFDocument()
        scan.insert(PDFPage(image: NSImage(size: NSSize(width: 300, height: 400), flipped: false) { NSColor.gray.setFill(); $0.fill(); return true })!, at: 0)
        let documents = [
            await h.add("damaged.pptx", .pptx, Data("no deck".utf8)),
            await h.add("damaged.pdf", .pdf, Data("no paper".utf8)),
            await h.add("empty.html", .html, Data()),
            await h.add("A scan with a rather long name that needs more than one line.pdf", .pdf, try #require(scan.dataRepresentation())),
            await h.add("words.txt", .text, Data(String(repeating: "Some readable words. ", count: 400).utf8)),
        ]
        for document in documents {
            h.library.open(document.id)
            await h.until { h.app.reader?.document.id == document.id && h.app.reader?.loading != .loading }
            for tab in RailTab.allCases {
                h.app.reader?.railTab = tab
                await h.wait(0.12)
                for width in [900.0, 1360] {
                    h.window.setContentSize(CGSize(width: width, height: width == 900 ? 560 : 820))
                    await h.wait(0.06)
                }
            }
        }
        #expect(h.railWidth > 0)
        guard hasModel else { return await h.close() }

        // Project chat names what it could not read, above its composer.
        h.app.reader?.railTab = .project
        let chat = ProjectChat.of(nil, in: h.app)
        chat.ask("What is in these?")
        await h.until { !chat.unreadable.isEmpty }
        await h.wait()
        // The tutor offers to go on after a stop.
        h.app.reader?.railTab = .tutor
        h.app.setTutorSession(TutorSession(scope: "Page 1", scopeOutline: "", depth: .recall, learningGoal: "", chunks: ["words"], messages: [ChatMessage(role: .user, content: "Start", isHidden: true)]), for: documents[4].id)
        await h.wait()
        h.window.setContentSize(CGSize(width: 900, height: 560))
        await h.wait()
        await h.close()
    }

    /// ERR-06
    @Test func aDeletedDocumentDoesNotOpen() async throws {
        let h = try await ReaderHost()
        let kept = await h.add("kept.txt", .text, Data("Kept".utf8)), gone = await h.add("gone.txt", .text, Data("Gone".utf8))
        await h.open(gone)
        await h.open(kept)
        h.app.deleteDocument(gone.id)
        #expect(!h.library.recentDocuments.contains { $0.id == gone.id })
        h.library.open(gone.id)
        await h.wait()
        #expect(h.app.reader?.document.id == kept.id)
        let model = QuickOpenModel(app: h.app)
        model.activate(.init(id: "old", title: "gone.txt", target: .document(gone)))
        #expect(h.app.reader?.document.id == kept.id)
        await h.close()
    }

    /// ART-02
    @Test func textSizeCarriesOverUntilAnotherKindOpens() async throws {
        let h = try await ReaderHost()
        let first = await h.add("a.txt", .text, Data("First".utf8)), second = await h.add("b.md", .markdown, Data("Second".utf8))
        let deck = await h.add("c.pptx", .pptx, try Data(contentsOf: TestDeck.make([.init(title: "One")])))
        func size() async -> String { await h.js("getComputedStyle(document.body).fontSize") }
        await h.open(first)
        await h.key("=", 24, .command)
        await h.key("=", 24, .command)
        await h.until { await size() == "19.125px" }
        await h.open(second)
        await h.until { await size() == "19.125px" }
        await h.open(deck)
        await h.open(first)
        await h.until { await size() == "17px" }
        await h.close()
    }

    /// ANN-02 and KEY-07 in an article: a comment is typed, left with Escape, and written again.
    @Test func aCommentIsWrittenInTheBar() async throws {
        let h = try await ReaderHost()
        let article = await h.add("a.txt", .text, Data("Alpha beta gamma".utf8))
        await h.open(article)
        _ = await h.js("reader.select(0, 5)")
        await h.until { h.views(SelectionActionsBar.self).first?.isHidden == false }
        await h.key("n", 45, [.control, .command])
        await h.until { h.window.firstResponder is NSTextView }
        #expect(await h.painted("picked") == "Alpha", "the passage stays marked")
        await h.escape()
        #expect(h.views(SelectionActionsBar.self).first?.isHidden == false, "back to the actions")
        await h.key("n", 45, [.control, .command])
        await h.until { h.window.firstResponder is NSTextView }
        let field = try #require(h.window.firstResponder as? NSTextView)
        field.insertText("A thought", replacementRange: NSRange(location: NSNotFound, length: 0))
        field.doCommand(by: #selector(NSResponder.insertNewline))
        await h.until { h.app.annotations(for: article.id).first?.note == "A thought" }
        #expect(h.app.annotations(for: article.id).map(\.text) == ["Alpha"])
        #expect(await eventually { h.window.firstResponder is ArticleWebView })
        await h.close()
    }

    /// ART-01
    @Test func everyKindReadsTheSame() async throws {
        let h = try await ReaderHost(size: CGSize(width: 1900, height: 820))
        let words = String(repeating: "Many words to fill a line. ", count: 30)
        for (name, kind, text) in [("a.txt", DocumentKind.text, words), ("b.md", .markdown, words), ("c.html", .html, "<p>\(words)</p>"), ("d", .web, "<p>\(words)</p>")] {
            let document = await h.add(name, kind, Data(text.utf8))
            await h.open(document)
            func measure() async -> [Double] {
                await h.js("(() => { const m = document.querySelector('main').getBoundingClientRect(), s = getComputedStyle(document.querySelector('main p, main pre')); return [m.width, innerWidth, parseFloat(s.lineHeight) / parseFloat(s.fontSize), document.documentElement.scrollWidth]; })()").split(separator: ",").compactMap { Double($0) }
            }
            h.library.showsRail = false
            await h.until { await measure().first == 760 }
            let wide = await measure()
            #expect(wide[1] > 900 && abs(wide[2] - 1.6) < 0.01, "\(name) \(wide)")
            let size = h.window.frame.size
            h.window.setContentSize(CGSize(width: 900, height: 820))
            await h.until { await measure()[1] < 760 }
            let narrow = await measure()
            #expect(narrow[0] <= narrow[1] && narrow[3] <= narrow[1], "nothing is cut off: \(name) \(narrow)")
            h.window.setContentSize(size)
        }
        await h.close()
    }

    /// ANN-02 in an article. Copy is left out: it would overwrite the clipboard of whoever uses this Mac.
    @Test func everyActionWorksInAnArticle() async throws {
        let h = try await ReaderHost()
        let article = await h.add("a.txt", .text, Data("Alpha beta gamma".utf8))
        await h.open(article)
        let expected: [(String, UInt16, Annotation.Kind)] = [("1", 18, .highlight), ("2", 19, .highlight), ("3", 20, .highlight), ("4", 21, .highlight), ("l", 37, .assistant(.define)), ("r", 15, .assistant(.crossReference))]
        for (index, (key, code, kind)) in expected.enumerated() {
            _ = await h.js("reader.select(6, 10)")
            await h.until { h.views(SelectionActionsBar.self).first?.isHidden == false && h.app.reader?.selection?.text == "beta" }
            await h.key(key, code, [.control, .command])
            await h.until { h.app.annotations(for: article.id).count == index + 1 }
            #expect(h.app.annotations(for: article.id).last?.kind == kind, "\(key)")
        }
        #expect(h.app.annotations(for: article.id).prefix(4).map(\.color) == HighlightColor.allCases)
        _ = await h.js("reader.select(6, 10)")
        await h.until { h.views(SelectionActionsBar.self).first?.isHidden == false }
        await h.key("e", 14, [.control, .command])
        await h.until { h.window.firstResponder is NSTextView }
        (h.window.firstResponder as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline))
        await h.until { h.app.annotations(for: article.id).last?.kind == .assistant(.explain) }
        await h.close()
    }

    /// KEY-04
    @Test func findStepsWithReturnAndCommandG() async throws {
        let h = try await ReaderHost()
        let article = await h.add("a.txt", .text, Data("one two one two one".utf8))
        await h.open(article)
        await h.key("f", 3, .command)
        await h.until { h.window.firstResponder is NSTextView }
        (h.window.firstResponder as? NSTextView)?.insertText("one", replacementRange: NSRange(location: NSNotFound, length: 0))
        func place() async -> String { await h.js("[...(CSS.highlights.get('current') ?? [])].map(r => r.startOffset).join()") }
        await h.until { await place() == "0" }
        await h.key("\r", 36)
        await h.until { await place() == "8" }
        await h.key("\r", 36, .shift)
        await h.until { await place() == "0" }
        await h.key("g", 5, .command)
        await h.until { await place() == "8" }
        await h.key("G", 5, [.command, .shift])
        await h.until { await place() == "0" }
        await h.close()
    }

    /// PERS-02
    @Test func onlyAValidCropIsKept() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "crop-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "preferences").path
        ReaderPreferences(defaults: UserDefaults(suiteName: path)).crop = 8
        #expect(ReaderPreferences(defaults: UserDefaults(suiteName: path)).crop == 8)
        UserDefaults(suiteName: path)?.set("wide", forKey: "reader.crop")
        #expect(ReaderPreferences(defaults: UserDefaults(suiteName: path)).crop == 0)
    }

    /// URL-11: a picture that needs the network, from a server on this Mac.
    @Test func articlePicturesLoad() async throws {
        let picture = TestDeck.picture(40, 30), asked = Mutex(0)
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global())
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                if String(decoding: data ?? Data(), as: UTF8.self).hasPrefix("GET /pics/a.png") { asked.withLock { $0 += 1 } }
                let head = "HTTP/1.1 200 OK\r\nContent-Type: image/png\r\nContent-Length: \(picture.count)\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(head.utf8) + picture, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .global())
        defer { listener.cancel() }
        #expect(await eventually { listener.state == .ready })
        let port = try #require(listener.port).rawValue

        let h = try await ReaderHost()
        let site = "http://127.0.0.1:\(port)"
        let article = await h.add("Pictures", .web, Data("<p>Words <a href=\"\(site)/next\">more</a></p><img src=\"\(site)/pics/a.png\">".utf8), article: ArticleInfo(url: site + "/deep/page"))
        await h.open(article)
        await h.until { await h.js("document.querySelector('#article img').naturalWidth") == "40" }
        #expect(asked.withLock { $0 } == 1)
        #expect(await h.js("[...document.querySelectorAll('#article a')].map(a => a.href).join()").contains(site + "/next"))
        await h.close()
    }

    /// THEME-04 and THEME-05: what the reader sees, with highlights. Needs SCHOLARLENS_SNAPSHOTS.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"] != nil), arguments: [false, true])
    func themes(dark: Bool) async throws {
        let h = try await ReaderHost(dark: dark)
        let look = dark ? "dark" : "light"
        let pdf = await h.add("paper.pdf", .pdf, try Data(contentsOf: TestPDF.numbered(2)))
        h.app.setAnnotations(HighlightColor.allCases.enumerated().map { index, color in
            Annotation(id: "h\(index)", kind: .highlight, page: 1, text: "x", rects: [PercentRect(x: 10, y: 20 + Double(index) * 10, width: 50, height: 6)], color: color)
        }, for: pdf.id)
        await h.open(pdf)
        await h.wait(0.8)
        let bitmap = try #require(try h.picture("theme-pdf-\(look)"))
        let view = try #require(h.views(PDFView.self).first), page = try #require(view.currentPage)
        func color(_ x: Double, _ y: Double) -> NSColor? {
            let inPage = AnnotationGeometry(page: page).pagePoint(fromPercent: CGPoint(x: x, y: y))
            let point = view.convert(view.convert(inPage, from: page), to: nil)
            let scale = Double(bitmap.pixelsWide) / h.window.frame.width
            return bitmap.colorAt(x: Int(point.x * scale), y: Int((h.window.frame.height - point.y) * scale))?.usingColorSpace(.sRGB)
        }
        let paper = try #require(color(80, 80))
        #expect(min(paper.redComponent, paper.greenComponent, paper.blueComponent) > 0.97, "paper stays white")
        for index in HighlightColor.allCases.indices {
            let mark = try #require(color(40, 23 + Double(index) * 10))
            print("mark", look, HighlightColor.allCases[index], [mark.redComponent, mark.greenComponent, mark.blueComponent].map { Int($0 * 255) })
        }
        let article = await h.add("own-colours.html", .html, Data("<h2>Heading</h2><p style=\"color:#111;background:#fff\">Dark ink of its own</p><p><font color=\"black\">Black font</font> and <a href=\"https://a.example\">a link</a></p><p>Yellow green blue pink thread</p>".utf8))
        h.app.setAnnotations(HighlightColor.allCases.map { Annotation(id: $0.rawValue, kind: .highlight, page: 1, text: $0.rawValue, color: $0) }
            + [Annotation(id: "t", kind: .assistant(.define), page: 1, text: "thread")], for: article.id)
        await h.open(article)
        await h.until { await h.painted("pink") == "pink" }
        let colours = Set(await h.js("[...document.querySelectorAll('#article p, #article font, #article h2')].map(n => getComputedStyle(n).color).join('|')").components(separatedBy: "|"))
        #expect(colours.count == 1, "\(colours)")
        await h.wait(0.8)
        try h.picture("theme-article-\(look)")
        await h.close()
    }
}
