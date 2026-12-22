import Foundation
import PDFKit
import ScholarCore

struct OutlineEntry: Sendable, Hashable, Identifiable {
    var id: Int
    var title: String
    var level: Int
    /// 1-based. nil when the entry leads nowhere in this document.
    var page: Int?
    /// Where on the page, in page space, when the PDF says.
    var point: CGPoint?
}

/// Reads the PDF away from the main thread. It opens its own copy, because a `PDFDocument` must not be
/// shared between threads. Callers ask for little at a time, so requests interleave.
actor PDFWorker {
    private let url: URL
    private let password: String?
    private var opened: PDFDocument?
    private var strings: [Int: String] = [:]
    private var citations: CitationIndex?

    init(url: URL, password: String?) {
        self.url = url
        self.password = password
    }

    private var document: PDFDocument? {
        if let opened { return opened }
        guard let document = PDFDocument(url: url) else { return nil }
        if document.isLocked, let password { document.unlock(withPassword: password) }
        opened = document.isLocked ? nil : document
        return opened
    }

    private func page(_ number: Int) -> PDFPage? {
        guard let document, (1...max(1, document.pageCount)).contains(number) else { return nil }
        return document.page(at: number - 1)
    }

    private func string(_ number: Int) -> String {
        if let known = strings[number] { return known }
        let text = autoreleasepool { page(number)?.string ?? "" }
        strings[number] = text
        return text
    }

    func matches(of pattern: NSRegularExpression, in pages: ClosedRange<Int>) -> [TextMatch] {
        pages.flatMap { number -> [TextMatch] in
            if Task.isCancelled { return [] }
            let text = string(number)
            return pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count))
                .map { TextMatch(page: number, range: $0.range) }
        }
    }

    func references(_ numbers: [Int]) -> [ReferenceEntry]? {
        if citations == nil {
            let count = document?.pageCount ?? 0
            citations = CitationIndex(pages: count > 0 ? (1...count).map(string) : [])
        }
        return citations?.lookup(numbers)
    }

    /// The page as shown, fitted into a square of `side` pixels.
    func image(ofPage number: Int, side: CGFloat) -> CGImage? {
        guard let page = page(number) else { return nil }
        return autoreleasepool {
            let size = PageGeometry(page: page).displaySize
            guard size.width > 0, size.height > 0 else { return nil }
            let scale = side / max(size.width, size.height)
            let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .high
            context.scaleBy(x: scale, y: scale)
            page.draw(with: .cropBox, to: context)
            return context.makeImage()
        }
    }

    func pngOfPage(_ number: Int, side: CGFloat) -> Data? {
        image(ofPage: number, side: side).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// Outlines can be broken: loops, thousands of entries, links to nowhere.
    func outline(limit: Int = 5000) -> [OutlineEntry] {
        guard let document, let root = document.outlineRoot else { return [] }
        var entries: [OutlineEntry] = []
        func visit(_ parent: PDFOutline, level: Int) {
            guard level < 16 else { return }
            for index in 0..<parent.numberOfChildren {
                guard entries.count < limit, let item = parent.child(at: index) else { return }
                let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination
                let pageIndex = destination?.page.map(document.index(for:)) ?? NSNotFound
                let title = (item.label ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
                entries.append(OutlineEntry(
                    id: entries.count, title: title.isEmpty ? "Untitled" : title, level: level,
                    page: pageIndex == NSNotFound ? nil : pageIndex + 1, point: destination?.point.specified))
                visit(item, level: level + 1)
            }
        }
        visit(root, level: 0)
        return entries
    }

    /// Text and sections for a document the app's extractor could not open because it was locked.
    func extracted() -> ExtractedDocument {
        let count = document?.pageCount ?? 0
        let pages = count > 0 ? (1...count).map { DocumentText.Page(number: $0, text: string($0)) } : []
        let entries = outline().compactMap { entry in entry.page.map { (entry, $0) } }
        let sections = entries.enumerated().map { index, item in
            let next = index + 1 < entries.count ? entries[index + 1].1 - 1 : count
            return DocumentSection(title: item.0.title, startPage: item.1, endPage: max(item.1, next), level: item.0.level)
        }
        return ExtractedDocument(text: DocumentText(pages: pages), sections: sections)
    }
}

extension CGPoint {
    /// PDF destinations mark a missing coordinate with a huge value.
    var specified: CGPoint? {
        let limit = CGFloat(kPDFDestinationUnspecifiedValue) / 2
        return y < limit ? CGPoint(x: x < limit ? x : 0, y: y) : nil
    }
}
