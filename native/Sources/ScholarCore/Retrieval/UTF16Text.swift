import Foundation

/// Text addressed by UTF-16 code unit, the unit the web app's budgets and offsets are measured in.
/// Swift `Character` offsets would give different limits for emoji, accents and CRLF line ends.
struct UTF16Text: Equatable, Sendable {
    private(set) var units: [UInt16]

    init(_ string: String) { units = Array(string.utf16) }
    private init(units: [UInt16]) { self.units = units }

    var string: String { String(decoding: units, as: UTF16.self) }
    var count: Int { units.count }
    var isEmpty: Bool { units.isEmpty }

    /// Out-of-range bounds are clamped. An emoji cut in half by a bound is left out entirely.
    func slice(_ start: Int, _ end: Int) -> UTF16Text {
        var lower = min(max(0, start), count)
        var upper = min(max(lower, end), count)
        if splitsPair(at: lower) { lower += 1 }
        if upper > lower, splitsPair(at: upper) { upper -= 1 }
        return UTF16Text(units: Array(units[lower..<max(lower, upper)]))
    }

    func prefix(_ length: Int) -> UTF16Text { slice(0, length) }
    func suffix(_ length: Int) -> UTF16Text { slice(count - length, count) }

    func firstIndex(of needle: String, from start: Int = 0) -> Int? {
        let needle = Array(needle.utf16)
        guard let first = needle.first, count >= needle.count, start <= count - needle.count else { return nil }
        for index in start...(count - needle.count) where units[index] == first {
            if units[index..<(index + needle.count)].elementsEqual(needle) { return index }
        }
        return nil
    }

    func lastIndex(of needle: String) -> Int? {
        let needle = Array(needle.utf16)
        guard let first = needle.first, count >= needle.count else { return nil }
        for index in stride(from: count - needle.count, through: 0, by: -1) where units[index] == first {
            if units[index..<(index + needle.count)].elementsEqual(needle) { return index }
        }
        return nil
    }

    func trimmed() -> UTF16Text {
        guard let start = units.firstIndex(where: { !Self.isSpace($0) }),
              let end = units.lastIndex(where: { !Self.isSpace($0) }) else { return UTF16Text(units: []) }
        return UTF16Text(units: Array(units[start...end]))
    }

    /// Runs of whitespace become one space, and the ends are trimmed.
    func collapsingWhitespace() -> UTF16Text {
        var result: [UInt16] = []
        result.reserveCapacity(units.count)
        var pendingSpace = false
        for unit in units {
            if Self.isSpace(unit) {
                pendingSpace = !result.isEmpty
            } else {
                if pendingSpace { result.append(0x20) }
                pendingSpace = false
                result.append(unit)
            }
        }
        return UTF16Text(units: result)
    }

    func words() -> [UTF16Text] {
        units.split(whereSeparator: Self.isSpace).map { UTF16Text(units: Array($0)) }
    }

    /// The JavaScript definition of whitespace, used so both apps split text in the same places.
    static func isSpace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
        default: false
        }
    }

    private func splitsPair(at index: Int) -> Bool {
        index > 0 && index < count && UTF16.isLeadSurrogate(units[index - 1]) && UTF16.isTrailSurrogate(units[index])
    }
}

extension String {
    /// Length as the web app measures it.
    var utf16Length: Int { utf16.count }
    var trimmedLikeWeb: String { UTF16Text(self).trimmed().string }
}
