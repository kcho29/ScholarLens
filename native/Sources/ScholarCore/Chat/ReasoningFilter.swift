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

/// Some servers send reasoning without its opening tag, because the prompt already ended with one. Only the closing tag
/// tells, so what came before it is taken back.
struct StrayReasoning {
    private var received: String? = ""

    mutating func append(_ text: String) -> ChatEvent {
        guard received != nil else { return .text(text) }
        received! += text
        // Only the end is new. Searching everything for every token would add up.
        guard let whole = received, whole.suffix(text.count + 8).contains("</think>") else { return .text(text) }
        // An answer about these tags names the opening one too, or puts them in code.
        guard let end = whole.range(of: "</think>"), !whole[..<end.lowerBound].contains("<think>"), whole[..<end.lowerBound].count(where: { $0 == "`" }).isMultiple(of: 2) else {
            return .text(text)
        }
        received = nil
        return .replace(String(whole[end.upperBound...].drop(while: \.isWhitespace)))
    }
}
