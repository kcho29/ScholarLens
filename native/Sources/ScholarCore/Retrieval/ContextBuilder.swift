import Foundation

/// Chooses which document text goes to the model. Everything here is a pure function.
/// Budgets are in UTF-16 units and match the web app.
public enum ContextBuilder {
    // MARK: Document chat

    /// Text chosen for a question.
    public struct Retrieved: Sendable, Hashable {
        public var text: String
        /// Which passages of the document are in `text`. Pass them as `excluding` for the next question.
        public var passages: Set<Int>
        /// Whether `text` is the whole document. If not, call it "relevant pages", not "the full text".
        public var isComplete: Bool

        static let nothing = Retrieved(text: "", passages: [], isComplete: false)
    }

    /// Context for a question about one document: the chosen sections, or else the pages that best match.
    /// For a later question, pass what was already sent as `excluding` to get only what is new. The start of the
    /// conversation then stays the same, and a local server can reuse its work.
    /// Sections may take a quarter more than `limit`.
    public static func documentContext(_ text: DocumentText, sections: [DocumentSection] = [], query: String, limit: Int = 8000, excluding sent: Set<Int> = []) -> Retrieved {
        guard text.hasText else { return .nothing }
        let chosen = pages(of: sections, in: text)
        // Sections after the references have no text left, so those fall back to the rest of the document.
        guard DocumentText(pages: chosen).hasText else { return relevantPages(text, query: query, limit: limit, excluding: sent) }
        guard sent.isEmpty else { return .nothing }
        let units = UTF16Text(labelled(chosen))
        let sectionLimit = limit / 4 * 5
        let isCut = units.count > sectionLimit
        let numbers = Set(chosen.map(\.number))
        return Retrieved(
            text: isCut ? units.prefix(sectionLimit).string + "\n\n[Section text truncated...]" : units.string,
            passages: Set(Passage.all(in: text, limit: limit).filter { numbers.contains($0.page) }.map(\.order)),
            isComplete: !isCut && chosen.count == text.pages.count
        )
    }

    /// Page text for the given sections, each page once. No sections means the whole document.
    public static func sectionText(_ text: DocumentText, sections: [DocumentSection]) -> String {
        sections.isEmpty ? text.webFullText : labelled(pages(of: sections, in: text))
    }

    private static func pages(of sections: [DocumentSection], in text: DocumentText) -> [DocumentText.Page] {
        text.pages.filter { page in sections.contains { $0.startPage <= page.number && page.number <= $0.endPage } }
    }

    /// The first page plus the pages that mention the question's keywords most, within `limit`, in reading order.
    /// The web app sent the first page even when that left no room for the best match, and with two columns to a page
    /// it often does. Here the best match always goes, and then only the opening of the first page.
    /// Never empty for a document with text, unless `excluding` leaves nothing new.
    public static func relevantPages(_ text: DocumentText, query: String, limit: Int = 8000, excluding sent: Set<Int> = []) -> Retrieved {
        let passages = Passage.all(in: text, limit: limit)
        let withText = Set(passages.filter { !$0.text.trimmed().isEmpty }.map(\.order))
        func opening() -> Retrieved {
            guard sent.isEmpty else { return .nothing }
            var end = 0
            let whole = passages.prefix { passage in
                end += passage.text.count + 2
                return end - 2 <= limit
            }
            let orders = Set(whole.map(\.order))
            return Retrieved(text: UTF16Text(numbered(text)).prefix(limit).string, passages: orders, isComplete: withText.isSubset(of: orders))
        }
        let keywords = Keywords(query, ignoring: stopWords)
        guard !keywords.isEmpty else { return opening() }

        let label = 20
        let scored = passages.filter { !sent.contains($0.order) }
            .map { passage in
                let index = KeywordIndex(passage.text.string)
                return (passage: passage, score: keywords.terms.reduce(0) { $0 + index.wholeWordCount($1) })
            }
            .filter { $0.score > 0 }
            .sorted { ($1.score, $0.passage.order) < ($0.score, $1.passage.order) }
        var selected: [Passage] = []
        var used = 0
        if sent.isEmpty {
            let first = passages.filter { $0.page == 1 }
            let length = first.reduce(label) { $0 + $1.text.count }
            let best = scored.first { $0.passage.page != 1 }.map { $0.passage.text.count + label } ?? 0
            selected = length + best <= limit ? first : Array(first.prefix(1))
            used = selected.reduce(label) { $0 + $1.text.count }
        }
        let opened = Set(selected.map(\.order))
        for (passage, _) in scored where !opened.contains(passage.order) && used + passage.text.count + label <= limit {
            selected.append(passage)
            used += passage.text.count + label
        }
        let orders = Set(selected.map(\.order))
        guard sent.isEmpty || !selected.isEmpty else { return .nothing }
        // A blank first page and no match elsewhere would leave nothing to read.
        guard !orders.isDisjoint(with: withText) else { return opening() }
        return Retrieved(text: Passage.join(selected.sorted { $0.order < $1.order }), passages: orders, isComplete: withText.isSubset(of: orders.union(sent)))
    }

