import Foundation

/// Turns llama-server's log into something a reader can act on.
enum ServerLog {
    enum Failure: Error, Equatable {
        /// Another program took the port between choosing it and starting.
        case portTaken
        /// The vision file does not work with this model or build.
        case projector
        case other(String)
    }

    static func tail(_ url: URL, bytes: UInt64 = 64 << 10) -> String {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > bytes ? size - bytes : 0)
        return String(decoding: (try? handle.readToEnd()) ?? Data(), as: UTF8.self)
    }

    static func diagnose(_ log: String) -> Failure {
        let text = log.lowercased()
        func has(_ phrases: String...) -> Bool { phrases.contains { text.contains($0) } }

        if has("couldn't bind http server socket") { return .portTaken }
        if has("unknown model architecture", "unsupported model architecture") {
            return .other("The built-in engine does not support this kind of model yet. Choose a different model.")
        }
        if has("out of memory", "insufficient memory", "outofmemory", "failed to allocate", "unable to allocate") {
            return .other("There is not enough free memory for this model. Quit other apps or choose a smaller model.")
        }
        if has("invalid magic", "not within the file bounds", "corrupted or incomplete") {
            return .other("This model file is damaged or incomplete. Download it again or choose a different model.")
        }
        if has("failed to load multimodal model", "unknown projector type") { return .projector }
        let detail = log.split(whereSeparator: \.isNewline).last { $0.contains(" E ") }.map(message)
        return .other("The model could not be started." + (detail.map { " The engine reported: \($0)" } ?? ""))
    }

    /// Drops the time, level and function columns.
    private static func message(_ line: Substring) -> String {
        guard let level = line.range(of: " E ") else { return String(line) }
        let rest = line[level.upperBound...]
        let text = rest.range(of: ": ").map { rest[$0.upperBound...] } ?? rest
        return String(text.trimmingCharacters(in: .whitespaces).prefix(300))
    }
}
