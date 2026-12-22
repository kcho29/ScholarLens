import Foundation

/// Reads the tutor's `<evaluation>`, `<response>` and `<status>` format as it streams.
/// Models get the format wrong, so when in doubt text stays hidden until the reply is complete.
struct TutorReplyParser {
    private(set) var raw = ""
    private var lastVisible = ""

    /// Returns the visible reply so far when it changed.
    mutating func append(_ delta: String) -> String? {
        raw += delta
        guard let start = Self.responseStart(in: raw, isComplete: false) else { return nil }
        let visible = Self.response(in: raw, from: start)
        guard !visible.isEmpty, visible != lastVisible else { return nil }
        lastVisible = visible
        return visible
    }

    func finish() -> TutorReply {
        let content = if let start = Self.responseStart(in: raw, isComplete: true) {
            Self.response(in: raw, from: start)
        } else {
            Self.textWithoutTags(raw)
        }
        return TutorReply(content: content, evaluationState: Self.evaluation(in: raw), status: Self.status(in: raw), raw: raw)
    }

    static func normalizedStatus(_ text: some StringProtocol) -> TutorReply.Status? {
        let edges = CharacterSet.alphanumerics.inverted
        let word = text.uppercased().trimmingCharacters(in: edges)
            .replacingOccurrences(of: "[ \\-]+", with: "_", options: .regularExpression)
        return TutorReply.Status(rawValue: word)
    }

    // MARK: Tags

    private enum Tag: String { case evaluation, response, status }

    private static func opener(_ tag: Tag) -> String { "<\\s*\(tag.rawValue)\\b[^<>]*>" }
    private static func closer(_ tag: Tag) -> String { "<\\s*/\\s*\(tag.rawValue)\\b[^<>]*>" }

    private static func find(_ pattern: String, in text: String, from start: String.Index? = nil) -> Range<String.Index>? {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive], range: (start ?? text.startIndex)..<text.endIndex)
    }

    /// An evaluation may mention the response tag, so while one is open nothing after it can be trusted yet.
    private static func responseStart(in raw: String, isComplete: Bool) -> String.Index? {
        let first = find(opener(.response), in: raw)
        guard let evaluation = find(opener(.evaluation), in: raw), first.map({ evaluation.lowerBound < $0.lowerBound }) ?? true else {
            return first?.upperBound
        }
        if let end = find(closer(.evaluation), in: raw, from: evaluation.upperBound),
           let response = find(opener(.response), in: raw, from: end.upperBound) {
            return response.upperBound
        }
        return isComplete ? first?.upperBound : nil
    }

    private static let responseEnd = [closer(.response), closer(.evaluation), opener(.evaluation), opener(.status), closer(.status)].joined(separator: "|")

    private static func response(in raw: String, from start: String.Index) -> String {
        let end = find(responseEnd, in: raw, from: start)?.lowerBound ?? raw.endIndex
        return withoutBrackets(withoutPartialTag(raw[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// The format shows each part as `[description]`, and small models keep the brackets around their own words.
    private static func withoutBrackets(_ text: String) -> String {
        guard text.first == "[", text.dropFirst().first?.isLetter == true else { return text }
        var depth = 0
        for index in text.indices {
            if text[index] == "[" { depth += 1 } else if text[index] == "]" { depth -= 1 }
            guard depth == 0 else { continue }
            // Closed before the end: a page reference or a link.
            guard text.index(after: index) == text.endIndex else { return text }
            return text.dropFirst().dropLast().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(text.dropFirst())
    }

    /// Drops a trailing fragment such as `</resp` that may turn into one of our tags.
    private static func withoutPartialTag(_ text: Substring) -> Substring {
        guard let open = text.lastIndex(of: "<"), !text[open...].contains(">") else { return text }
        let name = text[open...].dropFirst().lowercased().drop { $0.isWhitespace || $0 == "/" }
        let isOurs = ["evaluation", "response", "status"].contains { $0.hasPrefix(name) || name.hasPrefix($0) }
        return isOurs ? text[..<open] : text
    }

    private static func evaluation(in raw: String) -> String {
        guard let start = find(opener(.evaluation), in: raw)?.upperBound else { return "" }
        let end = find(closer(.evaluation), in: raw, from: start)
            ?? find([opener(.response), opener(.status)].joined(separator: "|"), in: raw, from: start)
        return raw[start..<(end?.lowerBound ?? raw.endIndex)].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func status(in raw: String) -> TutorReply.Status {
        // The last one: earlier mentions can only be the model thinking aloud.
        if let start = lastOpener(.status, in: raw) {
            let end = find("<", in: raw, from: start)?.lowerBound ?? raw.endIndex
            let text = raw[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
            return normalizedStatus(text) ?? normalizedStatus(text.prefix { !$0.isNewline }) ?? .continue
        }
        return lastLineStatus(raw) ?? .continue
    }

    private static func lastOpener(_ tag: Tag, in raw: String) -> String.Index? {
        var result: String.Index?
        while let next = find(opener(tag), in: raw, from: result) { result = next.upperBound }
        return result
    }

    private static func lastLineStatus(_ text: String) -> TutorReply.Status? {
        let last = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isNewline).last
        // Only the shouted form: "Continue" can be a reply.
        guard let last, last == last.uppercased() else { return nil }
        return normalizedStatus(last)
    }

    /// The reply had no response tag: show what is left once everything hidden is removed.
    private static func textWithoutTags(_ raw: String) -> String {
        var text = raw
        // A template that opens the reasoning block itself leaves only the closing tag.
        if let end = find("</think(ing)?>", in: text) { text.removeSubrange(..<end.upperBound) }
        for tag in [Tag.evaluation, .status] {
            while let start = find(opener(tag), in: text) {
                let end = find(closer(tag), in: text, from: start.upperBound)?.upperBound
                    ?? unclosedEnd(of: tag, in: text, from: start.upperBound)
                text.removeSubrange(start.lowerBound..<end)
            }
            if let end = find(closer(tag), in: text) {
                if tag == .evaluation {
                    text.removeSubrange(..<end.upperBound)
                } else {
                    let line = text[..<end.lowerBound].lastIndex(where: \.isNewline) ?? text.startIndex
                    text.removeSubrange(line..<end.upperBound)
                }
            }
        }
        text = text.replacingOccurrences(of: closer(.response), with: "", options: [.regularExpression, .caseInsensitive])
        text = withoutPartialTag(text[...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if lastLineStatus(text) != nil {
            let line = text.lastIndex(where: \.isNewline) ?? text.startIndex
            text = text[..<line].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    private static func unclosedEnd(of tag: Tag, in text: String, from start: String.Index) -> String.Index {
        switch tag {
        case .status:
            let body = text[start...].drop(while: \.isWhitespace)
            return body.firstIndex(where: \.isNewline) ?? text.endIndex
        default:
            return find(opener(.status), in: text, from: start)?.lowerBound ?? text.endIndex
        }
    }
}