    // MARK: Project chat

    public struct ProjectContext: Sendable, Hashable {
        /// Empty when no document has text.
        public var text: String
        /// Documents that could not contribute, such as scans. They are also named in `text`.
        public var unreadable: [String]
        /// Documents without any text up to the page reached.
        public var unread: [String] = []
    }

    /// Context for a question about several documents. Each gets an equal share of `limit`, plus what shorter ones
    /// leave over, which the web app wasted. The ones that do not fit are cut and supplemented with the passages that
    /// best match the question.
    ///
    /// With `spoilerGuard`, a document with a last-read page stops at that page, for the excerpts too.
    public static func projectContext(_ documents: [DocumentSearch.Source], query: String, spoilerGuard: Bool = false, limit: Int = 20_000) -> ProjectContext {
        let unreadable = documents.filter { !$0.text.hasText }.map(\.name)
        let visible = documents.map { document in
            guard spoilerGuard, let page = document.lastReadPage else { return document }
            var read = document
            read.text.pages.removeAll { $0.number > page }
            return read
        }
        let readable = visible.filter(\.text.hasText).map { (source: $0, text: UTF16Text(numbered($0.text))) }
        let unread = zip(documents, visible).filter { $0.text.hasText && !$1.text.hasText }.map(\.0.name)
        guard !readable.isEmpty else { return ProjectContext(text: "", unreadable: unreadable, unread: unread) }
        let share = share(of: limit, for: readable.map(\.text.count))
        var truncated: [DocumentSearch.Source] = []
        let parts = readable.map { source, text in
            if text.count <= share { return "--- \(source.name) ---\n\(text.string)" }
            truncated.append(source)
            return "--- \(source.name) (truncated) ---\n\(text.prefix(share).string)\n[...document truncated...]"
        }
        var context = "Full text from project documents:\n\n" + parts.joined(separator: "\n\n")
        let excerpts = DocumentSearch.format(DocumentSearch.search(query, in: truncated))
        if !excerpts.isEmpty { context += "\n\nAdditional relevant excerpts from larger documents:\n\n" + excerpts }
        if !unread.isEmpty { context += "\n\nThe reader has only opened these documents, so nothing of them is given: " + unread.joined(separator: ", ") }
        return ProjectContext(text: context + unreadableNote(unreadable), unreadable: unreadable, unread: unread)
    }

    /// The most any one document may take, so that together they fill `limit` or all fit.
    private static func share(of limit: Int, for lengths: [Int]) -> Int {
        var left = limit, waiting = lengths.count
        for length in lengths.sorted() {
            guard length <= left / waiting else { return left / waiting }
            left -= length
            waiting -= 1
        }
        return limit
    }

    /// The web app sent the text without page numbers here, so the pages in the answers were guesses.
    private static func numbered(_ text: DocumentText) -> String {
        text.pages.count == 1 ? text.webFullText : labelled(text.pages.filter { !UTF16Text($0.text).trimmed().isEmpty })
    }

    // MARK: Cross-reference

