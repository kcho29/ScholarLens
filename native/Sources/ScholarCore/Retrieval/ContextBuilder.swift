import Foundation

/// Chooses which document text goes to the model. Everything here is a pure function.
/// Budgets are in UTF-16 units and match the web app.
public enum ContextBuilder {
    // MARK: Document chat

    /// Context for a question about one document: the chosen sections, or the pages that best match the question.
    public static func documentContext(_ text: DocumentText, sections: [DocumentSection] = [], query: String) -> String {
        guard text.hasText else { return "" }
        let chosen = sections.isEmpty ? "" : sectionText(text, sections: sections)
        // Sections after the references have no text left, so fall back to the rest of the document.
        guard !chosen.isEmpty else { return relevantPages(text, query: query) }
        let units = UTF16Text(chosen)
        return units.count > 10_000 ? units.prefix(10_000).string + "\n\n[Section text truncated...]" : chosen
    }

    /// Page text for the given sections, each page once. No sections means the whole document.
    public static func sectionText(_ text: DocumentText, sections: [DocumentSection]) -> String {
        guard !sections.isEmpty else { return text.webFullText }
        return labelled(text.pages.filter { page in
            sections.contains { $0.startPage <= page.number && page.number <= $0.endPage }
        })
    }

    /// The first page plus the pages that mention the question's keywords most, within `limit`, in reading order.
    public static func relevantPages(_ text: DocumentText, query: String, limit: Int = 8000) -> String {
        let keywords = Keywords(query, ignoring: stopWords)
        guard !keywords.isEmpty else { return UTF16Text(text.webFullText).prefix(limit).string }

        let passages = Passage.all(in: text, limit: limit)
        let label = 20
        var selected: [Passage] = []
        var used = 0
        if let first = passages.first, first.page == 1 {
            selected.append(first)
            used = first.text.count + label
        }
        let scored = passages.dropFirst(selected.count)
            .map { passage in
                let index = KeywordIndex(passage.text.string)
                return (passage: passage, score: keywords.terms.reduce(0) { $0 + index.wholeWordCount($1) })
            }
            .filter { $0.score > 0 }
            .sorted { ($1.score, $0.passage.order) < ($0.score, $1.passage.order) }
        for (passage, _) in scored where used + passage.text.count + label <= limit {
            selected.append(passage)
            used += passage.text.count + label
        }
        return Passage.join(selected.sorted { $0.order < $1.order })
    }

    // MARK: Project chat

    /// Context for a question about several documents. Each gets an equal share of `limit`; the ones that do
    /// not fit are cut and supplemented with the passages that best match the question.
    public static func projectContext(_ documents: [DocumentSearch.Source], query: String, limit: Int = 20_000) -> String {
        let readable = documents.map { (source: $0, text: UTF16Text($0.text.webFullText)) }.filter { !$0.text.isEmpty }
        guard !readable.isEmpty else { return "" }
        let share = limit / readable.count
        var truncated: [DocumentSearch.Source] = []
        let parts = readable.map { source, text in
            if text.count <= share { return "--- \(source.name) ---\n\(text.string)" }
            truncated.append(source)
            return "--- \(source.name) (truncated) ---\n\(text.prefix(share).string)\n[...document truncated...]"
        }
        var context = "Full text from project documents:\n\n" + parts.joined(separator: "\n\n")
        let excerpts = DocumentSearch.format(DocumentSearch.search(query, in: truncated))
        if !excerpts.isEmpty { context += "\n\nAdditional relevant excerpts from larger documents:\n\n" + excerpts }
        return context
    }

    // MARK: Tutor

    /// Turns "Pages 5-10", "Slide 3" or "5-10" into pages that exist in the document. Reversed ranges are
    /// swapped. Anything else, or a range entirely outside the document, means the whole document.
    public static func pageRange(for scope: String, in text: DocumentText) -> ClosedRange<Int> {
        let numbers = text.pages.map(\.number)
        guard let first = numbers.min(), let last = numbers.max() else { return 1...1 }
        let patterns = [
            #"(?:pages?|slides?)\s*([0-9]+)\s*[-–—to]+\s*([0-9]+)"#,
            #"(?:pages?|slides?)\s*([0-9]+)"#,
            #"^\s*(?:pp?\.?)?\s*([0-9]+)\s*(?:(?:[-–—]|to)\s*([0-9]+)\s*)?$"#,
        ]
        for pattern in patterns {
            guard let groups = scope.firstMatch(of: pattern, options: .caseInsensitive) else { continue }
            let bounds = groups.dropFirst().compactMap(\.self).map { Int($0) ?? .max }
            guard let low = bounds.min(), let high = bounds.max(), low <= last, high >= first else { break }
            return max(low, first)...min(high, last)
        }
        return first...last
    }

    /// The scope sent to the tutor when sections are chosen instead of typed.
    public static func scope(for sections: [DocumentSection]) -> String? {
        guard let first = sections.map(\.startPage).min(), let last = sections.map(\.endPage).max() else { return nil }
        return "Pages \(first)-\(last)"
    }

