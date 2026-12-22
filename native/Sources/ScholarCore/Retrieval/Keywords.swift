import Foundation

/// Search terms taken from a question.
struct Keywords {
    let terms: [String]
    var isEmpty: Bool { terms.isEmpty }

    /// Words of three or more characters. The web app understood only A–Z, 0–9 and "_"; terms in other
    /// scripts are kept here, from two characters because "模型" is already a full word.
    init(_ query: String, ignoring stopWords: Set<String>) {
        terms = query.lowercased().split { !Self.isWordCharacter($0) }.map(String.init).filter { word in
            Self.isASCII(word) ? word.count > 2 && !stopWords.contains(word) : word.count > 1
        }
    }

    static func isASCII(_ word: String) -> Bool { word.utf8.allSatisfy { $0 < 0x80 } }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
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
        for word in lowercased[...].utf8.split(whereSeparator: { !Self.isWordByte($0) }) { counts[Substring(word), default: 0] += 1 }
        wordCounts = counts
    }

    func contains(_ keyword: String) -> Bool { lowercased.utf8.firstRange(of: keyword.utf8) != nil }

    func wholeWordCount(_ keyword: String) -> Int {
        // Many scripts put no space between words, so there a match anywhere counts.
        Keywords.isASCII(keyword) ? wordCounts[keyword[...]] ?? 0 : lowercased.utf8.ranges(of: keyword.utf8).count
    }

    private static func isWordByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "_"): true
        default: false
        }
    }
}