    /// What the assistant needs to compare a passage with the other documents in the folder. The document being
    /// read stays limited to the text before the selection.
    /// - Parameter name: Of the document being read. Without it models took one of the others for it.
    public static func crossReferenceContext(_ text: DocumentText, name: String, selection: String, page: Int, before: String? = nil, others: [DocumentSearch.Source], share: Int = 1) -> String {
        let matches = Array(DocumentSearch.passages(about: selection, in: others).prefix(max(1, 5 / share)))
        let excerpts = matches.isEmpty
            ? "The other documents in this folder do not mention this passage."
            : "Excerpts from the other documents in this folder:\n\n" + DocumentSearch.format(matches)
        return "The reader is reading \"\(name)\". When you mention a page of another document, name that document beside it.\n\n"
            + spoilerSafeContext(text, selection: selection, page: page, before: before, limit: 4000 / share)
            + "\n\n" + (others.isEmpty ? "There are no other documents in this folder." : excerpts)
            + unreadableNote(others.filter { !$0.text.hasText }.map(\.name))
    }

    private static func unreadableNote(_ names: [String]) -> String {
        names.isEmpty ? "" : "\n\nThese documents have no readable text: " + names.joined(separator: ", ")
    }

    // MARK: Tutor

    /// Splits pages into chunks of about `size` words. Each repeats the last `overlap` words of the one before.
    public static func chunks(_ text: DocumentText, pages: IndexSet, size: Int = 800, overlap: Int = 100) -> [String] {
        let words = words(in: text, pages: pages)
        guard !words.isEmpty, size > 0 else { return [] }
        let step = max(1, size - max(0, overlap))
        var chunks: [String] = []
        for start in stride(from: 0, to: words.count, by: step) {
            chunks.append(join(words[start..<min(start + size, words.count)]))
            if start + size >= words.count { break }
        }
        return chunks
    }

    /// The opening words of the scope, for the tutor's diagnostic questions.
    public static func scopeOutline(_ text: DocumentText, pages: IndexSet, maxWords: Int = 200) -> String {
        let words = words(in: text, pages: pages)
        return join(words.prefix(maxWords)) + (words.count > maxWords ? "..." : "")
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

    private struct Word { var text: String; var followsDirectly = false }

    /// Chinese, Japanese and Thai have no spaces, so a whole line or paragraph would be one word. In long runs two characters count
    /// as one.
    private static func words(in text: DocumentText, pages: IndexSet) -> [Word] {
        text.pages.filter { pages.contains($0.number) }.flatMap { UTF16Text($0.text).words() }.flatMap { word -> [Word] in
            guard word.count > 20, word.units.contains(where: isUnspaced) else { return [Word(text: word.string)] }
            var pieces: [Word] = [], rest = Substring(word.string)
            while !rest.isEmpty {
                pieces.append(Word(text: String(rest.prefix(2)), followsDirectly: !pieces.isEmpty))
                rest = rest.dropFirst(2)
            }
            return pieces
        }
    }

    private static func isUnspaced(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x0E00...0x0E7F, 0x3040...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF: true
        default: false
        }
    }

    private static func join(_ words: ArraySlice<Word>) -> String {
        var result = ""
        for word in words { result += (result.isEmpty || word.followsDirectly ? "" : " ") + word.text }
        return result
    }

    private static let stopWords = Set("""
        the a an is are was were be been being have has had do does did will would could should may might shall can \
        need dare ought used to of in for on with at by from as into through during before after above below between \
        out off over under again further then once here there when where why how all each every both few more most \
        other some such no nor not only own same so than too very just because but and or if while about what which \
        who whom this that these those it its
        """.split(separator: " ").map(String.init))
}

/// A page, or a piece of the first page or of one too long for the budget. The web app skipped long pages, so an article
/// of more than 8000 characters, which is a single page, reached the model with no text at all.
private struct Passage {
    var page: Int
    var text: UTF16Text
    /// Position among all passages of the document.
    var order: Int

    static func all(in document: DocumentText, limit: Int) -> [Passage] {
        let size = max(2, min(2000, limit / 4))
        // Any other page fits beside a piece of the first one, with a label for each.
        return document.pages.flatMap { page in split(UTF16Text(page.text), into: size, above: page.number == 1 ? size : limit - size - 40).map { (page.number, $0) } }
            .enumerated()
            .map { Passage(page: $0.element.0, text: $0.element.1, order: $0.offset) }
    }

    private static func split(_ text: UTF16Text, into size: Int, above limit: Int) -> [UTF16Text] {
        guard text.count > limit else { return [text] }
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
