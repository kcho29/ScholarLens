import Foundation

/// Turns what was typed into an expression that survives how PDFs store text: line breaks inside
/// phrases, words hyphenated across lines, ligatures and curly quotes.
enum FindPattern {
    static func make(_ query: String) -> NSRegularExpression? {
        let words = query.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        // Spaces at the ends count, so “the ” does not find “there”.
        let start = query.first?.isWhitespace == true ? #"\s"# : "", end = query.last?.isWhitespace == true ? #"\s"# : ""
        let pattern = start + words.map { word(String($0)) }.joined(separator: #"\s+"#) + end
        return try? NSRegularExpression(pattern: pattern, options: .caseInsensitive)
    }

    private static let ligatures = [("ffi", "ﬃ"), ("ffl", "ﬄ"), ("ff", "ﬀ"), ("fi", "ﬁ"), ("fl", "ﬂ")]
    private static let lineEndHyphen = #"(?:[-\u00AD\u2010]\s*\n\s*)?"#

    private static func word(_ word: String) -> String {
        var parts: [String] = []
        var rest = Substring(word)
        while let character = rest.first {
            if let (plain, joined) = ligatures.first(where: { rest.lowercased().hasPrefix($0.0) }) {
                parts.append("(?:\(plain.map(String.init).joined(separator: lineEndHyphen))|\(joined))")
                rest = rest.dropFirst(plain.count)
                continue
            }
            switch character {
            case "'", "’", "‘": parts.append("['’‘]")
            case "\"", "“", "”": parts.append("[\"“”]")
            case "-", "‐", "‑", "–": parts.append(#"[-‐‑–]\s*"#)
            default: parts.append(NSRegularExpression.escapedPattern(for: String(character)))
            }
            rest = rest.dropFirst()
        }
        return parts.joined(separator: lineEndHyphen)
    }
}

struct TextMatch: Sendable, Hashable {
    /// 1-based.
    var page: Int
    /// UTF-16 range in `PDFPage.string`.
    var range: NSRange
}
