import Foundation
import ScholarCore

/// Finds a search result again in the text a viewer shows. The index reads files its own way, so only letters and
/// digits are compared: spaces, line breaks, hyphens and ligatures can differ.
enum PassageFinder {
    static func matches(of snippet: SearchSnippet, on page: Int, in text: String) -> [TextMatch] {
        let written = Letters(text)
        var context: [UInt16] = [], marks: [Range<Int>] = []
        var position = snippet.text.startIndex
        for match in snippet.matches {
            context += Letters(String(snippet.text[position..<match.lowerBound])).units
            let start = context.count
            context += Letters(String(snippet.text[match])).units
            marks.append(start..<context.count)
            position = match.upperBound
        }
        context += Letters(String(snippet.text[position...])).units

        var found: [TextMatch] = []
        for mark in marks where !mark.isEmpty {
            // Less and less of what surrounds it, because that may be laid out elsewhere on the page.
            for reach in [context.count, 40, 12] {
                let around = max(0, mark.lowerBound - reach)..<min(context.count, mark.upperBound + reach)
                guard let start = written.first(context[around]) else { continue }
                let range = written.range(start + mark.lowerBound - around.lowerBound, count: mark.count)
                found.append(TextMatch(page: page, range: range))
                break
            }
        }
        if found.isEmpty, let match = snippet.matches.first, let pattern = FindPattern.make(String(snippet.text[match])),
           let first = pattern.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count)) {
            found = [TextMatch(page: page, range: first.range)]
        }
        return Set(found).sorted { $0.range.location < $1.range.location }
    }

    private struct Letters {
        private(set) var units: [UInt16] = []
        /// The UTF-16 range in the full text that each unit came from.
        private var places: [(start: Int32, end: Int32)] = []

        init(_ text: String) {
            var place: Int32 = 0
            for scalar in text.unicodeScalars {
                let end = place + Int32(UTF16.width(scalar))
                defer { place = end }
                if scalar.isASCII {
                    guard let byte = UInt8(exactly: scalar.value), byte.isLetter || byte.isDigit else { continue }
                    add(UInt16(byte.isLetter ? byte | 0x20 : byte), place, end)
                } else if scalar.properties.isAlphabetic || scalar.properties.numericType != nil {
                    for unit in String(scalar).decomposedStringWithCompatibilityMapping.lowercased().unicodeScalars
                    where !scalar.properties.isDiacritic && !unit.properties.isDiacritic {
                        for part in String(unit).utf16 { add(part, place, end) }
                    }
                }
            }
        }

        private mutating func add(_ unit: UInt16, _ start: Int32, _ end: Int32) {
            units.append(unit)
            places.append((start, end))
        }

        func range(_ start: Int, count: Int) -> NSRange {
            let from = Int(places[start].start), to = Int(places[start + count - 1].end)
            return NSRange(location: from, length: to - from)
        }

        func first(_ needle: ArraySlice<UInt16>) -> Int? {
            guard let head = needle.first, needle.count <= units.count else { return nil }
            return units.withUnsafeBufferPointer { units in
                needle.withUnsafeBufferPointer { needle in
                    (0...(units.count - needle.count)).first { start in
                        guard units[start] == head else { return false }
                        return needle.indices.allSatisfy { units[start + $0] == needle[$0] }
                    }
                }
            }
        }
    }
}