    /// Splits pages into chunks of about `size` words. Each repeats the last `overlap` words of the one before.
    public static func chunks(_ text: DocumentText, pages: ClosedRange<Int>, size: Int = 800, overlap: Int = 100) -> [String] {
        let words = words(in: text, pages: pages)
        guard !words.isEmpty, size > 0 else { return [] }
        let step = max(1, size - max(0, overlap))
        var chunks: [String] = []
        for start in stride(from: 0, to: words.count, by: step) {
            chunks.append(words[start..<min(start + size, words.count)].map(\.string).joined(separator: " "))
            if start + size >= words.count { break }
        }
        return chunks
    }

    /// The opening words of the scope, for the tutor's diagnostic questions.
    public static func scopeOutline(_ text: DocumentText, pages: ClosedRange<Int>, maxWords: Int = 200) -> String {
        let words = words(in: text, pages: pages)
        return words.prefix(maxWords).map(\.string).joined(separator: " ") + (words.count > maxWords ? "..." : "")
    }

    // MARK: Around a selection

    /// Text on both sides of a selection. It reveals what comes next, so never use it with Spoiler Guard.
    public static func surroundingContext(_ fullText: String, selection: String, radius: Int = 500) -> String {
        let text = UTF16Text(fullText)
        guard let index = text.firstIndex(of: selection) else { return "" }
        let start = max(0, index - radius)
        let end = min(text.count, index + selection.utf16.count + radius)
        var context = text.slice(start, end)
        if start > 0 {
            if let paragraph = context.firstIndex(of: "\n\n"), paragraph * 2 < radius {
                context = context.slice(paragraph + 2, context.count)
            } else {
                context = UTF16Text("..." + context.string)
            }
        }
        if end < text.count {
            if let paragraph = context.lastIndex(of: "\n\n"), (context.count - paragraph) * 2 < radius {
                context = context.prefix(paragraph)
            } else {
                context = UTF16Text(context.string + "...")
            }
        }
        return context.trimmed().string
    }

    // MARK: Helpers

    static func labelled(_ pages: [DocumentText.Page]) -> String {
        pages.map { "[Page \($0.number)]\n\($0.text)" }.joined(separator: "\n\n")
    }

    private static func words(in text: DocumentText, pages: ClosedRange<Int>) -> [UTF16Text] {
        text.pages.filter { pages.contains($0.number) }.flatMap { UTF16Text($0.text).words() }
    }

    private static let stopWords = Set("""
        the a an is are was were be been being have has had do does did will would could should may might shall can \
        need dare ought used to of in for on with at by from as into through during before after above below between \
        out off over under again further then once here there when where why how all each every both few more most \
        other some such no nor not only own same so than too very just because but and or if while about what which \
        who whom this that these those it its
        """.split(separator: " ").map(String.init))
}

/// A page, or a piece of one too long for the budget. The web app skipped long pages, so an article
/// of more than 8000 characters, which is a single page, reached the model with no text at all.
private struct Passage {
    var page: Int
    var text: UTF16Text
    /// Position among all passages of the document.
    var order: Int

    static func all(in document: DocumentText, limit: Int) -> [Passage] {
        document.pages.flatMap { page in split(UTF16Text(page.text), limit: page.number == 1 ? limit : limit - 20).map { (page.number, $0) } }
            .enumerated()
            .map { Passage(page: $0.element.0, text: $0.element.1, order: $0.offset) }
    }

    private static func split(_ text: UTF16Text, limit: Int) -> [UTF16Text] {
        guard text.count > limit else { return [text] }
        let size = max(2, min(2000, limit / 4))
        var pieces: [UTF16Text] = []
        var start = 0
        while start < text.count {
            var end = min(start + size, text.count)
            // Prefer to break at whitespace, if there is any in the second half.
            if end < text.count, let space = text.units[(start + size / 2)..<end].lastIndex(where: UTF16Text.isSpace) { end = space + 1 }
            pieces.append(text.slice(start, end))
            start = end
        }
        return pieces
    }

    static func join(_ passages: [Passage]) -> String {
        var result = ""
        var previous: Passage?
        for passage in passages {
            if let previous, previous.page == passage.page {
                result += previous.order + 1 == passage.order ? "" : "\n...\n"
            } else {
                result += (previous == nil ? "" : "\n\n") + "[Page \(passage.page)]\n"
            }
            result += passage.text.string
            previous = passage
        }
        return result
    }
}

extension DocumentText {
    /// False for scanned PDFs and empty files: there is nothing to search, quote or send to a model.
    public var hasText: Bool { pages.contains { !UTF16Text($0.text).trimmed().isEmpty } }

    /// `fullText` as the web app builds it: blank first and last pages leave no blank lines behind.
    var webFullText: String {
        pages.count == 1 ? pages[0].text : UTF16Text(fullText).trimmed().string
    }
}

extension String {
    /// Capture groups of the first match; group 0 is the whole match.
    func firstMatch(of pattern: String, options: NSRegularExpression.Options = []) -> [String?]? {
        guard let expression = try? NSRegularExpression(pattern: pattern, options: options),
              let match = expression.firstMatch(in: self, range: NSRange(startIndex..., in: self)) else { return nil }
        return (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: self).map { String(self[$0]) } }
    }
}
