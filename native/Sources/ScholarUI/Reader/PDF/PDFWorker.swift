import Foundation
import PDFKit

/// Reads the PDF away from the main thread. It opens its own copy, because a `PDFDocument` must not be
/// shared between threads. Callers ask for little at a time, so requests interleave.
actor PDFWorker {
    private let url: URL
    private let password: String?
    private var opened: PDFDocument?
    private var strings: [Int: String] = [:]
    /// Pages whose text layout PDFKit is holding on to.
    private var pagesRead = 0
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
        // PDFKit never lets go of a page's layout, so reading a long document would keep hundreds of
        // megabytes. Reopening takes a few milliseconds.
        pagesRead += 1
        if pagesRead == 64 {
            pagesRead = 0
            opened = nil
        }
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
    func image(ofPage number: Int, side: CGFloat, isDark: Bool = false) -> CGImage? {
        guard let page = page(number) else { return nil }
        return autoreleasepool {
            let size = PageGeometry(page: page).displaySize
            guard size.width > 0, size.height > 0 else { return nil }
            let scale = side / max(size.width, size.height)
            let width = max(1, Int((size.width * scale).rounded())), height = max(1, Int((size.height * scale).rounded()))
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            let paint: (CGContext) -> Void = { ctx in
                ctx.saveGState()
                ctx.interpolationQuality = .high
                ctx.scaleBy(x: scale, y: scale)
                page.draw(with: .cropBox, to: ctx)
                ctx.restoreGState()
            }
            if isDark {
                DarkPaper.draw(in: context, rect: rect, content: paint)
            } else {
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(rect)
                paint(context)
            }
            return context.makeImage()
        }
    }

    func pngOfPage(_ number: Int, side: CGFloat) -> Data? {
        image(ofPage: number, side: side).flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}

extension CGPoint {
    /// PDF destinations mark a missing coordinate with a huge value.
    var specified: CGPoint? {
        let limit = CGFloat(kPDFDestinationUnspecifiedValue) / 2
        return y < limit ? CGPoint(x: x < limit ? x : 0, y: y) : nil
    }
}
