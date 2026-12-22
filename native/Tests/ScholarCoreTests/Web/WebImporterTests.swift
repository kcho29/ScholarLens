import Foundation
import Network
import Synchronization
import Testing
@testable import ScholarCore

@Suite struct WebImporterTests {
    // MARK: Articles

    @Test func articlesKeepTheirMetadataAndResolveLinks() async throws {
        let site = Site()
        site.serve("/posts/one", html: Site.article("""
        <p>See <a href="../about">about</a>, <a href="#note">the note</a> and <a href="mailto:a@example.com">mail</a>.</p>
        <img src="/img/a.png" alt="Plot" onerror="alert(1)">
        """, head: "<title>A study of tides</title><meta name=author content='Ada L'><meta property='og:site_name' content='Tide &amp; Sea'><meta name=description content='Short summary'>"))
        let item = try await site.importer.fetch(site.url("/posts/one"))
        #expect(item.kind == .web)
        #expect(item.name == "A study of tides")
        #expect(item.article == ArticleInfo(url: site.url("/posts/one").absoluteString, byline: "Ada L", siteName: "Tide & Sea", excerpt: "Short summary"))
        let html = String(decoding: item.data, as: UTF8.self)
        #expect(html.contains("href=\"https://\(site.host)/about\""))
        #expect(html.contains("href=\"https://\(site.host)/posts/one#note\""))
        #expect(html.contains("href=\"mailto:a@example.com\""))
        #expect(html.contains("src=\"https://\(site.host)/img/a.png\"") && html.contains("alt=\"Plot\""))
        #expect(!html.contains("onerror"))
    }

    @Test func thePagesOwnBaseIsUsed() async throws {
        let site = Site()
        site.serve("/deep/page", html: Site.article("<p><a href='x'>x</a></p>", head: "<base href='/other/'>"))
        #expect(try await site.html("/deep/page").contains("https://\(site.host)/other/x"))
    }

