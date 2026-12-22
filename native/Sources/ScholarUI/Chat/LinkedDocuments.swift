import AppKit
import CryptoKit
import ScholarCore

/// The documents an answer may cite, for chats about more than one. A page reference then leads to the
/// document named beside it, and is not a link when that is unclear or the document has no such page.
public struct LinkedDocuments: Sendable, Equatable {
    public struct Item: Sendable, Hashable {
        public var id: String
        public var name: String
        public var pageCount: Int
        public init(id: String, name: String, pageCount: Int) {
            self.id = id
            self.name = name
            self.pageCount = pageCount
        }
    }

    /// One way a document can be written in an answer.
    private struct Spelling: Sendable {
        var text: String
        /// Nil when several documents share it.
        var item: Int?
        var matchesCase: Bool
    }

    public static let none = LinkedDocuments([])

    public let items: [Item]
    /// Tells apart answers that were drawn with different links.
    let key: String
    private let spellings: [Spelling]

    public init(_ items: [Item]) {
        self.items = items
        key = items.isEmpty ? "" : SHA256.hash(data: Data(items.map { "\($0.id)\u{0}\($0.name)\u{0}\($0.pageCount)" }.joined(separator: "\u{1}").utf8)).description
        var spellings: [String: Spelling] = [:]
        func add(_ text: String, _ item: Int, matchesCase: Bool) {
            guard !text.isEmpty else { return }
            let folded = text.lowercased()
            let isShared = spellings[folded].map { $0.item != item } ?? false
            spellings[folded] = Spelling(text: text, item: isShared ? nil : item, matchesCase: matchesCase)
        }
        for (index, item) in items.enumerated() {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let stem = DocumentKind(filename: name) == nil ? name : (name as NSString).deletingPathExtension
            if stem != name { add(name, index, matchesCase: false) }
            // "Notes.md" may be called "Notes", but an ordinary "notes" is just a word.
            let isWord = stem.allSatisfy(\.isLetter)
            if !isWord || stem.contains(where: \.isUppercase) || !stem.allSatisfy(\.isASCII) { add(stem, index, matchesCase: isWord) }
        }
        // Longer names first, so that "Attention 2" is not taken for "Attention".
        self.spellings = spellings.values.sorted { ($0.text.count, $1.text) > ($1.text.count, $0.text) }
    }

    public static func == (a: LinkedDocuments, b: LinkedDocuments) -> Bool { a.items == b.items }

    var highestPage: Int { items.map(\.pageCount).max() ?? 0 }

    struct Mention {
        var range: NSRange
        /// Nil when the name belongs to more than one document.
        var item: Int?
    }

    /// Where documents are named in a text, in order.
    func mentions(in text: String) -> [Mention] {
        // Names can run over a line end.
        let text = text.replacing("\u{2028}", with: " ") as NSString
        var found: [Mention] = []
        for spelling in spellings {
            var start = 0
            while start < text.length {
                let options: NSString.CompareOptions = spelling.matchesCase ? [] : [.caseInsensitive]
                let range = text.range(of: spelling.text, options: options, range: NSRange(location: start, length: text.length - start))
                guard range.location != NSNotFound else { break }
                start = NSMaxRange(range)
                guard Self.isWhole(range, in: text), !found.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) else { continue }
                found.append(Mention(range: range, item: spelling.item))
            }
        }
        return found.sorted { $0.range.location < $1.range.location }
    }

    private static func isWhole(_ range: NSRange, in text: NSString) -> Bool {
        func isLetter(_ index: Int) -> Bool {
            guard text.length > index, index >= 0, let scalar = Unicode.Scalar(text.character(at: index)) else { return false }
            // Korean and Japanese attach particles to a name without a space.
            return scalar.value < 0x1100 && CharacterSet.alphanumerics.contains(scalar)
        }
        return !(isLetter(range.location - 1) && isLetter(range.location)) && !(isLetter(NSMaxRange(range)) && isLetter(NSMaxRange(range) - 1))
    }
}

/// Decides where page references lead while an answer is built from top to bottom.
@MainActor
struct PageLinker {
    /// Page references above this are never links.
    let pageCount: Int
    let documents: LinkedDocuments
    /// The document last named. References in later paragraphs belong to it until another is named.
    private(set) var current: Int?

    init(pageCount: Int, documents: LinkedDocuments = .none) {
        self.pageCount = documents.items.isEmpty ? pageCount : documents.highestPage
        self.documents = documents
    }

    /// Points the page links of one paragraph at their documents.
    mutating func finish(_ text: NSMutableAttributedString, isHeading: Bool = false) {
        guard !documents.items.isEmpty else { return }
        let last = link(text, fallback: current)
        // A heading that names nothing starts a new subject.
        if last != nil || isHeading { current = last.flatMap(\.item) }
    }

    /// Cells follow a name earlier in their row, or else the one at the top of their column.
    mutating func finish(header: [NSAttributedString], rows: [[NSAttributedString]]) {
        guard !documents.items.isEmpty else { return }
        let tops = header.map { cell in (cell as? NSMutableAttributedString).flatMap { link($0, fallback: current) } }
        for row in rows {
            var inRow: LinkedDocuments.Mention?
            for (column, cell) in row.enumerated() {
                guard let cell = cell as? NSMutableAttributedString else { continue }
                let top = tops.indices.contains(column) ? tops[column] : nil
                let nearest = inRow ?? top
                inRow = link(cell, fallback: nearest == nil ? current : nearest?.item) ?? inRow
            }
        }
    }

    /// Returns the last document named in the text.
    private func link(_ text: NSMutableAttributedString, fallback: Int?) -> LinkedDocuments.Mention? {
        let mentions = documents.mentions(in: text.string)
        var references: [(range: NSRange, page: Int)] = []
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            if let url = value as? URL, let page = LinkFinder.page(url) { references.append((range, page)) }
        }
        for (range, page) in references {
            if let index = target(of: range, mentions: mentions, in: text.string as NSString, fallback: fallback),
               case let item = documents.items[index], page <= item.pageCount, let url = LinkFinder.url(page: page, document: item.id) {
                text.addAttributes([.link: url, .toolTip: "Go to page \(page) of \(item.name)"], range: range)
            } else {
                text.removeAttribute(.link, range: range)
                text.removeAttribute(.toolTip, range: range)
            }
        }
        return mentions.last
    }

    private func target(of range: NSRange, mentions: [LinkedDocuments.Mention], in text: NSString, fallback: Int?) -> Int? {
        // Part of a name such as "Page 12 notes.pdf".
        if mentions.contains(where: { NSIntersectionRange($0.range, range).length > 0 }) { return nil }
        if documents.items.count == 1 { return 0 }
        let next = mentions.first { $0.range.location >= NSMaxRange(range) }
        let between = next.map { text.substring(with: NSRange(location: NSMaxRange(range), length: $0.range.location - NSMaxRange(range))) } ?? ""
        // "page 4 of Name"
        if let next, between.wholeMatch(of: #/(?i)[\s\])]*,?\s*(of|in|from)\s+(the\s+)?["“'‘\[(]*/#) != nil { return next.item }
        if let previous = mentions.last(where: { NSMaxRange($0.range) <= range.location }) { return previous.item }
        if let next, !between.contains(#/[.!?;]\s/#) { return next.item }
        return fallback
    }
}
