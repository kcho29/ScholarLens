import PDFKit
import ScholarCore

extension TextSelection {
    /// The part of a PDF selection on each page it touches, in page order.
    @MainActor static func parts(of selection: PDFSelection, in document: PDFDocument) -> [TextSelection] {
        selection.pages
            .sorted { document.index(for: $0) < document.index(for: $1) }
            .compactMap { TextSelection(selection, on: $0, in: document) }
    }

    /// One rect per line. nil when nothing but whitespace is selected on the page.
    @MainActor init?(_ selection: PDFSelection, on page: PDFPage, in document: PDFDocument) {
        let ranges = (0..<selection.numberOfTextRanges(on: page)).map { selection.range(at: $0, on: page) }.filter { $0.length > 0 }
        let pieces = ranges.compactMap { page.selection(for: $0) }
        let text = pieces.compactMap(\.string).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let geometry = PageGeometry(page: page)
        let rects = pieces.flatMap { $0.selectionsByLine() }
            .map { $0.bounds(for: page) }
            .filter { $0.width > 0 && $0.height > 0 }
            .map(geometry.percentRect)
        let start = ranges.map(\.location).min() ?? 0
        let before = page.string.map { $0 as NSString }.map { string in
            // Whole characters only, so an emoji is never cut in half.
            let location = min(start, string.length)
            let from = location > 100 ? string.rangeOfComposedCharacterSequence(at: location - 100).location : 0
            return string.substring(with: NSRange(location: from, length: location - from))
        }
        self.init(text: text, page: document.index(for: page) + 1, rects: rects, before: before)
    }
}
