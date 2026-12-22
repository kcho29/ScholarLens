import Foundation

/// Search terms taken from a question, in any language.
struct Keywords {
    let terms: [String]
    var isEmpty: Bool { terms.isEmpty }

    /// Words of `minimumLength` or more characters that are not stop words, as in the web app, which understood
    /// only A–Z, 0–9 and "_". Words in other scripts count from two characters. Chinese, Japanese and Korean
    /// words are searched as pairs of characters, because they carry endings or have no spaces between them.
    init(_ query: String, ignoring stopWords: Set<String>, minimumLength: Int = 3) {
        terms = query.lowercased().split { !Self.isWordCharacter($0) }.flatMap { word -> [String] in
            if Self.isASCII(word) { return word.count >= minimumLength && !stopWords.contains(String(word)) ? [String(word)] : [] }
            return Self.runs(in: word).flatMap { run, isCJK in
                guard run.count > 1 else { return [String]() }
                return isCJK ? zip(run, run.dropFirst()).map { String([$0, $1]) } : [String(run)]
            }
        }
    }

    static func isASCII(_ word: some StringProtocol) -> Bool { word.utf8.allSatisfy { $0 < 0x80 } }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    private static func runs(in word: Substring) -> [(run: [Character], isCJK: Bool)] {
        var runs: [(run: [Character], isCJK: Bool)] = []
        for character in word {
            let isCJK = isCJK(character)
            if runs.last?.isCJK == isCJK { runs[runs.count - 1].run.append(character) } else { runs.append(([character], isCJK)) }
        }
        return runs
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        return switch scalar.value {
        case 0x3040...0x30FF, 0x3400...0x9FFF, 0xAC00...0xD7AF, 0xF900...0xFAFF, 0x20000...0x3FFFF: true
        default: false
        }
    }
}

/// Lowercased text prepared for counting several keywords in one pass.
struct KeywordIndex {
    private let lowercased: String
    private let wordCounts: [Substring: Int]

    init(_ text: String) {
        lowercased = text.lowercased()
        // ASCII words, bounded the way `\b` bounds them in the web app.
        var counts: [Substring: Int] = [:]
        for word in lowercased.utf8.split(whereSeparator: { !Self.isWordByte($0) }) { counts[Substring(word), default: 0] += 1 }
        wordCounts = counts
    }

    func contains(_ keyword: String) -> Bool { lowercased.utf8.firstRange(of: keyword.utf8) != nil }

    func wholeWordCount(_ keyword: String) -> Int {
        // Other scripts attach endings or omit spaces, so there a match anywhere counts.
        Keywords.isASCII(keyword) ? wordCounts[keyword[...]] ?? 0 : lowercased.utf8.ranges(of: keyword.utf8).count
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
        default: false
        }
    }
}
