import Foundation

/// Guesses headings in documents without an outline.
enum HeadingDetector {
    struct Line {
        var page: Int
        var text: String
        /// How large it is printed, if known.
        var size: Double?
    }

    /// Splits pages that still have their line breaks. The web app removed them first, so it found almost nothing.
    static func lines(in pages: [DocumentText.Page]) -> [Line] {
        pages.flatMap { page in
            page.text.split(separator: lineBreak).map { Line(page: page.number, text: String($0)) }
        }
    }

    static func headings(in lines: [Line]) -> [DocumentSection] {
        let bodySize = bodySize(of: lines)
        var found: [(section: DocumentSection, isPlain: Bool)] = []
        var number: [Int]?
        func add(_ title: String, page: Int, isPlain: Bool = false) {
            let title = title.trimmedLikeWeb
            guard !found.contains(where: { $0.section.title == title }) else { return }
            found.append((DocumentSection(title: title, startPage: page, endPage: page, level: 0, isHeuristic: true), isPlain))
        }
        for line in lines {
            let text = line.text.trimmedLikeWeb
            let scale = line.size.flatMap { size in bodySize.map { size / $0 } }
            // Smaller print is a figure, table or footnote.
            guard text.utf16Length > 3, text.utf16Length < 80, (scale ?? 1) > 0.95 else { continue }
            if let heading = markedHeading(text) {
                number = heading.number ?? number
                add(heading.title, page: line.page)
            } else if let heading = plainHeading(text) {
                if heading.number == [1], found.allSatisfy({ !$0.isPlain || $0.section.startPage == line.page }) {
                    // Numbering starts over on the same page: what came before were affiliations.
                    found.removeAll { $0.isPlain }
                } else if !follows(heading.number, number) {
                    continue
                }
                number = heading.number
                add(heading.title, page: line.page, isPlain: true)
            } else if usualNames.contains(text.lowercased()) || (line.page > 1 && (scale ?? 1) >= 1.15 && isTitle(text)) {
                // On page 1 large print is mostly the title and the authors.
                add(text, page: line.page)
            }
        }
        return found.map(\.section)
    }

    /// The size most of the text is set in.
    private static func bodySize(of lines: [Line]) -> Double? {
        var characters: [Double: Int] = [:]
        for line in lines { if let size = line.size { characters[(size * 10).rounded() / 10, default: 0] += line.text.count } }
        return characters.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
    }

    /// "1. Introduction", "II. Methods" and "RELATED WORK".
    private static func markedHeading(_ line: String) -> (number: [Int]?, title: String)? {
        if let match = line.wholeMatch(of: dotted) { return (parse(match.1), String(match.2)) }
        if let match = line.wholeMatch(of: roman) { return (nil, String(match.1)) }
        // Short capitals alone are labels in a figure.
        guard line.wholeMatch(of: capitals) != nil, line.split(whereSeparator: \.isWhitespace).contains(where: { $0.count > 4 }) else { return nil }
        return (nil, line)
    }

    /// "3 Results" and "3.1 Setup", which most papers use.
    private static func plainHeading(_ line: String) -> (number: [Int], title: String)? {
        guard let match = line.wholeMatch(of: plain), !isUnfinished(line) else { return nil }
        return (parse(match.1), String(match.2))
    }

    private static func isTitle(_ line: String) -> Bool {
        guard let first = line.first, first.isLetter, !first.isLowercase, !isUnfinished(line), !line.contains(where: { "()=[]|".contains($0) }) else { return false }
        return line.count(where: \.isLetter) * 10 >= line.count * 7
    }

    /// A final page number means a table of contents; a final hyphen means a sentence that goes on.
    private static func isUnfinished(_ line: String) -> Bool {
        line.hasSuffix("-") || line.split(separator: " ").last.flatMap { Int($0) } != nil
    }

    private static func parse(_ number: Substring) -> [Int] { number.split(separator: ".").compactMap { Int($0) } }

    /// Table rows also look like headings, so plain numbers must move forward by no more than a skipped heading.
    private static func follows(_ next: [Int], _ previous: [Int]?) -> Bool {
        guard let previous, let major = next.first, let last = previous.first else { return false }
        return previous.lexicographicallyPrecedes(next) && major <= last + 2
    }

    private static let usualNames: Set = [
        "abstract", "introduction", "background", "related work", "methods", "materials and methods", "methodology", "experiments", "results",
        "results and discussion", "discussion", "limitations", "conclusion", "conclusions", "acknowledgements", "acknowledgments", "appendix",
    ]

    // Regex is not Sendable, so these are built where they are used.
    private static var lineBreak: Regex<Substring> { /\s{2,}|\n+/ }
    private static var dotted: Regex<(Substring, Substring, Substring)> { /([0-9]+\.(?:[0-9]+\.)*)\s+([A-Z][A-Za-z\s,:\-]+)/ }
    private static var roman: Regex<(Substring, Substring)> { /(?:I{1,3}V?|VI{0,3}|IX|X{1,2}(?:IX|IV|V?I{0,3}))\.\s+([A-Z][A-Za-z\s,:\-]+)/ }
    private static var capitals: Regex<Substring> { /[A-Z][A-Z\s]{4,}/ }
    private static var plain: Regex<(Substring, Substring, Substring)> { /([0-9]{1,2}(?:\.[0-9]{1,2})*)\s+([A-Z][A-Za-z]{2}[A-Za-z0-9\s,:&'’()\/\-–?]*)/ }
}
