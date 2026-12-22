import Foundation

/// Guesses headings in documents without an outline.
enum HeadingDetector {
    /// `pages` must still have their line breaks. The web app removed them first, so it found almost nothing.
    static func headings(in pages: [DocumentText.Page]) -> [DocumentSection] {
        var found: [(section: DocumentSection, isPlain: Bool)] = []
        var number: [Int]?
        func add(_ title: String, page: Int, isPlain: Bool) {
            let title = title.trimmedLikeWeb
            guard !found.contains(where: { $0.section.title == title }) else { return }
            found.append((DocumentSection(title: title, startPage: page, endPage: page, level: 0, isHeuristic: true), isPlain))
        }
        for page in pages {
            for line in lines(of: page.text) {
                if let heading = webHeading(line) {
                    number = heading.number ?? number
                    add(heading.title, page: page.number, isPlain: false)
                } else if let heading = plainHeading(line) {
                    if heading.number == [1], found.allSatisfy({ !$0.isPlain || $0.section.startPage == page.number }) {
                        // Numbering starts over on the same page: what came before were affiliations.
                        found.removeAll(where: \.isPlain)
                    } else if !follows(heading.number, number) {
                        continue
                    }
                    number = heading.number
                    add(heading.title, page: page.number, isPlain: true)
                }
            }
        }
        return found.map(\.section)
    }

    private static func lines(of text: String) -> [String] {
        text.split(separator: lineBreak)
            .map { String($0).trimmedLikeWeb }
            .filter { $0.utf16Length > 3 && $0.utf16Length < 80 }
    }

    /// The web app's patterns: "1. Introduction", "II. Methods" and "RELATED WORK".
    private static func webHeading(_ line: String) -> (number: [Int]?, title: String)? {
        if let match = line.wholeMatch(of: dotted) { return (parse(match.1), String(match.2)) }
        if let match = line.wholeMatch(of: roman) { return (nil, String(match.1)) }
        return line.wholeMatch(of: capitals).map { (nil, String($0.output)) }
    }

    /// "3 Results" and "3.1 Setup", which most papers use.
    private static func plainHeading(_ line: String) -> (number: [Int], title: String)? {
        line.wholeMatch(of: plain).map { (parse($0.1), String($0.2)) }
    }

    private static func parse(_ number: Substring) -> [Int] { number.split(separator: ".").compactMap { Int($0) } }

    /// Table rows also look like headings, so plain numbers must move forward by no more than a skipped heading.
    private static func follows(_ next: [Int], _ previous: [Int]?) -> Bool {
        guard let previous, let major = next.first, let last = previous.first else { return false }
        return previous.lexicographicallyPrecedes(next) && major <= last + 2
    }

    // Regex is not Sendable, so these are built where they are used.
    private static var lineBreak: Regex<Substring> { /\s{2,}|\n+/ }
    private static var dotted: Regex<(Substring, Substring, Substring)> { /([0-9]+\.(?:[0-9]+\.)*)\s+([A-Z][A-Za-z\s,:\-]+)/ }
    private static var roman: Regex<(Substring, Substring)> { /(?:I{1,3}V?|VI{0,3})\.\s+([A-Z][A-Za-z\s,:\-]+)/ }
    private static var capitals: Regex<Substring> { /[A-Z][A-Z\s]{4,}/ }
    private static var plain: Regex<(Substring, Substring, Substring)> { /([0-9]{1,2}(?:\.[0-9]{1,2})*)\s+([A-Z][A-Za-z]{2}[A-Za-z0-9\s,:&'’()\/\-–?]*)/ }
}