    @Test func hostileMarkupIsRemoved() async throws {
        let site = Site()
        site.serve("/bad", html: Site.article("""
        <script>window.pwned = 1; fetch('https://\(site.host)/leak-script')</script>
        <p onclick="steal()" style="background:url(https://\(site.host)/leak-style)" id="body" class="x">Clicky text</p>
        <p><a href="javascript:alert(1)">js link</a> <a href=" java&#10;script:alert(1)">split link</a> <a href="JaVaScRiPt:alert(1)">case link</a>
        <a href="data:text/html,<script>alert(1)</script>">data link</a> <a href="vbscript:x">vb link</a> <a href="file:///etc/passwd">file link</a>
        <a href="https://good.example/x" onmouseover="x()" target="_top" ping="https://\(site.host)/ping">good link</a></p>
        <iframe src="https://www.youtube.com/embed/abc" srcdoc="<script>alert(1)</script>"></iframe><iframe src="javascript:alert(1)"></iframe>
        <object data="x.swf"><p>object text</p></object>
        <svg onload="alert(1)"><script>alert(2)</script><a xlink:href="javascript:alert(1)"><text>svg text</text></a><foreignObject><img src=x onerror=alert(1)></foreignObject></svg>
        <img src="data:image/svg+xml;base64,PHN2Zy8+" alt="svg image"><img src="javascript:alert(1)"><img src="data:image/png;base64,iVBORw0KGgo=" alt="inline png">
        <math><mtext><table><mglyph><style><!--</style><img title="--&gt;&lt;img src=1 onerror=alert(1)&gt;"></mglyph></table></mtext></math>
        <math href="javascript:alert(1)"><mi xlink:href="javascript:alert(1)">y</mi><annotation-xml encoding="text/html"><script>alert(3)</script></annotation-xml></math>
        <noscript><p title="</noscript><img src=x onerror=alert(1)>">ns</p></noscript>
        <style>@import url(https://\(site.host)/leak-css); body{display:none}</style><template><img src=x onerror=alert(4)></template>
        <form action="javascript:alert(1)"><input autofocus onfocus="alert(1)"><button formaction="javascript:alert(1)">Go</button></form>
        <custom-element onclick="x()">custom text</custom-element><!-- comment --><xmp><img src=x onerror=alert(5)></xmp>
        <img src="https://\(site.host)/leak-image">
        """, head: "<meta http-equiv='refresh' content='0;url=https://\(site.host)/leak-refresh'><link rel=stylesheet href='/leak-sheet'>"))
        let html = try await site.html("/bad")

        // Checked on the parsed result: text that merely looks like markup is harmless.
        let document = try XMLDocument(data: Data("<!DOCTYPE html><html><body>\(html)</body></html>".utf8), options: .documentTidyHTML)
        let elements = try document.nodes(forXPath: "//body//*").compactMap { $0 as? XMLElement }
        let names = Set(elements.compactMap { $0.name?.lowercased() })
        #expect(names.isDisjoint(with: ["script", "style", "iframe", "svg", "object", "form", "input", "button", "template", "noscript", "meta", "link", "base", "xmp", "mglyph", "annotation-xml"]))
        for attribute in elements.flatMap({ $0.attributes ?? [] }) {
            let name = attribute.name?.lowercased() ?? "", value = attribute.stringValue?.lowercased() ?? ""
            #expect(!name.hasPrefix("on") && !["style", "id", "srcdoc", "target", "ping", "action", "class"].contains(name), "\(name)")
            if ["href", "src"].contains(name) {
                #expect(value.hasPrefix("https://") || value.hasPrefix("data:image/png;"), "\(value)")
            }
        }
        for raw in ["<script", "<style", "<svg", "<iframe", "javascript:", "pwned"] { #expect(!html.lowercased().contains(raw), "\(raw)") }
        for kept in ["Clicky text", "js link", "good link", "custom text", "https://good.example/x", "https://www.youtube.com/embed/abc"] { #expect(html.contains(kept), "\(kept)") }
    }

    @MainActor @Test func readingAPageRequestsNothing() async throws {
        // A real listener on this Mac, because the web view does not go through the pretend site.
        let connections = Mutex(0)
        let listener = try await listen { connection in
            connections.withLock { $0 += 1 }
            connection.cancel()
        }
        defer { listener.cancel() }
        let root = "http://127.0.0.1:\(try #require(listener.port).rawValue)"

        let page = LoadedPage(data: Data(Site.article("""
        <img src="\(root)/img"><img data-src="\(root)/lazy.png"><noscript><img src="\(root)/noscript.png"></noscript><iframe src="\(root)/frame"></iframe>
        <video src="\(root)/video" autoplay></video><object data="\(root)/object"></object><embed src="\(root)/embed"><p style="background:url(\(root)/bg)">x</p>
        <script src="\(root)/js"></script><script>fetch('\(root)/fetch'); location = '\(root)/go'</script>
        """, head: "<meta http-equiv=refresh content='0;url=\(root)/refresh'><link rel=stylesheet href='\(root)/css'><link rel=preload as=image href='\(root)/pre'><style>@import '\(root)/import'</style>").utf8),
        url: try #require(URL(string: root)), mimeType: "text/html")
        #expect(try await ArticleReader.read(page).article?.html.contains("\(root)/img") == true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(connections.withLock { $0 } == 0)

        _ = try? await URLSession.shared.data(from: #require(URL(string: root)))
        #expect(connections.withLock { $0 } > 0, "the listener itself must work for this test to mean anything")
    }

    @Test func equationsSurvive() async throws {
        let site = Site()
        site.serve("/m", html: Site.article("<p>So <math display='block' onclick='x()'><mfrac><mi>a</mi><mn>2</mn></mfrac></math></p>"))
        #expect(try await site.html("/m").contains("<math display=\"block\"><mfrac><mi>a</mi><mn>2</mn></mfrac></math>"))
    }

    @Test(arguments: [
        ("text/html; charset=iso-8859-1", String.Encoding.isoLatin1, ""),
        ("text/html", .isoLatin1, ""),
        ("text/html", .shiftJIS, "<meta charset='shift_jis'>"),
        ("text/html", .utf8, ""),
        ("text/html; charset=nonsense", .utf8, ""),
        ("text/html", .utf16, ""),
    ]) func textIsDecodedWithItsOwnEncoding(type: String, encoding: String.Encoding, head: String) async throws {
        let site = Site()
        let word = encoding == .shiftJIS ? "日本語" : "Café señor"
        site.serve("/c", type: type, data: try #require(Site.article("<p>\(word)</p>", head: head).data(using: encoding)))
        #expect(try await site.html("/c").contains(word))
    }

    @Test func unreadablePagesAreRefused() async throws {
        let site = Site()
        site.serve("/empty", html: "<html><body></body></html>")
        site.serve("/app", html: "<html><body><div id=root></div><noscript>You need to enable JavaScript to run this app.</noscript></body></html>")
        await #expect(throws: ImportError.unreadablePage) { try await site.importer.fetch(site.url("/empty")) }
        await #expect(throws: ImportError.unreadablePage) { try await site.importer.fetch(site.url("/app")) }
    }

    // MARK: PDFs and papers

    @Test func pdfsAreFoundByTypeOrContent() async throws {
        let site = Site()
        site.serve("/files/My%20Paper.pdf", type: "application/pdf", data: Site.pdf())
        site.serve("/download", type: "application/octet-stream", data: Site.pdf(title: "On the motion of tides"))
        site.serve("/mislabelled.pdf", type: "text/html", data: Site.pdf())
        site.serve("/word", type: "application/pdf", data: Site.pdf(title: "Microsoft Word - draft.docx"))
        let first = try await site.importer.fetch(site.url("/files/My%20Paper.pdf"))
        #expect(first.name == "My Paper.pdf" && first.kind == .pdf && first.data == Site.pdf() && first.article == nil)
        #expect(try await site.importer.fetch(site.url("/download")).name == "On the motion of tides")
        #expect(try await site.importer.fetch(site.url("/mislabelled.pdf")).kind == .pdf)
        #expect(try await site.importer.fetch(site.url("/word")).name == "word")
        site.serve("/folder/", type: "application/pdf", data: Site.pdf())
        #expect(try await site.importer.fetch(site.url("/folder/")).name == "document.pdf")
        site.serve("/get", type: "application/pdf", disposition: "attachment; filename=\"tides 2024.pdf\"", data: Site.pdf())
        #expect(try await site.importer.fetch(site.url("/get")).name == "tides 2024.pdf")
    }

    @Test func pagesSentInPlaceOfAPDFAreReadAsPages() async throws {
        let site = Site()
        site.serve("/paper.pdf", type: "application/pdf", data: Data(Site.article("<p>Please choose a copy</p>").utf8))
        site.serve("/broken.pdf", type: "application/pdf", data: Data("nothing".utf8))
        site.serve("/cut.pdf", type: "application/pdf", data: Data("%PDF-1.7 then nothing".utf8))
        #expect(try await site.importer.fetch(site.url("/paper.pdf")).kind == .web)
        await #expect(throws: ImportError.damagedPDF) { try await site.importer.fetch(site.url("/broken.pdf")) }
        await #expect(throws: ImportError.damagedPDF) { try await site.importer.fetch(site.url("/cut.pdf")) }
    }

    @Test(arguments: ["https://arxiv.org/abs/1706.03762", "http://www.arxiv.org/pdf/1706.03762.pdf", "https://doi.org/10.48550/arXiv.1706.03762"])
    func arXivLinksBecomeTheNamedPDF(link: String) async throws {
        let site = Site()
        site.serve("https://arxiv.org/pdf/1706.03762", type: "application/pdf", data: Site.pdf(title: "Wrong embedded title"))
        site.serve("https://arxiv.org/abs/1706.03762", html: "<meta name='citation_title' content='Attention Is All\n You Need'>")
        let item = try await site.importer.fetch(#require(URL(string: link)))
        #expect(item.kind == .pdf && item.name == "Attention Is All You Need")
    }

    @Test func arXivPapersImportWithoutTheirMetadata() async throws {
        let site = Site()
        site.serve("https://arxiv.org/pdf/hep-th/9711200v3", type: "application/pdf", data: Site.pdf())
        #expect(try await site.importer.fetch(#require(URL(string: "https://arxiv.org/abs/hep-th/9711200v3"))).name == "arXiv hep-th/9711200v3")
    }

    @Test func doisFollowToThePDFOrElseThePage() async throws {
        let site = Site()
        let landing = Site.article("<p>Abstract</p>", head: "<title>Tides | Journal</title><meta name=citation_title content='Tides'><meta name=citation_pdf_url content='/tides.pdf'>")
        site.redirect("https://dx.doi.org/10.1000/open", to: site.url("/open"))
        site.redirect("https://doi.org/10.1000/closed", to: site.url("/sub/closed"))
        site.serve("/open", html: landing)
        site.serve("/tides.pdf", type: "application/pdf", data: Site.pdf())
        site.serve("/sub/closed", html: landing.replacingOccurrences(of: "/tides.pdf", with: "/denied.pdf"))
        site.serve("/denied.pdf", status: 403, html: "no")
        let open = try await site.importer.fetch(#require(URL(string: "http://dx.doi.org/10.1000/open")))
        #expect(open.kind == .pdf && open.name == "Tides")
        let closed = try await site.importer.fetch(#require(URL(string: "https://doi.org/10.1000/closed")))
        #expect(closed.kind == .web && closed.name == "Tides" && closed.article?.url == site.url("/sub/closed").absoluteString)
        // A page opened directly stays a page, as on the web.
        #expect(try await site.importer.fetch(site.url("/open")).kind == .web)
    }

    @Test func paperLinksAreRecognised() throws {
        func link(_ text: String) throws -> PaperLink? { PaperLink(try #require(URL(string: text))) }
        #expect(try link("https://arxiv.org/abs/2401.00001v2?context=cs#x") == .arXiv(id: "2401.00001v2"))
        #expect(try link("https://arxiv.org/abs/math.GT/0309136") == .arXiv(id: "math.GT/0309136"))
        #expect(try link("https://arxiv.org/html/2401.00001") == nil)
        #expect(try link("https://arxiv.org/abs/../../evil") == nil)
        #expect(try link("https://notarxiv.org/abs/2401.00001") == nil)
        #expect(try link("https://doi.org/") == nil)
        #expect(try link("http://dx.doi.org/10.1/a") == .doi(#require(URL(string: "https://dx.doi.org/10.1/a"))))
    }

    // MARK: Failures

    @Test(arguments: ["ftp://example.com/a.pdf", "file:///etc/passwd", "javascript:alert(1)", "example.com", "https://"])
    func otherLinksAreRefused(link: String) async throws {
        let url = try #require(URL(string: link))
        await #expect(throws: ImportError.unsupportedLink) { try await Site().importer.fetch(url) }
    }

    @Test func redirectsOutsideTheWebAreRefused() async throws {
        let site = Site()
        site.redirect("/away", to: URL(filePath: "/etc/passwd"))
        await #expect(throws: ImportError.unsupportedLink) { try await site.importer.fetch(site.url("/away")) }
    }

    @Test func failuresAreExplained() async throws {
        let site = Site()
        site.serve("/secret", status: 403, html: Site.article("<p>Denied</p>"))
        site.serve("/data", type: "application/json", data: Data("{}".utf8))
        site.fail("/slow", .timedOut)
        site.fail("/offline", .notConnectedToInternet)
        site.fail("/stopped", .cancelled)
        site.fail("/dropped", .networkConnectionLost)
        site.fail("/unknown", .cannotFindHost)
        await #expect(throws: ImportError.status(403, host: site.host)) { try await site.importer.fetch(site.url("/secret")) }
        await #expect(throws: ImportError.status(404, host: site.host)) { try await site.importer.fetch(site.url("/nowhere")) }
        await #expect(throws: ImportError.unsupportedContent("application/json")) { try await site.importer.fetch(site.url("/data")) }
        await #expect(throws: ImportError.timedOut) { try await site.importer.fetch(site.url("/slow")) }
        await #expect(throws: ImportError.offline) { try await site.importer.fetch(site.url("/offline")) }
        await #expect(throws: CancellationError.self) { try await site.importer.fetch(site.url("/stopped")) }
        await #expect(throws: ImportError.hostNotFound(site.host)) { try await site.importer.fetch(site.url("/unknown")) }
        // The site hung up. That says nothing about the reader's own connection.
        await #expect(throws: ImportError.connectionFailed(site.host)) { try await site.importer.fetch(site.url("/dropped")) }
    }

    /// URL-05, URL-06, URL-10.
    @Test func asksLikeABrowserAndKeepsTheFinalAddress() async throws {
        let server = try await LoopbackServer(.init(headers: ["Content-Type": "text/html"], pieces: [Data(Site.article("<p>x</p>").utf8)]))
        let item = try await WebImporter().fetch(server.origin.appending(path: "a"))
        let request = try #require(server.requests.last)
        #expect(request.method == "GET" && request.headers["user-agent"]?.hasPrefix("Mozilla/5.0") == true)
        #expect(request.headers["accept"]?.hasPrefix("text/html,application/xhtml+xml") == true)
        #expect(item.name == "127.0.0.1", "a page without a title is named by its host")
        #expect(PageLoader.Limits().idleTimeout == 10)

        let site = Site()
        site.redirect("/short", to: site.url("/long/address"))
        site.serve("/long/address", html: Site.article("<p>x</p>"))
        #expect(try await site.importer.fetch(site.url("/short")).article?.url == site.url("/long/address").absoluteString)
    }

    @Test func largeFilesAreRefused() async throws {
        let site = Site(limits: .init(page: 1_000, file: 5_000))
        site.serve("/page", html: Site.article(String(repeating: "<p>word</p>", count: 200)))
        site.serve("/sniffed", type: "", data: Data(("<!doctype html>" + String(repeating: "x", count: 2_000)).utf8))
        site.serve("/file.pdf", type: "application/pdf", data: Site.pdf() + Data(count: 6_000))
        for path in ["/page", "/sniffed", "/file.pdf"] {
            await #expect(throws: ImportError.tooLarge) { try await site.importer.fetch(site.url(path)) }
        }
    }

    @Test(arguments: ["", "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: 9000\r\n\r\n<html>"])
    func serversThatStallAreGivenUpAndCanBeCancelled(answer: String) async throws {
        let listener = try await listen { connection in
            connection.start(queue: .global())
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in withExtendedLifetime(connection) {} })
            // Held open by the pending read.
            connection.receive(minimumIncompleteLength: 1 << 20, maximumLength: 1 << 20) { _, _, _, _ in connection.cancel() }
        }
        defer { listener.cancel() }
        let port = try #require(listener.port).rawValue
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/"))
        await #expect(throws: ImportError.timedOut) {
            try await WebImporter(limits: .init(idleTimeout: 1), configuration: { .ephemeral }).fetch(url)
        }
        let task = Task { try await WebImporter().fetch(url) }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private func listen(_ handler: @escaping @Sendable (NWConnection) -> Void) async throws -> NWListener {
        let listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = handler
        let states = AsyncStream<NWListener.State> { stream in listener.stateUpdateHandler = { stream.yield($0) } }
        listener.start(queue: .global())
        for await state in states {
            if case .failed(let error) = state { throw error }
            if state == .ready { break }
        }
        return listener
    }

    // MARK: Plain http

    @Test func httpsIsUsedWhenItWorks() async throws {
        let site = Site()
        site.serve("http://\(site.host)/a", html: Site.article("<p>Plain copy</p>"))
        site.serve("/a", html: Site.article("<p>Secure copy</p>"))
        site.redirect("/moved", to: site.plain("/a"))
        for link in [site.plain("/a"), site.url("/moved")] {
            #expect(try await site.importer.fetch(link).article?.url == site.url("/a").absoluteString)
        }
        // An error over https is the site's answer, not a reason to try without it.
        site.serve("/refused", status: 403, html: "no")
        site.serve("http://\(site.host)/refused", html: Site.article("<p>Plain copy</p>"))
        await #expect(throws: ImportError.status(403, host: site.host)) { try await site.importer.fetch(site.plain("/refused")) }
    }

    @Test(arguments: [URLError.Code.cannotConnectToHost, .secureConnectionFailed, .networkConnectionLost, .timedOut])
    func httpIsUsedWhenThereIsNoHTTPS(code: URLError.Code) async throws {
        let site = Site()
        site.fail("/a", code)
        site.serve("http://\(site.host)/a", html: Site.article("<p>Plain copy</p>"))
        #expect(try await site.importer.fetch(site.plain("/a")).article?.url == site.plain("/a").absoluteString)
        // Never for a link that asked for https.
        await #expect(throws: ImportError.self) { try await site.importer.fetch(site.url("/a")) }
    }

    @Test func httpIsNeverUsedAfterACertificateError() async throws {
        let site = Site()
        for (path, code, info) in [
            ("/a", URLError.Code.serverCertificateUntrusted, [:]), ("/b", .serverCertificateHasBadDate, [:]),
            ("/c", .secureConnectionFailed, ["NSErrorPeerCertificateChainKey": "seen"]),
        ] {
            site.fail(path, code, info)
            site.serve("http://\(site.host)\(path)", html: Site.article("<p>Plain copy</p>"))
            await #expect(throws: ImportError.insecure(site.host)) { try await site.importer.fetch(site.plain(path)) }
        }
    }

    @Test func sitesThatSendHTTPSBackToHTTPAreFollowedOnce() async throws {
        let site = Site()
        site.redirect("/a", to: site.plain("/a"))
        site.serve("http://\(site.host)/a", html: Site.article("<p>Plain copy</p>"))
        #expect(try await site.importer.fetch(site.url("/a")).article?.url == site.plain("/a").absoluteString)
        site.redirect("/loop", to: site.plain("/loop"))
        site.redirect("http://\(site.host)/loop", to: site.plain("/loop"))
        await #expect(throws: ImportError.connectionFailed(site.host)) { try await site.importer.fetch(site.url("/loop")) }
    }

    @Test func passwordsInLinksAreNotSentOverHTTP() async throws {
        let site = Site()
        site.fail("https://me:pw@\(site.host)/a", .cannotConnectToHost)
        site.serve("http://me:pw@\(site.host)/a", html: Site.article("<p>Plain copy</p>"))
        await #expect(throws: ImportError.passwordOverHTTP(site.host)) { try await site.importer.fetch(#require(URL(string: "http://me:pw@\(site.host)/a"))) }
    }

    @Test func loopbackAddressesAreRecognised() throws {
        for host in ["localhost", "LOCALHOST:80", "a.localhost", "127.0.0.1:1234", "127.9.9.9", "[::1]:8000"] {
            #expect(try #require(URL(string: "http://\(host)/v1")).isLoopback, "\(host)")
        }
        for host in ["127.0.0.1.evil.com", "localhost.evil.com", "192.168.1.2", "10.0.0.1", "lab", "box.local", "[fe80::1]", "0.0.0.0"] {
            #expect(try !#require(URL(string: "http://\(host)/v1")).isLoopback, "\(host)")
        }
    }

    @MainActor @Test func aStuckReaderTimesOut() async throws {
        await #expect(throws: ImportError.readerFailed) { try await ArticleReader().run("while (true) {}", arguments: [:], timeout: .seconds(1)) }
        let page = LoadedPage(data: Data(Site.article("<p>x</p>").utf8), url: URL(filePath: "/"), mimeType: "text/html")
        await #expect(throws: ImportError.readerFailed) { try await ArticleReader.read(page, timeout: .zero) }
        let task = Task { try await ArticleReader.read(page) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func leftoverPDFTitlesAreIgnored() {
        #expect(WebImporter.realTitle("  Deep  learning ") == "Deep learning")
        for title in ["Microsoft Word - a b", "untitled", "paper final.dvi", "arXiv:1706.03762v5 [cs.CL]", "x"] { #expect(WebImporter.realTitle(title) == nil) }
    }
}

/// A pretend website with its own host, answered inside the process.
final class Site: Sendable {
    enum Answer: Sendable {
        case data(status: Int, headers: [String: String], Data)
        case redirect(URL)
        case failure(URLError.Code, [String: String])
    }

    let host = "site-\(UUID().uuidString.lowercased()).example"
    private let limits: PageLoader.Limits

    init(limits: PageLoader.Limits = .init()) {
        self.limits = limits
        Self.all.withLock { $0[host] = [:] }
    }

    var importer: WebImporter {
        let host = host
        return WebImporter(limits: limits) {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [SiteProtocol.self]
            configuration.httpAdditionalHeaders = ["X-Site": host]
            return configuration
        }
    }

    func url(_ path: String) -> URL { URL(string: "https://\(host)\(path)")! }
    func plain(_ path: String) -> URL { URL(string: "http://\(host)\(path)")! }
    func html(_ path: String) async throws -> String { String(decoding: try await importer.fetch(url(path)).data, as: UTF8.self) }

    func serve(_ path: String, status: Int = 200, type: String = "text/html", disposition: String? = nil, data: Data) {
        var headers = type.isEmpty ? [:] : ["Content-Type": type]
        headers["Content-Disposition"] = disposition
        set(path, .data(status: status, headers: headers, data))
    }
    func serve(_ path: String, status: Int = 200, html: String) { serve(path, status: status, data: Data(html.utf8)) }
    func redirect(_ path: String, to url: URL) { set(path, .redirect(url)) }
    func fail(_ path: String, _ code: URLError.Code, _ info: [String: String] = [:]) { set(path, .failure(code, info)) }
    private func set(_ path: String, _ answer: Answer) {
        let key = path.hasPrefix("/") ? url(path).absoluteString : path
        Self.all.withLock { $0[host]?[key] = answer }
    }

    fileprivate static let all = Mutex<[String: [String: Answer]]>([:])

    static func article(_ body: String, head: String = "") -> String {
        let filler = String(repeating: "<p>The tide rises, the tide falls, and careful readers, who have seen it before, write down when it does so.</p>", count: 8)
        return "<!DOCTYPE html><html><head>\(head)</head><body><article>\(filler)\(body)</article></body></html>"
    }

    static func pdf(title: String? = nil) -> Data {
        var parts = ["%PDF-1.4\n"]
        let objects = [
            "<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1>>",
            "<</Type/Page/Parent 2 0 R/MediaBox[0 0 100 100]>>", "<<\(title.map { "/Title(\($0))" } ?? "")>>",
        ]
        var offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(parts.joined().utf8.count)
            parts.append("\(index + 1) 0 obj\(object)endobj\n")
        }
        let start = parts.joined().utf8.count
        let table = offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        parts.append("xref\n0 5\n0000000000 65535 f \n\(table)trailer<</Size 5/Root 1 0 R/Info 4 0 R>>\nstartxref\n\(start)\n%%EOF\n")
        return Data(parts.joined().utf8)
    }
}

private final class SiteProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let client, let url = request.url else { return }
        // Tests run side by side and share hosts such as doi.org, so each request says whose site it wants.
        let owner = request.value(forHTTPHeaderField: "X-Site") ?? ""
        let answer = Site.all.withLock { sites in
            sites[owner]?[url.absoluteString]
        }
        func respond(_ status: Int, _ headers: [String: String]) -> HTTPURLResponse {
            HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: headers)!
        }
        switch answer ?? .data(status: 404, headers: [:], Data()) {
        case .data(let status, let headers, let data):
            client.urlProtocol(self, didReceive: respond(status, headers), cacheStoragePolicy: .notAllowed)
            client.urlProtocol(self, didLoad: data)
            client.urlProtocolDidFinishLoading(self)
        case .redirect(let target):
            var next = URLRequest(url: target)
            next.setValue(owner, forHTTPHeaderField: "X-Site")
            client.urlProtocol(self, wasRedirectedTo: next, redirectResponse: respond(302, ["Location": target.absoluteString]))
        case .failure(let code, let info):
            let info = (info as [String: Any]).merging([NSURLErrorFailingURLErrorKey: url]) { $1 }
            client.urlProtocol(self, didFailWithError: URLError(code, userInfo: info))
        }
    }
}
