import Foundation
import ScholarCore

/// The text of a document as it is shown, in UTF-16 units. Finds text and annotated passages in it, off the main thread.
actor PassageIndex: PageSearching {
    private let text: String
    private let units: [UInt16]
    /// Everything but spaces. Text taken from a screen differs from the file mainly in those.
    private lazy var written = Folded(units, keeping: { !Self.isSpace($0) })
    /// Letters and digits only, for passages saved by the web app, which drew Markdown differently.
    private lazy var letters = Folded(units, keeping: Self.isLetter)

    init(_ text: String) {
        self.text = text
        units = Array(text.utf16)
    }

    func matches(of pattern: NSRegularExpression, in pages: ClosedRange<Int>) -> [TextMatch] {
        guard pages.contains(1), !Task.isCancelled else { return [] }
        var found: [TextMatch] = []
        pattern.enumerateMatches(in: text, options: .reportProgress, range: NSRange(location: 0, length: units.count)) { match, _, stop in
            if let match, match.range.length > 0 { found.append(TextMatch(page: 1, range: match.range)) }
            if Task.isCancelled { stop.pointee = true }
        }
        return found
    }

    func matches(of snippet: SearchSnippet) -> [TextMatch] { PassageFinder.matches(of: snippet, on: 1, in: text) }

    /// Where an annotation's passage is: of several like it, the one that follows `before` most closely.
    func locate(_ passage: String, before: String?) -> Range<Int>? {
        let passage = Array(passage.utf16), before = before.map { Array($0.utf16) }
        return written.locate(passage, before: before) ?? letters.locate(passage, before: before)
    }

    /// A selected range as it is stored. `before` is long enough to tell the passage from others like it.
    func selection(_ range: Range<Int>) -> (selection: TextSelection, range: Range<Int>)? {
        var range = range.clamped(to: 0..<units.count)
        while let first = range.first, Self.isSpace(units[first]) { range.removeFirst() }
        while let last = range.last, Self.isSpace(units[last]) { range.removeLast() }
        guard !range.isEmpty else { return nil }
        let passage = Array(units[range])
        var before: ArraySlice<UInt16> = []
        for length in [100, 200, 400, 800, 1600, 3200] {
            var start = max(0, range.lowerBound - length)
            // Whole characters only, so an emoji is never cut in half.
            if start > 0, UTF16.isTrailSurrogate(units[start]) { start += 1 }
            before = units[start..<range.lowerBound]
            if start == 0 || written.locate(passage, before: Array(before))?.lowerBound == range.lowerBound { break }
        }
        let selection = TextSelection(text: String(decoding: passage, as: UTF16.self), page: 1, before: String(decoding: before, as: UTF16.self))
        return (selection, range)
    }

    func string(_ range: Range<Int>) -> String { String(decoding: units[range.clamped(to: 0..<units.count)], as: UTF16.self) }

    private static func isSpace(_ unit: UInt16) -> Bool {
        switch unit {
        case 0x09...0x0D, 0x20, 0x85, 0xA0, 0xAD, 0x1680, 0x2000...0x200D, 0x2028, 0x2029, 0x202F, 0x205F, 0x2060, 0x3000, 0xFEFF: true
        default: false
        }
    }

    private static func isLetter(_ unit: UInt16) -> Bool {
        guard unit < 0x80 else { return !isSpace(unit) && !(0x2010...0x2027).contains(unit) }
        return UInt8(unit).isDigit || UInt8(unit).isLetter
    }

    private struct Folded {
        private var units: [UInt16] = []
        /// Where each unit is in the full text.
        private var places: [Int32] = []
        private let keeping: (UInt16) -> Bool

        init(_ text: [UInt16], keeping: @escaping (UInt16) -> Bool) {
            self.keeping = keeping
            units.reserveCapacity(text.count)
            places.reserveCapacity(text.count)
            for (place, unit) in text.enumerated() where keeping(unit) {
                units.append(unit)
                places.append(Int32(place))
            }
        }

        func locate(_ passage: [UInt16], before: [UInt16]?) -> Range<Int>? {
            let needle = passage.filter(keeping), context = (before ?? []).filter(keeping)
            guard let first = needle.first, needle.count <= units.count else { return nil }
            var best: (start: Int, agreement: Int)?
            units.withUnsafeBufferPointer { units in
                for start in 0...(units.count - needle.count) where units[start] == first {
                    var length = 1
                    while length < needle.count, units[start + length] == needle[length] { length += 1 }
                    guard length == needle.count else { continue }
                    var agreement = 0
                    while agreement < context.count, agreement < start, units[start - 1 - agreement] == context[context.count - 1 - agreement] { agreement += 1 }
                    if agreement > best?.agreement ?? -1 { best = (start, agreement) }
                    // Nothing can follow it more closely.
                    if agreement == context.count { break }
                }
            }
            return best.map { Int(places[$0.start])..<Int(places[$0.start + needle.count - 1]) + 1 }
        }
    }
}
