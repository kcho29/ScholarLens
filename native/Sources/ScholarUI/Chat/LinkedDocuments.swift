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
        var units: [UInt16]
        /// Nil when several documents share it.
        var item: Int?
        var matchesCase: Bool
    }

    public static let none = LinkedDocuments([])

    public let items: [Item]
    /// The document that pages belong to when none is named, by its place in `items`. Nil when that is unclear.
    let home: Int?
    /// Tells apart answers that were drawn with different links.
    let key: String
    /// By first letter. Longer names come first, so that "Attention 2" is not taken for "Attention".
    private let spellings: [UInt16: [Spelling]]

    public init(_ items: [Item], home id: String? = nil) {
        self.items = items
        home = items.firstIndex { $0.id == id }
        key = items.isEmpty ? "" : "\(home ?? -1)" + SHA256.hash(data: Data(items.map { "\($0.id)\u{0}\($0.name)\u{0}\($0.pageCount)" }.joined(separator: "\u{1}").utf8)).description
        var spellings: [[UInt16]: Spelling] = [:]
        func add(_ text: String, _ item: Int, matchesCase: Bool) {
            guard !text.isEmpty else { return }
            let units = Self.units(text), folded = units.map(Self.folded)
            let isShared = spellings[folded].map { $0.item != item } ?? false
            spellings[folded] = Spelling(units: matchesCase ? units : folded, item: isShared ? nil : item, matchesCase: matchesCase)
        }
        for (index, item) in items.enumerated() {
            let name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let stem = DocumentKind(filename: name) == nil ? name : (name as NSString).deletingPathExtension
            if stem != name { add(name, index, matchesCase: false) }
            // "Notes.md" may be called "Notes", but an ordinary "notes" is just a word.
            let isWord = stem.allSatisfy(\.isLetter)
            if !isWord || stem.contains(where: \.isUppercase) || !stem.allSatisfy(\.isASCII) { add(stem, index, matchesCase: isWord) }
        }
        self.spellings = Dictionary(grouping: spellings, by: { $0.key[0] }).mapValues { $0.map(\.value).sorted { $0.units.count > $1.units.count } }
    }

    public static func == (a: LinkedDocuments, b: LinkedDocuments) -> Bool { a.items == b.items && a.home == b.home }

    var highestPage: Int { items.map(\.pageCount).max() ?? 0 }

    struct Mention {
        var range: NSRange
        /// Nil when the name belongs to more than one document.
        var item: Int?
    }

    /// Where documents are named in a text, in order. Runs for every paragraph of a growing answer, so it reads the
    /// text once instead of looking for each name in turn.
    func mentions(in text: String) -> [Mention] {
        let units = Self.units(text), folded = units.map(Self.folded)
        var found: [Mention] = [], position = 0
        while position < units.count {
            defer { position += 1 }
            guard position == 0 || !(Self.isLetter(units[position - 1]) && Self.isLetter(units[position])) else { continue }
            let match = spellings[folded[position]]?.first { spelling in
                let end = position + spelling.units.count
                guard end <= units.count, Self.has(spelling.units, at: position, in: spelling.matchesCase ? units : folded) else { return false }
                return end == units.count || !(Self.isLetter(units[end - 1]) && Self.isLetter(units[end]))
            }
            guard let match else { continue }
            found.append(Mention(range: NSRange(location: position, length: match.units.count), item: match.item))
            position += match.units.count - 1
        }
        return found
    }

    private static func has(_ name: [UInt16], at position: Int, in text: [UInt16]) -> Bool {
        name.withUnsafeBytes { name in
            text.withUnsafeBytes { text in
                guard let start = name.baseAddress, let place = text.baseAddress else { return false }
                return memcmp(start, place + 2 * position, name.count) == 0
            }
        }
    }

    /// Names can run over a line end.
    private static func units(_ text: String) -> [UInt16] { text.utf16.map { $0 == 0x2028 ? 0x20 : $0 } }

    /// Lowercase, one unit for one, so that places in the text stay the same.
    private static func folded(_ unit: UInt16) -> UInt16 {
        if unit < 0x80 { return (0x41...0x5A).contains(unit) ? unit + 0x20 : unit }
        guard let scalar = Unicode.Scalar(unit) else { return unit }
        let lower = scalar.properties.lowercaseMapping.utf16
        return lower.count == 1 ? lower.first ?? unit : unit
    }

    /// Korean and Japanese attach particles to a name without a space, so their letters do not count.
    private static func isLetter(_ unit: UInt16) -> Bool {
        guard unit < 0x1100, let scalar = Unicode.Scalar(unit) else { return false }
        return scalar.properties.isAlphabetic || scalar.properties.numericType != nil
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
        current = documents.home
    }

    /// Points the page links of one paragraph at their documents.
    mutating func finish(_ text: NSMutableAttributedString, isHeading: Bool = false) {
        guard !documents.items.isEmpty else { return }
        let last = link(text, fallback: current)
        // A heading that names nothing starts a new subject.
        if last != nil || isHeading { current = last.map(\.item) ?? documents.home }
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
        let isNextInSentence = next != nil && !between.contains(#/[.!?;]\s/#)
        if let previous = mentions.last(where: { NSMaxRange($0.range) <= range.location }) {
            let start = NSMaxRange(previous.range), since = text.substring(with: NSRange(location: start, length: range.location - start))
            // "Name masks tokens. On page 3, Other describes heads."
            // The full stop of "p. 4" ends nothing.
            if let next, isNextInSentence, since.contains(#/([^p][.]|[!?;])\s/#) { return next.item }
            return previous.item
        }
        if let next, isNextInSentence { return next.item }
        return fallback
    }
}
