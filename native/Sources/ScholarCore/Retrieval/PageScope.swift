import Foundation

/// The pages a tutor session covers.
public enum PageScope {
    public enum Problem: LocalizedError, Equatable {
        case unreadable
        case outside(last: Int)

        public var errorDescription: String? {
            switch self {
            case .unreadable: "Type page numbers, such as “3”, “5-10” or “Pages 2, 4-6”."
            case .outside(let last): last > 0 ? "There is no text on those pages. The text runs from page 1 to page \(last)." : "This document has no text."
            }
        }
    }

    /// Reads "Pages 5-10", "Slide 3", "3-5", "p. 3" or "Pages 2, 4-6". Blank means the whole document. Reversed
    /// ranges are swapped and pages past the end are ignored. The web app quizzed the whole document on
    /// anything it could not read, and an empty one on ranges outside the document.
    public static func pages(for scope: String, in text: DocumentText) throws(Problem) -> IndexSet {
        let available = IndexSet(text.pages.map(\.number))
        let scope = scope.trimmedLikeWeb
        if scope.isEmpty { return try existing(available, in: available) }
        guard let numbers = scope.firstMatch(of: withLabel, options: .caseInsensitive)?[1] ?? scope.firstMatch(of: plain, options: .caseInsensitive)?[1],
              let expression = try? NSRegularExpression(pattern: range, options: .caseInsensitive) else { throw .unreadable }
        var pages = IndexSet()
        for match in expression.matches(in: numbers, range: NSRange(numbers.startIndex..., in: numbers)) {
            let bounds = (1...2).compactMap { Range(match.range(at: $0), in: numbers) }.map { min(Int(numbers[$0]) ?? .max, 1_000_000) }
            if let low = bounds.min(), let high = bounds.max() { pages.insert(integersIn: low...high) }
        }
        return try existing(pages, in: available)
    }

    /// The pages of the chosen sections, without the ones between them, which the web app included.
    public static func pages(for sections: [DocumentSection], in text: DocumentText) throws(Problem) -> IndexSet {
        var pages = IndexSet()
        for section in sections where section.startPage <= section.endPage { pages.insert(integersIn: section.startPage...section.endPage) }
        return try existing(pages, in: IndexSet(text.pages.map(\.number)))
    }

    /// "Pages 2-3, 7". `pages(for:in:)` reads it back.
    public static func description(of pages: IndexSet) -> String {
        let ranges = pages.rangeView.map { $0.count == 1 ? "\($0.lowerBound)" : "\($0.lowerBound)-\($0.upperBound - 1)" }
        return (pages.count == 1 ? "Page " : "Pages ") + ranges.joined(separator: ", ")
    }

    private static func existing(_ pages: IndexSet, in available: IndexSet) throws(Problem) -> IndexSet {
        let found = pages.intersection(available)
        guard !found.isEmpty else { throw .outside(last: available.last ?? 0) }
        return found
    }

    private static let label = #"(?:pages?|slides?|pp?\.?)\s*"#
    private static let range = #"([0-9]+)(?:\s*(?:[-–—]+|to|through)\s*([0-9]+))?"#
    private static let list = #"([0-9]+(?:\s*(?:[-–—]+|to|through)\s*[0-9]+)?(?:\s*(?:,|;|&|and)+\s*(?:pages?|slides?|pp?\.?)?\s*[0-9]+(?:\s*(?:[-–—]+|to|through)\s*[0-9]+)?)*)"#
    /// Words around the numbers are allowed, other numbers are not.
    private static let withLabel = #"^(?:[^0-9]*\b)?"# + label + list + #"[^0-9]*$"#
    private static let plain = "^" + list + "$"
}
