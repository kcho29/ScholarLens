import Foundation

/// A piece of a page around a match.
public struct SearchSnippet: Sendable, Hashable {
    public var text: String
    /// Ranges of `text` that match, in order.
    public var matches: [Range<String.Index>]
}

public struct SearchHit: Sendable, Hashable, Identifiable {
    public var documentID: String
    /// 1-based.
    public var page: Int
    public var snippet: SearchSnippet
    public var id: String { "\(documentID)#\(page)" }
}

/// A document the search could not look into.
public struct UnsearchableDocument: Sendable, Hashable, Identifiable {
    public enum Reason: Sendable, Hashable {
        /// A scan or an empty file.
        case noText
        /// With a message worth showing.
        case unreadable(String)
    }

    public var documentID: String
    public var reason: Reason
    public var id: String { documentID }
}

public struct SearchResults: Sendable, Hashable {
    /// Best document first, and the best pages of each together.
    public var hits: [SearchHit] = []
    /// Every document with a match, also those left out of `hits`.
    public var documentCount = 0
    public var unsearchable: [UnsearchableDocument] = []
    public init() {}
}

public struct IndexProgress: Sendable, Hashable {
    /// Documents still to be read.
    public var remaining = 0
    /// Set when the index cannot be written, for example on a full disk.
    public var problem: String?
    public init(remaining: Int = 0, problem: String? = nil) {
        self.remaining = remaining
        self.problem = problem
    }
}

extension SearchSnippet {
    private static let lead = 48
    private static let length = 200

    /// The part of the page that shows the most of what was searched for. nil when nothing matches.
    init?(page: String, query: SearchQuery, tokenizer: inout SearchTokenizer) {
        let split = tokenizer.tokenize(page)
        var matches: [(range: Range<Int>, phrase: Int)] = []
        for (index, phrase) in query.phrases.enumerated() {
            matches += phrase.matches(in: split).map { ($0, index) }
        }
        guard !matches.isEmpty else { return nil }
        matches.sort { ($0.range.lowerBound, $0.range.upperBound) < ($1.range.lowerBound, $1.range.upperBound) }

        // The window with the most different phrases, then the most matches, then the earliest.
        var best = (start: 0, phrases: 0, count: 0)
        var inWindow = Array(repeating: 0, count: query.phrases.count)
        var end = 0
        for start in matches.indices {
            let limit = matches[start].range.lowerBound + Self.length - Self.lead
            while end < matches.count, matches[end].range.upperBound <= limit || end == start {
                inWindow[matches[end].phrase] += 1
                end += 1
            }
            let phrases = inWindow.count { $0 > 0 }
            if (phrases, end - start) > (best.phrases, best.count) { best = (start, phrases, end - start) }
            inWindow[matches[start].phrase] -= 1
        }

        // Cut between words. The rejoined words at the end of the list are out of order, so stop before them.
        let ordered = split.tokens.prefix { !$0.source.isEmpty }
        let first = matches[best.start].range
        let from = ordered.first { $0.source.lowerBound >= first.lowerBound - Self.lead }?.source.lowerBound ?? first.lowerBound
        let to = max(first.upperBound, ordered.last { $0.source.upperBound <= from + Self.length }?.source.upperBound ?? first.upperBound)
        let isAtStart = from <= (ordered.first?.source.lowerBound ?? 0)
        let isAtEnd = to >= (ordered.last?.source.upperBound ?? to)

        var builder = Builder(source: Array(page.utf8), isAtStart: isAtStart)
        var position = isAtStart ? 0 : from
        if isAtStart, from > Self.lead { position = from }
        for match in matches where match.range.lowerBound >= position && match.range.upperBound <= to {
            builder.append(position..<match.range.lowerBound)
            builder.appendMatch(match.range)
            position = match.range.upperBound
        }
        // The last word keeps its full stop.
        let bytes = page.utf8.count
        builder.append(position..<max(position, isAtEnd && bytes - to <= 8 ? bytes : to))
        self = builder.finish(isAtEnd: isAtEnd)
    }

    /// Puts line breaks and runs of spaces down to one space.
    private struct Builder {
        let source: [UInt8]
        var bytes: [UInt8] = []
        var matches: [Range<Int>] = []

        init(source: [UInt8], isAtStart: Bool) {
            self.source = source
            if !isAtStart { bytes = Array("…".utf8) }
        }

        mutating func append(_ range: Range<Int>) {
            for byte in source[range] {
                if byte == 0x20 || (0x09...0x0D).contains(byte) {
                    if !bytes.isEmpty, bytes.last != 0x20 { bytes.append(0x20) }
                } else {
                    bytes.append(byte)
                }
            }
        }

        mutating func appendMatch(_ range: Range<Int>) {
            let start = bytes.count
            append(range)
            matches.append(start..<bytes.count)
        }

        func finish(isAtEnd: Bool) -> SearchSnippet {
            let text = String(decoding: bytes, as: UTF8.self) + (isAtEnd ? "" : "…")
            let ranges = matches.map { text.utf8.index(text.startIndex, offsetBy: $0.lowerBound)..<text.utf8.index(text.startIndex, offsetBy: $0.upperBound) }
            return SearchSnippet(text: text, matches: ranges)
        }
    }
}
