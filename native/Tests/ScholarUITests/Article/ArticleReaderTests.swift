import AppKit
import ScholarCore
import SwiftUI
import Testing
import WebKit
@testable import ScholarUI

@MainActor @Suite(.serialized) struct ArticleReaderTests {
    // MARK: Formats

    @Test(arguments: ["<body style='visibility: hidden'>", "<body hidden>", "<html style='display:none'><body>"])
    func aPageHiddenUntilItsScriptRunsIsShown(start: String) async throws {
        let f = try await ArticleFixture(start + "<p>Hello there</p><p hidden>Secret</p></body></html>", .html)
        #expect(f.article.phase == .ready)
        #expect(await f.js("document.body.innerText").contains("Hello there"))
        #expect(await !f.js("document.body.innerText").contains("Secret"))
        #expect(HTMLText.visibleText(start + "<p>Hello there</p><p hidden>Secret</p>") == "Hello there")
        f.close()
    }

    @Test func webArticleStartsWithItsSource() async throws {
        let info = ArticleInfo(url: "https://news.example/story", byline: "Ada Writer", siteName: "Example News")
        let f = try await ArticleFixture("<p>First words with a <a href=\"https://other.example/\">link</a>.</p><h2>Later</h2><p>More.</p>", .web, info: info)
        defer { f.close() }
        #expect(f.article.phase == .ready)
        #expect(await f.text() == "An article\n\nAda Writer · Example News\n\nFirst words with a link.\n\nLater\n\nMore.")
        #expect(await f.js("document.querySelector('header.source a').href") == "https://news.example/story")
        #expect(f.article.siteName == "Example News" && f.article.originalURL?.absoluteString == "https://news.example/story")
        #expect(f.article.headings.map(\.title) == ["An article", "Later"])
        #expect(f.session.pageCount == 1 && f.session.currentPage == 1)
    }

    @Test(arguments: [
        (ArticleInfo(url: "https://a.example/x", byline: nil, siteName: "Site"), "Site"),
        (ArticleInfo(url: "https://a.example/x", byline: "By", siteName: nil), "By"),
        (ArticleInfo(url: nil, byline: " ", siteName: nil), ""),
    ])
    func missingSourcePartsLeaveNoDot(_ info: ArticleInfo, _ byline: String) async throws {
        let f = try await ArticleFixture("<p>Body</p>", .web, info: info)
        defer { f.close() }
        #expect(await f.js("document.querySelector('header.source p')?.textContent ?? ''") == byline)
        #expect(f.article.siteName == (info.siteName ?? (info.url == nil ? nil : "a.example")))
    }

    @Test func aHostileSourceAddressIsNotALink() async throws {
        let f = try await ArticleFixture("<p>Body</p>", .web, info: ArticleInfo(url: "javascript:alert(1)"))
        defer { f.close() }
        #expect(f.article.originalURL == nil)
        #expect(await f.js("document.querySelectorAll('a').length") == "0")
    }

    @Test func plainTextIsShownAsWritten() async throws {
        let source = "One <b>tag</b> &amp; a\ttab\r\n\r\n  indented\rlast\n\n\n"
        let f = try await ArticleFixture(source, .text)
        defer { f.close() }
        #expect(await f.text() == "One <b>tag</b> &amp; a\ttab\n\n  indented\nlast\n\n\n")
        #expect(await f.js("document.querySelectorAll('b').length") == "0")
    }

    @Test func longTextKeepsEveryLine() async throws {
        let source = (1...1234).map { $0 % 50 == 0 ? "" : "line \($0)" }.joined(separator: "\n")
        let f = try await ArticleFixture(source, .text)
        defer { f.close() }
        #expect(await f.text() == source)
        // As tall as one block of the same lines.
        #expect(await f.js("(() => { const a = document.getElementById('article'), height = a.lastChild.getBoundingClientRect().bottom - a.firstChild.getBoundingClientRect().top; const one = document.createElement('pre'); one.className = 'plain'; one.textContent = a.textContent; a.replaceChildren(one); return Math.abs(one.getBoundingClientRect().height - height) < 1; })()") == "true")
    }

    @Test(arguments: [
        (Data("Caf\u{E9} na\u{EF}ve r\u{E9}sum\u{E9} d\u{E9}j\u{E0} vu".utf16.map { UInt8(truncatingIfNeeded: $0) }), "Caf\u{E9} na\u{EF}ve r\u{E9}sum\u{E9} d\u{E9}j\u{E0} vu"),
        ("Grüße, 世界 👋".data(using: .utf16)!, "Grüße, 世界 👋"),
        (Data([0xEF, 0xBB, 0xBF]) + Data("marked".utf8), "marked"),
        (Data("zero\0byte".utf8), "zerobyte"),
    ])
    func otherEncodings(_ data: Data, _ expected: String) async throws {
        let f = try await ArticleFixture(data, .text)
        defer { f.close() }
        #expect(await f.text() == expected)
    }

