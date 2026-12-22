import Foundation

/// Forgiving access to JSON written by the web app, whose shapes changed over time. A value of the wrong type
/// reads as nil.
struct WebJSON {
    private let value: Any?

    init(_ value: Any?) { self.value = value is NSNull ? nil : value }

    init(data: Data) throws { self.init(try JSONSerialization.jsonObject(with: data)) }

    subscript(key: String) -> WebJSON { WebJSON((value as? [String: Any])?[key]) }

    var isObject: Bool { value is [String: Any] }
    var object: [String: WebJSON] { (value as? [String: Any] ?? [:]).mapValues(WebJSON.init) }
    var array: [WebJSON] { (value as? [Any] ?? []).map(WebJSON.init) }
    var string: String? { value as? String }
    var nonEmptyString: String? { string.flatMap { $0.isEmpty ? nil : $0 } }
    var bool: Bool? { value as? Bool }

    var double: Double? {
        let number = (value as? NSNumber)?.doubleValue ?? string.flatMap(Double.init)
        return number.flatMap { $0.isFinite ? $0 : nil }
    }

    var int: Int? { double.flatMap { Int(exactly: $0.rounded()) } }

    /// Ids are strings, except for chat messages, which use `Date.now()`.
    var id: String? { nonEmptyString ?? int.map(String.init) }

    /// Milliseconds since 1970.
    var date: Date? { double.flatMap(Self.date(milliseconds:)) }

    static func date(milliseconds: Double) -> Date? {
        // The range of a JavaScript Date.
        guard milliseconds > 0, milliseconds <= 8.64e15 else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }
}
