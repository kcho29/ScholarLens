import Foundation

/// A value saved in its own file, with the id it belongs to. Filenames are derived from ids and cannot be reversed.
struct Owned<Owner: Codable & Sendable, Value: Codable & Sendable>: Codable, Sendable {
    var owner: Owner
    var value: Value
}

/// JSON for the library's records.
///
/// Decoding takes a template, an instance holding the default for every field. A record written before a field
/// existed gets the template's value, so adding a field with a default never makes an old library unreadable.
enum RecordCoding {
    /// These say what a record is, so they are never filled in, neither whole nor in part.
    private static let identityKeys: Set<String> = ["id", "kind", "role", "owner"]

    static func encode(_ value: some Encodable) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    static func decode<T: Codable>(_ data: Data, template: T) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch let error as DecodingError {
            guard let stored = try? JSONSerialization.jsonObject(with: data) else { throw error }
            let defaults = try JSONSerialization.jsonObject(with: encode(template))
            let filled = fill(stored, from: defaults)
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: filled))
        }
    }

    /// Settings are independent of one another, so one bad value should not reset the rest.
    static func salvageSettings(_ data: Data) -> AppSettings {
        var best = AppSettings()
        guard let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return best }
        var accepted: [String: Any] = [:]
        for (key, value) in stored {
            var candidate = accepted
            candidate[key] = value
            guard let json = try? JSONSerialization.data(withJSONObject: candidate),
                  let settings = try? decode(json, template: AppSettings()) else { continue }
            accepted = candidate
            best = settings
        }
        return best
    }

    /// A one-element array in the template describes every element; the array itself defaults to empty.
    private static func fill(_ stored: Any, from template: Any) -> Any {
        if var object = stored as? [String: Any], let defaults = template as? [String: Any] {
            for (key, value) in defaults where !identityKeys.contains(key) {
                if let existing = object[key], !(existing is NSNull) {
                    object[key] = fill(existing, from: value)
                } else if key != "value" { // an `Owned` without its value is damaged
                    object[key] = value is [Any] ? [Any]() : value
                }
            }
            return object
        }
        if let list = stored as? [Any], let element = (template as? [Any])?.first {
            return list.map { fill($0, from: element) }
        }
        return stored
    }
}

enum RecordTemplate {
    static let project = Project(id: "", name: "Untitled project")
    static let document = Document(id: "", name: "Untitled", kind: .pdf)
    static let messages = [ChatMessage(id: "", role: .user, content: "")]
    static let annotations = [Annotation(
        id: "", kind: .highlight, page: 1,
        rects: [PercentRect(x: 0, y: 0, width: 0, height: 0)],
        messages: messages
    )]
    static let tutorSession = TutorSession(scope: "", depth: .comprehension, chunks: [""], messages: messages)
}