    @Test func htmlUsesItsDeclaredEncoding() async throws {
        let html = "<meta charset=\"euc-kr\"><p>안녕하세요 여러분</p>"
        let encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.EUC_KR.rawValue)))
        let f = try await ArticleFixture(html.data(using: encoding)!, .html)
        defer { f.close() }
        #expect(await f.text() == "안녕하세요 여러분")
    }

    @Test func markdownDrawsEverythingTheWebAppMissed() async throws {
        let f = try await ArticleFixture(ArticleSample.markdown, .markdown)
        defer { f.close() }
        func count(_ selector: String) async -> String { await f.js("document.querySelectorAll('#article \(selector)').length") }
        for (selector, expected) in ["h4": "1", "h6": "1", "ol > li": "3", "table tbody tr": "2", "li.done": "1", ".math .ink": "3", ".math.display .ink": "1"] {
            #expect(await count(selector) == expected, "\(selector)")
        }
        #expect(await f.js("document.querySelector('#article pre').textContent") == "def f(x):\n    return x  # <b>\n")
        #expect(await f.text().contains("snake_case_name stays"))
        #expect(await f.text().contains("the factor $\\sqrt{d_k}$ matters"))
        // Links to a heading stay inside; pictures from the web are links.
        #expect(await f.js("document.querySelector('#article a[href^=\"#\"]').textContent") == "Tables")
        #expect(await count("img") == "0")
    }

    @Test func markdownNeverPassesOnMarkup() async throws {
        let source = """
        <script>document.title = 'hit'</script>

        <img src=x onerror="document.title='hit'"> before <b onclick="x()">bold</b> after<br>next

        [bad](javascript:alert(1)) [also](JaVaScRiPt:alert(1)) [data](data:text/html,x) `<i>code</i>` ![p](https://t.example/pixel.png)

        <div onclick="x()">Block <em>text</em></div>
        """
        let f = try await ArticleFixture(source, .markdown)
        defer { f.close() }
        let html = await f.bodyHTML
        #expect(!html.contains("onclick") && !html.contains("onerror") && !html.contains("<script") && !html.contains("<img") && !html.contains("href=\"j") && !html.contains("href=\"data"))
        #expect(await f.text() == " before bold after\nnext\n\nbad also data <i>code</i> p\n\nBlock text")
        #expect(await f.js("document.title") == "")
    }

    @Test func deeplyNestedFilesDoNotCrash() async throws {
        let quotes = try await ArticleFixture(String(repeating: "> ", count: 20_000) + "deep", .markdown)
        #expect(quotes.article.phase != .loading)
        quotes.close()
        let html = try await ArticleFixture(String(repeating: "<div>", count: 50_000) + "deep", .html)
        #expect(await html.text() == "deep")
        html.close()
    }

    // MARK: Hostile files

    @Test func hostileHTMLIsHarmless() async throws {
        let f = try await ArticleFixture(ArticleSample.hostile, .html)
        defer { f.close() }
        try await Task.sleep(for: .milliseconds(300))
        let html = (await f.bodyHTML).lowercased()
        for part in ["<script", "onclick", "onerror", "onload", "<iframe", "javascript:", "<style", "style=", "<link", "<meta", "<form", "<input", "<svg", "<object", "<base", "srcset", "file:", "secret"] {
            #expect(!html.contains(part), "\(part) is still there")
        }
        #expect(await f.js("document.title") == "")
        #expect(await f.js("location.href") == "about:blank")
        #expect(await f.text().contains("Visible words"))
        #expect(await f.text().contains("Embedded media on video.example"))
        #expect(f.opened.isEmpty)
    }

    /// Nothing but pictures may leave the page, even for markup that gets past the sanitiser.
    @Test func thePolicyBlocksWhatTheSanitiserMisses() async throws {
        let f = try await ArticleFixture("<p>Text</p>", .markdown)
        defer { f.close() }
        _ = await f.js("""
        (() => { window.blocked = []; document.addEventListener('securitypolicyviolation', e => blocked.push(e.effectiveDirective));
        const d = document.createElement('div'); d.innerHTML = `<img src="https://t.example/a.png"><iframe src="https://t.example/"></iframe><style>p{color:red}</style><p onclick="document.title='hit'" style="color:red">x</p>`;
        document.body.append(d); d.querySelector('p').click(); })()
        """)
        try await f.until { await f.js("blocked.length") >= "3" }
        let blocked = await f.js("blocked.join()")
        #expect(blocked.contains("img-src") && blocked.contains("frame-src") && blocked.contains("style-src"))
        #expect(await f.js("document.title") == "")
    }

    /// Articles may load pictures, and still nothing else. Port 9 answers nobody.
    @Test func articlesMayLoadPicturesOnly() async throws {
        let f = try await ArticleFixture("<p>Text</p><img src=\"http://127.0.0.1:9/a.png\" alt=\"a\">", .web)
        defer { f.close() }
        #expect(await f.js("document.images.length") == "1")
        _ = await f.js("""
        (() => { window.blocked = []; document.addEventListener('securitypolicyviolation', e => blocked.push(e.effectiveDirective));
        const d = document.createElement('div'); d.innerHTML = `<img src="http://127.0.0.1:9/b.png"><iframe src="https://t.example/"></iframe><link rel="stylesheet" href="http://127.0.0.1:9/c.css">`;
        document.body.append(d); })()
        """)
        try await f.until { await f.js("blocked.length") >= "2" }
        #expect(await f.js("blocked.sort().join()") == "frame-src,style-src-elem")
    }

    @Test func onlyWebAndMailLinksOpenAndThePageStays() async throws {
        let f = try await ArticleFixture("<p><a href=\"https://a.example/page\">web</a></p><p><a href=\"mailto:a@b.example\">mail</a></p><p><a href=\"file:///etc/passwd\">file</a></p><p><a href=\"#there\">jump</a></p>" + String(repeating: "<p>filler</p>", count: 80) + "<h2 id=\"there\">There</h2>" + String(repeating: "<p>filler</p>", count: 40), .html)
        defer { f.close() }
        for word in ["web", "mail", "file"] {
            let offset = (await f.text() as NSString).range(of: word).location
            f.click(await f.point(at: offset))
            try await Task.sleep(for: .milliseconds(200))
        }
        try await f.until { f.opened.count >= 2 }
        #expect(f.opened.map(\.absoluteString) == ["https://a.example/page", "mailto:a@b.example"])
        f.click(await f.point(at: (await f.text() as NSString).range(of: "jump").location))
        try await f.until { await f.js("scrollY > 1000") == "true" }
        #expect(await f.js("location.href") == "about:blank")
        #expect(await f.text().hasPrefix("web"))
        // A script cannot leave either.
        _ = await f.js("location.assign('https://a.example/')")
        try await Task.sleep(for: .milliseconds(200))
        #expect(await f.js("document.querySelectorAll('p').length") != "0" && f.webView.url?.absoluteString == "about:blank")
    }

    // MARK: Problems

    @Test(arguments: [DocumentKind.text, .markdown, .html, .web])
    func emptyFilesSaySo(_ kind: DocumentKind) async throws {
        for contents in ["", " \n\t "] {
            let f = try await ArticleFixture(contents, kind)
            #expect(f.article.phase == .failed(.empty))
            f.close()
        }
    }

    @Test func htmlWithoutContentIsEmpty() async throws {
        let f = try await ArticleFixture("<html><head><title>x</title></head><body><script>1</script><p hidden>no</p></body></html>", .html)
        defer { f.close() }
        #expect(f.article.phase == .failed(.empty))
    }

    @Test func aMissingFileCanBeRetried() async throws {
        let f = try await ArticleFixture("words", .text)
        defer { f.close() }
        try FileManager.default.removeItem(at: f.session.fileURL)
        await f.article.open()
        #expect(f.article.phase == .failed(.missing))
        try Data("back".utf8).write(to: f.session.fileURL)
        await f.article.open()
        #expect(f.article.phase == .ready)
        #expect(await f.text() == "back")
    }

    @Test func aStoppedPageIsDrawnAgainOnce() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma.</p>", .html, saved: [Annotation(kind: .highlight, page: 1, text: "beta")])
        defer { f.close() }
        let first = f.article.index
        f.webView.navigationDelegate?.webViewWebContentProcessDidTerminate?(f.webView)
        try await f.until { f.article.phase == .ready && f.article.index !== first }
        try await f.until { await f.painted("yellow") == ["beta"] }
        f.webView.navigationDelegate?.webViewWebContentProcessDidTerminate?(f.webView)
        #expect(f.article.phase == .failed(.stopped))
    }

    // MARK: Selection and highlights

    @Test func draggingSelectsAndOffersActions() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma delta.</p><p>Second line of words.</p>", .html)
        defer { f.close() }
        let start = await f.point(at: 6), end = await f.point(at: 31)
        func send(_ type: NSEvent.EventType, _ point: CGPoint) {
            let event = NSEvent.mouseEvent(with: type, location: f.webView.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: f.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            switch type {
            case .leftMouseDown: f.webView.mouseDown(with: event)
            case .leftMouseDragged: f.webView.mouseDragged(with: event)
            default: f.webView.mouseUp(with: event)
            }
        }
        send(.leftMouseDown, CGPoint(x: start.x - 3, y: start.y))
        for step in 1...5 {
            let part = CGFloat(step) / 5
            send(.leftMouseDragged, CGPoint(x: start.x + (end.x + 3 - start.x) * part, y: start.y + (end.y - start.y) * part))
            try await Task.sleep(for: .milliseconds(20))
        }
        send(.leftMouseUp, CGPoint(x: end.x + 3, y: end.y))
        try await f.until { f.article.actions?.isVisible == true }
        #expect(f.session.selection?.text == "beta gamma delta.\n\nSecond")
    }

    @Test func aRepeatedPhraseIsMarkedWhereItWasSelected() async throws {
        let line = "<p>The same sentence comes back.</p>"
        let f = try await ArticleFixture("<h1>Start</h1>" + String(repeating: line, count: 30), .html)
        defer { f.close() }
        try await f.select("same sentence", occurrence: 17)
        let expected = try #require(f.session.selection)
        #expect(expected.text == "same sentence" && expected.page == 1 && expected.rects.isEmpty)
        f.article.perform(.highlight(.green))
        #expect(f.annotations.map(\.color) == [.green])
        try await f.until { await f.painted("green-active") == ["same sentence"] }
        #expect(await f.js("(() => { const p = [...CSS.highlights.get('green-active')][0].startContainer.parentElement; return [...document.querySelectorAll('p')].indexOf(p); })()") == "16")
        #expect(f.session.selection == nil && f.article.actions?.isVisible == false)

        // The same after opening it again, from what was saved alone.
        let saved = f.annotations
        let again = try await ArticleFixture("<h1>Start</h1>" + String(repeating: line, count: 30), .html, saved: saved)
        defer { again.close() }
        try await again.until { await again.painted("green") == ["same sentence"] }
        #expect(await again.js("(() => { const p = [...CSS.highlights.get('green')][0].startContainer.parentElement; return [...document.querySelectorAll('p')].indexOf(p); })()") == "16")
    }

    @Test func highlightsCrossFormattingAndParagraphs() async throws {
        let f = try await ArticleFixture("<p>One <b>bold</b> and a <a href=\"https://a.example\">link</a> here.</p>\n   <p>Second\n   paragraph.</p>", .html)
        defer { f.close() }
        let text = await f.text() as NSString
        try await f.select(text.range(of: "bold").location..<NSMaxRange(text.range(of: "paragraph")))
        #expect(f.session.selection?.text == "bold and a link here.\n\nSecond paragraph")
        #expect(f.session.selection?.before == "One ")
        f.article.perform(.define)
        #expect(f.annotations.first?.kind == .assistant(.define))
        try await f.until { await f.painted("thread-active").first?.hasPrefix("bold and a link here.") == true }
        f.session.activeAnnotationID = nil
        try await f.until { await !f.painted("thread").isEmpty }
        #expect(await f.painted("thread-active").isEmpty)
    }

    @Test func highlightsFollowUndoAndSurviveTextSize() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma.</p>", .html)
        defer { f.close() }
        try await f.select("beta")
        f.article.perform(.highlight(.blue))
        try await f.until { await f.painted("blue-active") == ["beta"] }
        f.article.enlargeText()
        #expect(await f.painted("blue-active") == ["beta"])
        f.window.undoManager?.undo()
        #expect(f.annotations.isEmpty)
        try await f.until { await f.painted("blue-active").isEmpty }
        f.window.undoManager?.redo()
        try await f.until { await !(f.painted("blue") + f.painted("blue-active")).isEmpty }
        f.model.setAnnotations([], for: f.documentID)
        try await f.until { await (f.painted("blue") + f.painted("blue-active")).isEmpty }
    }

    @Test func clickingAHighlightOpensItAndStepsThroughOverlaps() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma delta.</p><p>Other words.</p>", .html, saved: [
            Annotation(id: "wide", kind: .highlight, page: 1, text: "beta gamma"),
            Annotation(id: "narrow", kind: .comment, page: 1, text: "gamma", note: "A note"),
        ])
        defer { f.close() }
        try await f.until { f.article.passages.count == 2 }
        f.session.railTab = .tutor
        let gamma = await f.point(at: 13)
        f.click(gamma)
        try await f.until { f.session.activeAnnotationID == "narrow" }
        #expect(f.session.railTab == .marginalia)
        f.click(gamma)
        try await f.until { f.session.activeAnnotationID == "wide" }
        f.click(await f.point(at: 30))
        try await Task.sleep(for: .milliseconds(200))
        #expect(f.session.activeAnnotationID == "wide")
        // The note's marker opens it too.
        #expect(await f.js("document.querySelectorAll('#notes i').length") == "1")
        _ = await f.js("document.querySelector('#notes i').click()")
        try await f.until { f.session.activeAnnotationID == "narrow" }
    }

    @Test func formulasAreSelectedAsTheyAreWritten() async throws {
        let f = try await ArticleFixture("Here $a^2$ and $b_1$ meet.\n\n$$\\int_0^1 x\\,dx$$\n\nDone.", .markdown)
        defer { f.close() }
        try await f.select("Here $a^2$ and $b_1$")
        #expect(f.session.selection?.text == "Here $a^2$ and $b_1$")
        f.article.perform(.highlight(.pink))
        try await f.until { await f.js("document.querySelectorAll('.math[data-mark=pink-active]').length") == "2" }
        // The assistant reads the same text, so the passage is found there.
        let extracted = MarkdownText.visibleText("Here $a^2$ and $b_1$ meet.\n\n$$\\int_0^1 x\\,dx$$\n\nDone.")
        #expect(extracted.contains("Here $a^2$ and $b_1$"))
    }

    @Test func commentKeepsTheSelectionWhileTyping() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma.</p>", .html)
        defer { f.close() }
        try await f.select("beta")
        f.article.showActions(input: .comment)
        try await f.until { f.window.firstResponder is NSTextView }
        try await f.until { await f.painted("picked") == ["beta"] }
        #expect(f.session.selection?.text == "beta" && f.article.actions?.isVisible == true)
        f.article.perform(.comment("  my note "))
        #expect(f.annotations.first?.note == "my note" && f.annotations.first?.kind == .comment)
        try await f.until { f.window.firstResponder === f.webView }
        #expect(await f.painted("picked").isEmpty)
    }

    @Test func theSelectionComesBackWithTheKeyboard() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma.</p>", .html)
        defer { f.close() }
        try await f.select("beta")
        f.article.showFind()
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 80, height: 20))
        f.window.contentView!.addSubview(field)
        f.window.makeFirstResponder(field)
        try await f.until { await f.painted("picked") == ["beta"] }
        #expect(f.session.selection?.text == "beta")
        f.article.closeFind()
        try await f.until { await f.js("getSelection().toString()") == "beta" }
        try await Task.sleep(for: .milliseconds(200))
        #expect(f.session.selection?.text == "beta" && f.article.actions?.isVisible == false)
        #expect(await f.painted("picked").isEmpty)
        // A click elsewhere in the page lets go of it, also straight from the field.
        f.window.makeFirstResponder(field)
        try await f.until { await f.painted("picked") == ["beta"] }
        f.window.makeFirstResponder(f.webView)
        f.click(CGPoint(x: 450, y: 400))
        try await f.until { f.session.selection == nil }
    }

    @Test func theActionsStayWithTheirPassage() async throws {
        let f = try await ArticleFixture((1...200).map { "<p>Paragraph \($0) has words.</p>" }.joined(), .html)
        defer { f.close() }
        try await f.select("Paragraph 3 has")
        let bar = try #require(f.article.actions?.barView)
        let before = bar.frame
        #expect(f.article.canvas.bounds.contains(before))
        _ = await f.js("scrollBy(0, 60)")
        try await f.until { bar.frame.minY < before.minY - 50 }
        #expect(abs(before.minY - bar.frame.minY - 60) < 1)
        // Selecting nothing closes them.
        _ = await f.js("reader.clearSelection()")
        try await f.until { f.article.actions?.isVisible == false && f.session.selection == nil }
    }

    @Test func theMenuOffersActionsForWhatWasClicked() async throws {
        let f = try await ArticleFixture("<p>Alpha beta gamma.</p>", .html, saved: [Annotation(id: "a", kind: .highlight, page: 1, text: "beta")])
        defer { f.close() }
        try await f.until { f.article.passages.count == 1 }
        let point = await f.point(at: 8)
        _ = await f.js("document.elementFromPoint(\(point.x), \(point.y)).dispatchEvent(new MouseEvent('contextmenu', { bubbles: true, clientX: \(point.x), clientY: \(point.y) }))")
        try await Task.sleep(for: .milliseconds(200))
        let menu = NSMenu()
        f.article.prepare(menu)
        #expect(menu.items.map(\.title).contains("Delete Annotation"))
        #expect(!menu.items.map(\.title).contains("Define"))
    }

    // MARK: Find

    @Test func findStepsThroughMatchesAndClears() async throws {
        let f = try await ArticleFixture((1...300).map { "<p>Paragraph \($0) has a <i>nee</i>dle.</p>" }.joined(), .html)
        defer { f.close() }
        #expect(f.article.perform(.find) && f.article.find.isPresented)
        f.article.find.query = "NEEDLE"
        await f.article.find.finished()
        #expect(f.article.find.status == "1 of 300")
        try await f.until { await f.painted("current") == ["needle"] }
        f.article.perform(.findPrevious)
        #expect(f.article.find.status == "300 of 300")
        try await f.until { await f.js("scrollY > 5000") == "true" }
        try await f.until { await f.js("(() => { const r = [...CSS.highlights.get('current')][0].getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; })()") == "true" }
        // Matches near the screen only.
        let found = await f.painted("found").count
        #expect(found > 5 && found < 299)
        f.article.perform(.findNext)
        #expect(f.article.find.status == "1 of 300")
        #expect(f.article.perform(.escape) && !f.article.find.isPresented && f.article.find.query.isEmpty)
        try await f.until { await (f.painted("found") + f.painted("current")).isEmpty }
        #expect(!f.article.perform(.nextPage))
    }

    // MARK: Position, contents and size

    @Test func thePositionIsSavedAndRestored() async throws {
        // A path keeps the file out of the user's Preferences folder.
        let folder = FileManager.default.temporaryDirectory.appending(path: "article-tests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let defaults = try #require(UserDefaults(suiteName: folder.appending(path: "preferences").path))
        let positions = ArticlePositions(defaults: defaults)
        defaults.set(["gone": 12], forKey: "reader.articlePositions")
        let source = (1...400).map { "Paragraph \($0) of a long file.\n" }.joined(separator: "\n")

        let first = try await ArticleFixture(source, .markdown, positions: positions)
        let offset = (await first.text() as NSString).range(of: "Paragraph 250 ").location
        _ = await first.js("reader.reveal(\(offset), \(offset + 1), 0, true)")
        try await first.until { first.article.visible.lowerBound == offset }
        first.close()
        #expect(positions["doc-test"] == offset && positions["gone"] == 0)
        #expect(first.model.readingPositions.isEmpty)

        let second = try await ArticleFixture(source, .markdown, positions: positions)
        try await second.until { second.article.visible.lowerBound == offset && second.article.visible.count > 100 }
        // The same line stays on top at another size and width.
        second.article.setTextSize(1.25)
        try await second.until { await second.js("reader && Math.abs(document.documentElement.style.getPropertyValue('--size') - 1.25) < 0.01") == "true" }
        second.article.canvas.setFrameSize(CGSize(width: 420, height: 700))
        try await second.until { second.article.visible.lowerBound == offset }
        second.close()
        #expect(positions["doc-test"] == offset)
        // A failed opening does not lose it.
        let failed = try await ArticleFixture("", .markdown, positions: positions)
        failed.close()
        #expect(positions["doc-test"] == offset)
    }

    @Test func contentsGoToHeadings() async throws {
        let source = (1...30).map { "## Part \($0)\n\n" + String(repeating: "Words fill the section. ", count: 60) + "\n" }.joined(separator: "\n")
        let f = try await ArticleFixture(source, .markdown)
        defer { f.close() }
        #expect(f.article.headings.count == 30)
        f.article.go(to: f.article.headings[19])
        try await f.until { await f.js("Math.abs(document.querySelectorAll('h2')[19].getBoundingClientRect().top - 24) < 8") == "true" }
    }

    @Test func theClickedHeadingStaysCurrent() async throws {
        let words = String(repeating: "Words fill the section. ", count: 60)
        let source = "## Methods\n\n### Participants\n\n" + (1...5).map { _ in words }.joined(separator: "\n\n") + "\n\n## Last\n\nShort."
        let f = try await ArticleFixture(source, .markdown)
        defer { f.close() }
        #expect(f.article.headings.map(\.title) == ["Methods", "Participants", "Last"])
        for index in [2, 0, 1] {
            f.session.go(toSection: index)
            _ = await f.js("new Promise(done => setTimeout(done, 100))")
            #expect(f.session.currentSection == index)
        }
        // Scrolling away gives the highlight back to the page.
        _ = await f.js("scrollTo(0, document.body.scrollHeight)")
        try await f.until { f.session.currentSection == 1 }
    }

    @Test func faintColoursStayFaintInArticles() {
        #expect(ArticleTheme.baseCSS.contains(/--border: light-dark\(#[0-9A-F]{6}, #[0-9A-F]{8}\);/))
    }

    @Test func openingAnAnnotationScrollsToItsPassage() async throws {
        let note = Annotation(id: "far", kind: .highlight, page: 1, text: "Paragraph 280 of")
        let f = try await ArticleFixture((1...300).map { "<p>Paragraph \($0) of many.</p>" }.joined(), .html, saved: [note])
        defer { f.close() }
        f.session.showAnnotation(note)
        try await f.until { await f.js("scrollY > 5000") == "true" }
        try await f.until { await f.painted("yellow-active") == ["Paragraph 280 of"] }
    }

    @Test func textSizeStepsMatchTheWebApp() async throws {
        var size = ArticleTextSize.range.lowerBound, labels: [String] = []
        while labels.count < 8 {
            labels.append(ArticleTextSize.label(size))
            let next = ArticleTextSize.larger(than: size)
            if next == size { break }
            size = next
        }
        #expect(labels == ["88%", "94%", "100%", "106%", "113%", "119%", "125%"])
        ArticleController.sharedTextSize = 1
        let f = try await ArticleFixture("words", .text)
        f.article.perform(.zoomIn)
        #expect(f.article.textSize == 1.0625)
        try await f.until { await f.js("getComputedStyle(document.querySelector('pre')).fontSize") == "18.0625px" }
        // The reader was left, so the next article starts at 100%.
        f.close()
        #expect(ArticleController.sharedTextSize == 1)
    }

    // MARK: Size and cleaning up

    @Test(arguments: [DocumentKind.text, .markdown, .html])
    func aMegabyteOpensWithoutStallingTheMainThread(_ kind: DocumentKind) async throws {
        let sentence = "The quick brown fox jumps over the lazy dog while $x_1$ waits. "
        let paragraph = String(repeating: sentence, count: 8)
        let count = 1_100_000 / paragraph.count
        let source = (0..<count).map { kind == .html ? "<p>\($0) \(paragraph)</p>" : "\($0) \(paragraph)" }.joined(separator: "\n\n")
        #expect(source.utf8.count > 1_000_000)
        let watch = StallWatch()
        let started = ContinuousClock.now
        let f = try await ArticleFixture(source, kind)
        defer { f.close() }
        #expect(f.article.phase == .ready)
        let opened = ContinuousClock.now - started
        for step in 1...10 { _ = await f.js("scrollTo(0, document.body.scrollHeight * \(Double(step) / 10))") }
        f.article.find.query = "e"
        await f.article.find.finished()
        try await f.select("\(count - 1) The quick brown")
        f.article.perform(.highlight(.yellow))
        try await f.until { await f.painted("yellow-active").first?.hasSuffix("The quick brown") == true }
        let worst = watch.stop()
        print("ARTICLE-PERF \(kind) \(source.utf8.count) bytes: open \(opened), all \(ContinuousClock.now - started), longest main thread stall \(worst)")
        #expect(worst < .milliseconds(1000))
    }

    /// A file without line breaks is laid out as one block, the worst case for finding places on screen.
    @Test func aMegabyteOnOneLineStillScrolls() async throws {
        let source = String(repeating: "All of this is on one line. ", count: 40_000)
        let watch = StallWatch()
        let f = try await ArticleFixture(source, .text)
        defer { f.close() }
        let took = await f.js("(() => { const start = performance.now(); for (let i = 1; i <= 10; i++) { scrollTo(0, i * 3000); reader.setSize(1); } return (performance.now() - start) / 10; })()")
        let worst = watch.stop()
        print("ARTICLE-PERF one line: each scroll \(took) ms in the page, longest main thread stall \(worst)")
        #expect(worst < .milliseconds(1000))
    }

    @Test func closingReleasesEverything() async throws {
        weak var controller: ArticleController?, web: WKWebView?, canvas: NSView?, session: ReaderSession?
        do {
            let f = try await ArticleFixture("<p>Alpha beta gamma.</p>", .html)
            try await f.select("beta")
            f.article.perform(.highlight(.blue))
            f.article.showFind()
            f.article.find.query = "a"
            await f.article.find.finished()
            (controller, web, canvas, session) = (f.article, f.webView, f.article.canvas, f.session)
            f.close()
            #expect(f.session.selection == nil)
        }
        for _ in 0..<100 where controller != nil || web != nil || canvas != nil || session != nil { try await Task.sleep(for: .milliseconds(30)) }
        #expect(controller == nil && web == nil && canvas == nil && session == nil)
    }

    @Test func closingWhileOpeningIsSafe() async throws {
        let f = try await ArticleFixture("<p>Alpha</p>", .html)
        let opening = Task { await f.article.open() }
        try await Task.sleep(for: .milliseconds(5))
        f.close()
        await opening.value
        #expect(f.article.phase != .ready || f.article.index == nil)
    }

    // MARK: Pictures

    @Test(arguments: [false, true]) func pictures(_ dark: Bool) async throws {
        let look = dark ? "dark" : "light"
        let markdown = try await ArticleFixture(ArticleSample.markdown, .markdown, saved: [
            Annotation(id: "1", kind: .highlight, page: 1, text: "compares each query with every key", color: .yellow),
            Annotation(id: "2", kind: .highlight, page: 1, text: "the factor $\\sqrt{d_k}$ matters", color: .green, note: "Look this up"),
            Annotation(id: "3", kind: .assistant(.explain), page: 1, text: "snake_case_name stays"),
            Annotation(id: "4", kind: .highlight, page: 1, text: "Score them", color: .pink),
        ], dark: dark, chrome: true)
        markdown.session.activeAnnotationID = "4"
        try await markdown.until { await markdown.painted("pink-active").count == 1 }
        try await markdown.snapshot("markdown-\(look)")
        _ = await markdown.js("scrollTo(0, 560)")
        try await markdown.snapshot("markdown-2-\(look)")
        markdown.close()

        let web = try await ArticleFixture(ArticleSample.article, .web, info: ArticleInfo(url: "https://news.example/a", byline: "Ada Writer", siteName: "Example News"), dark: dark, chrome: true)
        web.article.showFind()
        web.article.find.query = "light"
        await web.article.find.finished()
        try await web.until { await web.painted("current").count == 1 }
        // A selection made while the field takes the keyboard is lost.
        try await web.until { (web.window.firstResponder as? NSTextView)?.isFieldEditor == true }
        try await web.select("waves of energy")
        try await web.snapshot("web-\(look)")
        web.close()

        let text = try await ArticleFixture("NOTES\n\n\t- tabbed <b>as written</b>\n\n" + String(repeating: "A long line that wraps in the reading font. ", count: 12), .text, dark: dark, chrome: true)
        try await text.snapshot("text-\(look)")
        text.close()

        let empty = try await ArticleFixture("", .markdown, dark: dark, chrome: true)
        #expect(empty.article.phase == .failed(.empty))
        try await empty.snapshotWithoutPage("empty-\(look)")
        empty.close()
    }
}

