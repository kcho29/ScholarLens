import Foundation

public struct NameMatch: Sendable, Hashable {
    /// Higher is better. Names that begin with what was typed score about 16.
    public var score: Double
    /// The parts of the name that match, in order.
    public var matches: [Range<String.Index>]
}

/// Finds names from a few letters, in any order of words: "att nee" and "aiayn" both find "Attention is all you need".
///
/// Letters must follow each other or start a word, so that short queries do not match everything. From four letters
/// on, small gaps inside a word are allowed too ("trnsformer"). Korean also matches by initial consonants ("ㅅㄱㅁ").
public actor NameSearch {
    private struct Name {
        /// Folded letters and digits. Korean syllables take several.
        var units: [UInt32] = []
        /// The character each unit came from.
        var characters: [Int] = []
        var startsWord: [Bool] = []
    }

    private var tokenizer = SearchTokenizer()
    private var cache: [String: Name] = [:]

    public init() {}

    /// One entry for each name, nil when it does not match.
    public func matches(for query: String, in names: [String]) throws -> [NameMatch?] {
        let words = String(query.prefix(200)).split(whereSeparator: \.isWhitespace).prefix(8).map { prepare(String($0)).units }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return names.map { _ in nil } }
        if cache.count > 20_000 { cache = [:] }
        return try names.enumerated().map { index, name in
            if index % 256 == 0 { try Task.checkCancellation() }
            return match(words, in: name)
        }
    }

    private func match(_ words: [[UInt32]], in name: String) -> NameMatch? {
        let prepared: Name
        if let known = cache[name] { prepared = known } else {
            prepared = prepare(name)
            cache[name] = prepared
        }
        var total = 0.0
        var characters: Set<Int> = []
        for word in words {
            guard let found = Self.align(word, with: prepared) else { return nil }
            total += found.score
            characters.formUnion(found.units.map { prepared.characters[$0] })
        }
        // Between equal matches the shorter name is closer to what was typed.
        let score = total / Double(words.count) - min(2, Double(prepared.units.count) / 60)
        return NameMatch(score: score, matches: Self.ranges(of: characters, in: name))
    }

    private func prepare(_ text: String) -> Name {
        var name = Name()
        var followsLetter = false, followsLowercase = false, followsDigit = false
        for (index, character) in text.enumerated() {
            let folded = tokenizer.letters(of: character)
            guard let first = folded.units.first else {
                (followsLetter, followsLowercase, followsDigit) = (false, false, false)
                continue
            }
            let isDigit = character.isNumber
            let starts = !followsLetter || folded.isSingle || isDigit != followsDigit || (character.isUppercase && followsLowercase)
            name.units.append(first)
            name.units += folded.units.dropFirst()
            for offset in folded.units.indices {
                name.characters.append(index)
                name.startsWord.append(offset == 0 && starts)
            }
            (followsLetter, followsLowercase, followsDigit) = (true, character.isLowercase, isDigit)
        }
        return name
    }

    /// The best way to lay a word over a name, or nil when none is good enough.
    private static func align(_ word: [UInt32], with name: Name) -> (score: Double, units: [Int])? {
        let width = name.units.count
        guard !word.isEmpty, word.count <= width else { return nil }
        let none = -Double.infinity
        let allowsGaps = word.count >= 4
        var previous = Array(repeating: none, count: width)
        // Where the letter before was placed, for every letter and place.
        var origins = Array(repeating: -1, count: word.count * width)

        for (row, unit) in word.enumerated() {
            var current = Array(repeating: none, count: width)
            // The best place for the letter before, among those further to the left.
            var best = none, bestPlace = -1
            for place in 0..<width {
                if row > 0, place > 1, previous[place - 2] > best { (best, bestPlace) = (previous[place - 2], place - 2) }
                guard name.units[place] == unit else { continue }
                if row == 0 {
                    current[place] = place == 0 ? 18 : name.startsWord[place] ? 16 : 4
                    continue
                }
                guard place > 0 else { continue }
                var score = previous[place - 1] + 16, origin = place - 1
                if name.startsWord[place], best + 11 > score { (score, origin) = (best + 11, bestPlace) }
                if allowsGaps, !name.startsWord[place] {
                    for gap in 1...2 where place - 1 - gap >= 0 {
                        // Not across the start of a word.
                        if (place - gap..<place).contains(where: { name.startsWord[$0] }) { break }
                        let candidate = previous[place - 1 - gap] + 6 - 3 * Double(gap)
                        if candidate > score { (score, origin) = (candidate, place - 1 - gap) }
                    }
                }
                if score > none {
                    current[place] = score
                    origins[row * width + place] = origin
                }
            }
            previous = current
        }

        guard let end = previous.indices.max(by: { previous[$0] < previous[$1] }) else { return nil }
        let score = previous[end] / Double(word.count)
        guard score >= 9 else { return nil }
        var units: [Int] = [], place = end
        for row in word.indices.reversed() {
            units.append(place)
            place = origins[row * width + place]
        }
        return (score, units.reversed())
    }

    private static func ranges(of characters: Set<Int>, in name: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        for (offset, index) in name.indices.enumerated() where characters.contains(offset) {
            let end = name.index(after: index)
            if let last = ranges.last, last.upperBound == index { ranges[ranges.count - 1] = last.lowerBound..<end } else { ranges.append(index..<end) }
        }
        return ranges
    }
}
