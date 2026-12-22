import Foundation
import PDFKit

/// Turns a link into a document: PDFs as they are, web pages as sanitised article HTML.
public struct WebImporter: URLImporting {
    private let configuration: @Sendable () -> URLSessionConfiguration
    private let limits: PageLoader.Limits

    public init() { self.init(configuration: { .ephemeral }) }

    init(limits: PageLoader.Limits = .init(), configuration: @escaping @Sendable () -> URLSessionConfiguration) {
        self.configuration = configuration
        self.limits = limits
    }

    public func fetch(_ url: URL) async throws -> ImportedResource {
        guard url.isWebAddress else { throw ImportError.unsupportedLink }
        do {
            let loader = PageLoader(configuration: configuration(), limits: limits)
            switch PaperLink(url) {
            case .arXiv(let id): return try await arXivPaper(id, loader: loader)
            case .doi(let link): return try await resource(at: link, loader: loader, prefersPDF: true)
            case nil: return try await resource(at: url, loader: loader, prefersPDF: false)
            }
        } catch let error as URLError {
            throw ImportError(error, host: url.host() ?? "The site")
        }
    }

    private func resource(at url: URL, loader: PageLoader, prefersPDF: Bool) async throws -> ImportedResource {
        let page = try await loader.load(url)
        if page.isPDF { return try pdf(page, title: nil) }
        // Shorteners and DOIs can lead to an arXiv page.
        if case .arXiv(let id) = PaperLink(page.url) { return try await arXivPaper(id, loader: loader) }
        guard page.isHTML else {
            throw ["application/pdf", "application/x-pdf"].contains(page.mimeType) ? ImportError.damagedPDF : .unsupportedContent(page.mimeType)
        }
        guard page.data.count <= limits.page else { throw ImportError.tooLarge }

        let read = try await ArticleReader.read(page)
        if prefersPDF, let link = read.paperPDF.flatMap(URL.init(string:)), link.isWebAddress {
            do {
                let file = try await loader.load(link)
                if file.isPDF { return try pdf(file, title: read.paperTitle) }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Usually a paywall. The landing page is still worth having.
            }
        }
        guard let article = read.article else { throw ImportError.unreadablePage }
        return ImportedResource(
            name: Self.name(read.paperTitle) ?? Self.name(article.title) ?? page.url.host() ?? "Article",
            kind: .web,
            data: Data(article.html.utf8),
            article: ArticleInfo(
                url: page.url.absoluteString, byline: Self.tidy(article.byline),
                siteName: Self.tidy(article.siteName), excerpt: Self.tidy(article.excerpt)
            )
        )
    }

    private func arXivPaper(_ id: String, loader: PageLoader) async throws -> ImportedResource {
        guard let pdfURL = PaperLink.arXivPDF(id), let pageURL = PaperLink.arXivPage(id) else { throw ImportError.unsupportedLink }
        async let title: String? = {
            guard let page = try? await loader.load(pageURL), page.isHTML else { return nil }
            return try? await ArticleReader.read(page, metadataOnly: true).paperTitle
        }()
        let file = try await loader.load(pdfURL)
        guard file.isPDF else { throw ImportError.damagedPDF }
        return try pdf(file, title: await title ?? "arXiv \(id)")
    }

    private func pdf(_ page: LoadedPage, title: String?) throws -> ImportedResource {
        guard let document = PDFDocument(data: page.data) else { throw ImportError.damagedPDF }
        let embedded = document.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String
        let name = Self.name(title) ?? Self.name(embedded.flatMap(Self.realTitle)) ?? Self.filename(page)
        return ImportedResource(name: name, kind: .pdf, data: page.data)
    }

    /// Many PDFs carry a title left behind by the tool that made them.
    static func realTitle(_ title: String) -> String? {
        let title = title.collapsingWhitespace
        let lower = title.lowercased()
        let isLeftover = ["microsoft ", "untitled", "arxiv:", "doi:", "title", "/"].contains { lower.hasPrefix($0) }
            || lower.wholeMatch(of: /.*\.[a-z]{2,5}/) != nil
        return isLeftover || !title.contains(" ") ? nil : title
    }

    static func filename(_ page: LoadedPage) -> String {
        let last = page.url.path().hasSuffix("/") ? "" : page.url.lastPathComponent
        if last.lowercased().hasSuffix(".pdf") { return name(last) ?? "document.pdf" }
        // Without a filename from the server this repeats the address or says "Unknown".
        if let suggested = page.suggestedFilename, suggested.lowercased().hasSuffix(".pdf"), !suggested.hasPrefix("Unknown") {
            return name(suggested) ?? "document.pdf"
        }
        return name(last) ?? "document.pdf"
    }

    private static func name(_ text: String?) -> String? {
        guard let text = tidy(text) else { return nil }
        return text.count > 200 ? text.prefix(199).trimmingCharacters(in: .whitespaces) + "…" : text
    }

    private static func tidy(_ text: String?) -> String? {
        guard let text else { return nil }
        let clean = String(String.UnicodeScalarView(text.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 })).collapsingWhitespace
        return clean.isEmpty ? nil : clean
    }
}
