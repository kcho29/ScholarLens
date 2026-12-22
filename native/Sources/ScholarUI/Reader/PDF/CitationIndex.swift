import Foundation

struct ReferenceEntry: Sendable, Hashable, Identifiable {
    var number: Int
    var text: String
    /// 1-based page the entry starts on.
    var page: Int
    var id: Int { number }
}

/// The numbered bibliography, read from page text. Built to stay silent when unsure: a list that
/// does not parse cleanly, or a number that could mean two entries, gives nothing.
struct CitationIndex: Sendable {
    private var entries: [Int: ReferenceEntry] = [:]

    init(pages: [String]) {
        let lines = Self.lines(of: pages)
        var ambiguous: Set<Int> = []
        for (index, line) in lines.enumerated() where Self.isHeading(line.text) {
            for (number, entry) in Self.parseList(lines[(index + 1)...]) {
                if let known = entries[number], known.text != entry.text { ambiguous.insert(number) }
                entries[number] = entry
            }
        }
        for number in ambiguous { entries[number] = nil }
    }

    /// Every entry, or nil if any of them is unknown.
    func lookup(_ numbers: [Int]) -> [ReferenceEntry]? {
        let found = numbers.compactMap { entries[$0] }
        return found.isEmpty || found.count != numbers.count ? nil : found
    }

    // MARK: Parsing

    private struct Line { var page: Int; var text: String }

    /// Trimmed lines without page numbers and running headers.
    private static func lines(of pages: [String]) -> [Line] {
        let split = pages.map { page in
            page.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        func key(_ line: String) -> String { line.filter { !$0.isNumber } }
        func isEdge(_ index: Int, of count: Int) -> Bool { index < 2 || index >= count - 2 }

        var pagesWithEdge: [String: Int] = [:]
        for page in split {
            let edges = page.enumerated().filter { isEdge($0.offset, of: page.count) }.map { key($0.element) }
            for edge in Set(edges) { pagesWithEdge[edge, default: 0] += 1 }
        }
        return split.enumerated().flatMap { number, page in
            page.enumerated().compactMap { index, text in
                if isEdge(index, of: page.count) {
                    let edge = key(text)
                    if edge.isEmpty || (edge.count > 3 && pagesWithEdge[edge, default: 0] >= 3) { return nil }
                }
                return Line(page: number + 1, text: text)
            }
        }
    }

    private static func isHeading(_ line: String) -> Bool {
        line.wholeMatch(of: /(?i)(?:(?:\d+|[IVX]+|[A-Z])\.?\s+)?(?:references|bibliography|works cited|literature cited|references and notes)\s*:?/) != nil
    }

    private static func endsList(_ line: String) -> Bool {
        line.prefixMatch(of: /(?i)(?:appendi(?:x|ces)\b|supplementa|acknowledg|author contributions|about the authors?|biograph(?:y|ies)\b|(?:figure|table)\s+\w+\s*[.:]|neurips paper checklist)/) != nil
    }

    private static func parseList(_ lines: ArraySlice<Line>) -> [Int: ReferenceEntry] {
        // The first entry must follow the heading at once, which rules out a contents page.
        guard let first = lines.first else { return [:] }
        let bracketed = first.text.hasPrefix("[")
        func marker(_ text: String) -> (Int, String)? {
            if bracketed, let match = text.prefixMatch(of: /\[(\d{1,4})\]\s*(.*)/) {
                return Int(match.1).map { ($0, String(match.2)) }
            }
            if !bracketed, let match = text.prefixMatch(of: /(\d{1,4})\.(?:\s+(.*))?$/) {
                return Int(match.1).map { ($0, String(match.2 ?? "")) }
            }
            return nil
        }
        guard marker(first.text)?.0 == 1 else { return [:] }

        var found: [(number: Int, page: Int, lines: [String])] = []
        for line in lines {
            if isHeading(line.text) || endsList(line.text) { break }
            if let (number, rest) = marker(line.text) {
                found.append((number, line.page, [rest]))
            } else {
                found[found.count - 1].lines.append(line.text)
            }
        }

        // Out-of-order numbers mean the text was not read in reading order, or a wrapped line that
        // happens to start with a number. Either way entries can be mismatched, so give up.
        guard found.count >= 2, found.map(\.number) == Array(1...found.count) else { return salvage(found) }
        return clean(found)
    }

    /// Text after the list (an unlabelled appendix, say) can repeat markers. Keep the leading run
    /// if it is long enough to be the list, but not its last entry, whose end is unknown.
    private static func salvage(_ found: [(number: Int, page: Int, lines: [String])]) -> [Int: ReferenceEntry] {
        let run = Array(zip(found, 1...).prefix { $0.number == $1 }.map(\.0))
        let rest = found.dropFirst(run.count).map(\.number)
        guard run.count >= 5, rest.allSatisfy({ $0 <= run.count }), rest.count < run.count else { return [:] }
        return clean(run).filter { $0.key < run.count }
    }

    private static func clean(_ found: [(number: Int, page: Int, lines: [String])]) -> [Int: ReferenceEntry] {
        var found = found
        let longest = found.dropLast().map(\.lines.count).max() ?? 1
        let widest = found.flatMap(\.lines).map(\.count).max() ?? 0
        // Nothing marks the end of the last entry: stop at a short line that closes a sentence.
        if var last = found.popLast() {
            let end = last.lines.firstIndex { $0.hasSuffix(".") && Double($0.count) < 0.8 * Double(widest) }
            last.lines = Array(last.lines.prefix(end.map { min($0 + 1, longest + 2) } ?? longest))
            found.append(last)
        }

        var result: [Int: ReferenceEntry] = [:]
        for entry in found {
            let text = entry.lines.reduce(into: "") { text, line in
                if text.hasSuffix("-"), line.first?.isLowercase == true { text.removeLast() }
                else if !text.isEmpty { text += " " }
                text += line
            }.trimmingCharacters(in: .whitespaces)
            // Numbers set apart from their text: no way to tell which text belongs to which.
            if text.count < 8 { return [:] }
            if text.count <= 1500 { result[entry.number] = ReferenceEntry(number: entry.number, text: text, page: entry.page) }
        }
        return result
    }
}

/// An in-text marker such as [12], [3, 7] or [4–6, p. 2].
struct CitationMarker: Sendable, Hashable {
    var range: NSRange
    /// Each number with its own place in the text, so a click can pick one of several.
    var parts: [(number: Int, range: NSRange)]
    /// Every number cited, with ranges filled in.
    var numbers: [Int]
    var startsLine: Bool

