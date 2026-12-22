import Foundation

/// Incremental parser for `text/event-stream`. Works on bytes, so a character split between
/// network reads is only decoded once its line is complete.
struct ServerSentEventParser {
    struct Event: Equatable {
        var name = ""
        var data = ""
    }

    private var line: [UInt8] = []
    private var event = Event()
    private var dataLines: [String] = []
    private var previousWasCR = false
    private var isFirstLine = true

    /// Returns an event as soon as its data is complete JSON (or `[DONE]`), without waiting for the blank
    /// line that should follow: some servers leave it out, and the reader sees the text sooner.
    mutating func append(_ byte: UInt8) -> Event? {
        defer { previousWasCR = byte == 0x0D }
        switch byte {
        case 0x0A where previousWasCR: return nil
        case 0x0A, 0x0D: return endLine()
        default:
            line.append(byte)
            return nil
        }
    }

    /// Call at the end of the stream, for a last event with no line ending.
    mutating func finish() -> Event? {
        if !line.isEmpty, let event = endLine() { return event }
        return dispatch()
    }

    private mutating func endLine() -> Event? {
        var text = String(decoding: line, as: UTF8.self)
        line.removeAll(keepingCapacity: true)
        if isFirstLine {
            isFirstLine = false
            if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
        }
        if text.isEmpty {
            let pending = dispatch()
            event = Event()
            return pending
        }
        let parts = text.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        var value = parts.count > 1 ? String(parts[1]) : ""
        if value.first == " " { value.removeFirst() }

        switch parts[0] {
        case "event":
            event.name = value
        case "data":
            dataLines.append(value)
            if isComplete { return dispatch() }
        case "error":
            // Older llama-server builds report failures in a field of their own.
            event.name = "error"
            dataLines.append(value)
            if isComplete { return dispatch() }
        default:
            break  // Comments, ids and retry hints.
        }
        return nil
    }

    private var isComplete: Bool {
        guard let last = dataLines.last?.last(where: { !$0.isWhitespace }), last == "}" || last == "]" else { return false }
        let joined = dataLines.joined(separator: "\n")
        return joined.trimmingCharacters(in: .whitespaces) == "[DONE]"
            || (try? JSONSerialization.jsonObject(with: Data(joined.utf8))) != nil
    }

    private mutating func dispatch() -> Event? {
        guard !dataLines.isEmpty else { return nil }
        event.data = dataLines.joined(separator: "\n")
        dataLines.removeAll()
        return event
    }
}
