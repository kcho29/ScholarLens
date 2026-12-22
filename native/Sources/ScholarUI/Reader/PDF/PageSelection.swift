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
        let offset = page.string.flatMap { string in ranges.map(\.location).min().flatMap { Self.collapsedOffset(of: $0, in: string) } }
        self.init(text: text, page: document.index(for: page) + 1, rects: rects, offset: offset)
    }

    /// Where the UTF-16 `offset` in `text` lands once whitespace is collapsed as `offset` documents.
    /// Whitespace at the offset itself is skipped, since a selection's text is trimmed.
    static func collapsedOffset(of offset: Int, in text: String) -> Int? {
        var result = 0, position = 0, pendingSpace = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                pendingSpace = result > 0
            } else {
                if pendingSpace { result += 1 }
                pendingSpace = false
                if position >= offset { return result }
                result += UTF16.width(scalar)
            }
            position += UTF16.width(scalar)
        }
        return nil
    }
}
