import Foundation

/// Drops the reasoning some models write before their answer. Only blocks at the start count:
/// an answer may well discuss a `<think>` tag.
struct ReasoningFilter {
    private enum State {
        case start(held: String)
        case reasoning(held: String, closer: String)
        case answer
    }

    private static let tags = [("<think>", "</think>"), ("<thinking>", "</thinking>"), ("[THINK]", "[/THINK]")]
    private var state = State.start(held: "")
    private(set) var sawReasoning = false

    /// Returns the part of the answer that is now certain.
    mutating func append(_ delta: String) -> String {
        var delta = delta
        while true {
            switch state {
            case .answer:
                return delta
            case .start(let held):
                let text = held + delta
                let body = text.drop(while: \.isWhitespace)
                if let (opener, closer) = Self.tags.first(where: { body.hasPrefix($0.0) }) {
                    sawReasoning = true
                    state = .reasoning(held: "", closer: closer)
                    delta = String(body.dropFirst(opener.count))
                } else if body.isEmpty || Self.tags.contains(where: { $0.0.hasPrefix(body) }) {
                    state = .start(held: text)
                    return ""
                } else {
                    state = .answer
                    return sawReasoning ? String(body) : text
                }
            case .reasoning(let held, let closer):
                let text = held + delta
                guard let end = text.range(of: closer) else {
                    // Keep just enough to recognise a closing tag split between deltas.
                    state = .reasoning(held: String(text.suffix(closer.count - 1)), closer: closer)
                    return ""
                }
                state = .start(held: "")
                delta = String(text[end.upperBound...])
            }
        }
    }

    /// Text that was held back in case it began a tag.
    mutating func finish() -> String {
        guard case .start(let held) = state else { return "" }
        state = .answer
        return held
    }
}