    static func == (a: Self, b: Self) -> Bool { a.range == b.range && a.numbers == b.numbers }
    func hash(into hasher: inout Hasher) { hasher.combine(range) }

    private static let pattern = try? NSRegularExpression(
        pattern: #"\[\s*(\d{1,4}(?:\s*[,;–—-]\s*\d{1,4})*)\s*(?:,\s*(?:pp?\.|§|(?:sec|section|thm|theorem|lemma|prop|fig|figure|ch|chap|chapter|eq|table|appendix)\b)[^\]\[]{0,40})?\]"#,
        options: .caseInsensitive)
    private static let mathBefore: Set<Character> = ["∈", "∉", "=", "<", ">", "×", "+", "−", "-", "*", "/", "∼", "~", "≤", "≥", "⊂", "⊆", "→", "^", "_", "∪", "∩"]

    static func all(in text: String) -> [CitationMarker] {
        let source = text as NSString
        return (pattern?.matches(in: text, range: NSRange(location: 0, length: source.length)) ?? []).compactMap { match in
            let before = source.substring(to: match.range.location)
            guard isCitationContext(before) else { return nil }
            return parse(source, match)
        }
    }

    /// `a[1]` is an index and `x ∈ [1, 5]` an interval, not citations.
    private static func isCitationContext(_ before: String) -> Bool {
        guard let last = before.last else { return true }
        if last.isLetter || last.isNumber || last == ")" { return false }
        guard let previous = before.reversed().first(where: { !$0.isWhitespace }) else { return true }
        return !mathBefore.contains(previous)
    }

    private static func parse(_ source: NSString, _ match: NSTextCheckingResult) -> CitationMarker? {
        let list = match.range(at: 1)
        var parts: [(number: Int, range: NSRange)] = []
        var numbers: [Int] = []
        var position = list.location
        var joinsRange = false
        while position < NSMaxRange(list) {
            var end = position
            while end < NSMaxRange(list), (48...57).contains(source.character(at: end)) { end += 1 }
            if end > position {
                let range = NSRange(location: position, length: end - position)
                guard let number = Int(source.substring(with: range)), number > 0 else { return nil }
                if joinsRange, let start = numbers.last {
                    guard number > start, number - start <= 20 else { return nil }
                    numbers.append(contentsOf: (start + 1)...number)
                } else {
                    numbers.append(number)
                }
                parts.append((number, range))
                joinsRange = false
                position = end
            } else {
                if "–—-".utf16.contains(source.character(at: position)) { joinsRange = true }
                position += 1
            }
        }
        let start = match.range.location
        let startsLine = start == 0 || [10, 13].contains(source.character(at: start - 1))
        return CitationMarker(range: match.range, parts: parts, numbers: numbers, startsLine: startsLine)
    }
}