/// Measures the longest time in which the main thread did not get round to anything else.
@MainActor
final class StallWatch {
    private var worst = Duration.zero
    private var last = ContinuousClock.now
    private var timer: Timer?

    init() {
        let timer = Timer(timeInterval: 0.005, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = ContinuousClock.now
        worst = max(worst, now - last)
        last = now
    }

    func stop() -> Duration {
        tick()
        timer?.invalidate()
        return worst
    }
}

extension ArticleFixture {
    func snapshotWithoutPage(_ name: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"], let host = window.contentView, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        try await Task.sleep(for: .milliseconds(200))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

enum ArticleSample {
    static let markdown = #"""
    # Attention, briefly

    Scaled attention compares each **query** with every *key*; the factor $\sqrt{d_k}$ matters. A name like snake_case_name stays as it is. See [Tables](#tables) or <https://arxiv.org/abs/1706.03762>.

    $$\text{Attention}(Q,K,V) = \text{softmax}\left(\frac{QK^T}{\sqrt{d_k}}\right)V$$

    1. Project the input with `W`
    2. Score them, where $s_{ij}$ is one score
       - over positions
       - and heads
    3. Combine

    - [x] Read it
    - [ ] Check it

    > A quotation that is long enough to wrap onto a second line, so that the bar beside it has something to run along.

    #### Tables

    | Model | BLEU | Cost |
    |:--|--:|:-:|
    | ByteNet | 23.75 | low |
    | Transformer | **28.4** | high |

    ###### Code

    ```python
    def f(x):
        return x  # <b>
    ```

    ---

    ![A figure](https://t.example/pixel.png) costs $5 and $10.
    """#

    static let article = """
    <p>Light travels as <em>waves of energy</em>, and <a href="https://a.example/">the light</a> we see is a small part of them.</p>
    <h2>What we see</h2><p>Between red and violet there are colours without number. Sunlight holds all of them.</p>
    <figure><img src="data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==" width="300" height="80" alt="A red bar"><figcaption>A picture inside the article.</figcaption></figure>
    <p>Energy follows <math><mi>E</mi><mo>=</mo><mi>h</mi><mi>ν</mi></math>.</p>
    <table><tr><th>Colour</th><th>Length</th></tr><tr><td>Red</td><td>700 nm</td></tr></table>
    """

    static let hostile = """
    <!DOCTYPE html><html><head><title>x</title><base href="https://base.example/"><meta http-equiv="refresh" content="0;url=https://evil.example/">
    <link rel="stylesheet" href="https://evil.example/a.css"><style>@import url(https://evil.example/b.css); p { background: url(https://evil.example/c.png) }</style>
    <script src="https://evil.example/x.js"></script><script>document.title = 'hit'</script></head>
    <body onload="document.title='hit'" background="https://evil.example/d.png">
    <p onclick="document.title='hit'" style="background:url(https://evil.example/e.png)">Visible words</p>
    <img src="x:y" onerror="document.title='hit'"><img src="file:///etc/passwd">
    <iframe src="https://video.example/embed"></iframe><iframe srcdoc="<script>parent.document.title='hit'</script>"></iframe>
    <a href="javascript:document.title='hit'">bad link</a> <a href="  java\nscript:alert(1)">worse</a> <a href="data:text/html,x">data</a>
    <svg onload="document.title='hit'"><script>document.title='hit'</script><a xlink:href="javascript:alert(1)">s</a></svg>
    <math><mtext><table><mglyph><style><img src onerror="document.title='hit'"></style></mglyph></table></mtext></math>
    <form action="https://evil.example/"><input name="q" autofocus onfocus="document.title='hit'"><button>Go</button></form>
    <object data="https://evil.example/f"></object><embed src="javascript:alert(1)"><noscript><p title="</noscript><img src=x onerror=alert(1)>"></noscript>
    <p style="display: none">secret</p><p hidden>secret</p><template><p>secret</p></template></body></html>
    """
}
