import Foundation
import PDFKit

/// Reads text and outline from a PDF. `PDFDocument` is not thread-safe, so each call opens its own.
enum PDFTextReader {
    /// With `wholeText` nothing is cut at the references and the outline is not worked out, which suits searching.
    static func read(_ url: URL, password: String = "", wholeText: Bool = false) throws -> ExtractedDocument {
        guard let document = PDFDocument(url: url) else { throw ExtractionError.damagedPDF }
        if document.isLocked, !document.unlock(withPassword: password) { throw ExtractionError.lockedPDF }
        guard document.pageCount > 0 else { throw ExtractionError.damagedPDF }

        var sections = wholeText ? [] : PDFOutlineReader.sections(of: document)
        let needsHeadings = !wholeText && sections.isEmpty
        var pages: [DocumentText.Page] = []
        var lines: [HeadingDetector.Line] = []
        pages.reserveCapacity(document.pageCount)
        for index in 0..<document.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let text = page.string ?? ""
                pages.append(.init(number: index + 1, text: text))
                if needsHeadings { lines += self.lines(of: text, on: page, number: index + 1) }
            }
        }
        if !wholeText { pages = References.strip(from: pages, pageCount: document.pageCount) }
        if needsHeadings { sections = HeadingDetector.headings(in: lines) }
        let text = DocumentText(pages: pages.map { .init(number: $0.number, text: normalized($0.text)) })
        return ExtractedDocument(text: text, sections: OutlineBuilder.closeSections(sections, pageCount: document.pageCount))
    }

    /// Lines with the height they are printed at. `attributedString` has the font sizes but is four times slower.
    private static func lines(of text: String, on page: PDFPage, number: Int) -> [HeadingDetector.Line] {
        var lines: [HeadingDetector.Line] = []
        let string = text as NSString
        func height(_ range: NSRange) -> Double? {
            page.selection(for: range).map { Double($0.bounds(for: page).height) }.flatMap { $0 > 0 ? $0 : nil }
        }
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byLines) { line, range, _, _ in
            guard let line, range.length > 3 else { return }
            // A symbol can make a line look tall, so a short one is as large as its smallest word.
            var size = height(range)
            if range.length < 80 {
                for word in line.split(separator: " ") where word.utf16.count > 2 {
                    let offset = line.utf16.distance(from: line.startIndex, to: word.startIndex)
                    if let wordHeight = height(NSRange(location: range.location + offset, length: word.utf16.count)) { size = min(size ?? wordHeight, wordHeight) }
                }
            }
            lines.append(.init(page: number, text: line, size: size))
        }
        return lines
    }

    private static func normalized(_ text: String) -> String {
        UTF16Text(text.replacingOccurrences(of: "\0", with: "")).collapsingWhitespace().string
    }
}

extension DocumentExtractor {
    /// Reads a protected PDF once the reader has asked for its password. Nothing is cached.
    public static func extractPDF(at url: URL, password: String) async throws -> ExtractedDocument {
        try PDFTextReader.read(url, password: password)
    }
}

enum References {
    /// Drops the bibliography and what follows it: starting at the first "References" or "Bibliography" found
    /// in about the last 30% of the pages.
    static func strip(from pages: [DocumentText.Page], pageCount: Int) -> [DocumentText.Page] {
        let firstCandidate = max(1, Int(Double(pageCount) * 0.7))
        for (index, page) in pages.enumerated() where page.number >= firstCandidate {
            guard let match = page.text.range(of: pattern, options: .regularExpression) else { continue }
            var kept = Array(pages[..<index])
            let before = String(page.text[..<match.lowerBound])
            if !UTF16Text(before).trimmed().isEmpty { kept.append(.init(number: page.number, text: before)) }
            // A short document can open with the word. Keep it all rather than return nothing.
            return kept.contains { !UTF16Text($0.text).trimmed().isEmpty } ? kept : pages
        }
        return pages
    }

    private static let pattern = "(?<![A-Za-z0-9_])(?:References|REFERENCES|Bibliography|BIBLIOGRAPHY)(?![A-Za-z0-9_])"
}

enum PDFOutlineReader {
    static func sections(of document: PDFDocument) -> [DocumentSection] {
        guard let root = document.outlineRoot else { return [] }
        var sections: [DocumentSection] = []
        append(childrenOf: root, level: 0, in: document, to: &sections)
        return sections
    }

    private static func append(childrenOf parent: PDFOutline, level: Int, in document: PDFDocument, to sections: inout [DocumentSection]) {
        // Damaged files can contain outlines that loop.
        guard level < 32 else { return }
        for index in 0..<parent.numberOfChildren where sections.count < 5000 {
            guard let item = parent.child(at: index) else { continue }
            let title = UTF16Text((item.label ?? "").replacingOccurrences(of: "\0", with: "")).collapsingWhitespace().string
            let position = sections.count
            let destination = item.destination ?? (item.action as? PDFActionGoTo)?.destination
            let page = destination?.page.flatMap { target in
                let index = document.index(for: target)
                return (0..<document.pageCount).contains(index) ? index + 1 : nil
            }
            // Without a destination, use the page of the first item inside, or of the item before.
            let fallback = sections.last?.startPage ?? 1
            var section = DocumentSection(title: title.isEmpty ? "Untitled" : title, startPage: page ?? fallback, endPage: page ?? fallback, level: level)
            if page != nil, let destination { section.startOffset = offset(of: destination) }
            sections.append(section)
            append(childrenOf: item, level: level + 1, in: document, to: &sections)
            if page == nil, position + 1 < sections.count { sections[position].startPage = sections[position + 1].startPage }
        }
    }

    /// PDFKit uses the unrotated page's bottom-left origin. Page-only destinations may have an unspecified point.
    private static func offset(of destination: PDFDestination) -> Double? {
        guard let page = destination.page else { return nil }
        let box = page.bounds(for: .cropBox).intersection(page.bounds(for: .mediaBox))
        guard !box.isEmpty else { return nil }
        let point = destination.point
        let fraction = switch (page.rotation % 360 + 360) % 360 {
        case 90: (point.x - box.minX) / box.width
        case 180: (point.y - box.minY) / box.height
        case 270: (box.maxX - point.x) / box.width
        default: (box.maxY - point.y) / box.height
        }
        return fraction > 0 && fraction < 1 ? fraction * 100 : nil
    }
}

enum OutlineBuilder {
    /// A section ends where the next one at its own level or above begins, so a chapter includes its
    /// subsections. The web app ended a chapter at its first subsection. That is the page before the next
    /// heading, or its page too when the heading is partway down it.
    static func closeSections(_ sections: [DocumentSection], pageCount: Int) -> [DocumentSection] {
        var closed = sections
        // Where the sections still ahead end their predecessors, nearest last, with levels that only increase toward the end.
        var ahead: [(level: Int, endsBefore: Int)] = []
        for index in sections.indices.reversed() {
            let section = sections[index]
            while let next = ahead.last, next.level > section.level { ahead.removeLast() }
            closed[index].endPage = max(section.startPage, ahead.last.map { $0.endsBefore } ?? pageCount)
            ahead.append((section.level, section.startsPartwayDownPage ? section.startPage : section.startPage - 1))
        }
        return closed
    }
}
