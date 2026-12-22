import Foundation

/// What someone typed, as phrases that must all occur. Words outside quotes also match longer words that begin with
/// them; text in quotes matches exactly.
struct SearchQuery: Equatable {
    struct Phrase: Equatable {
        enum Ending: Equatable {
            case exact
            /// The last word may continue.
            case prefix
            /// The last Korean syllable may still get a final consonant.
            case openSyllable
        }

        var words: [String]
        var ending: Ending
    }

    private(set) var phrases: [Phrase] = []

    private static let maximumLength = 400
    private static let maximumPhrases = 16
    private static let quotes: Set<Character> = ["\"", "“", "”", "„", "‟", "«", "»", "＂"]

    init(_ text: String, tokenizer: inout SearchTokenizer) {
        let text = SearchTokenizer.normalized(String(text.prefix(Self.maximumLength)))
        var isQuoted = false
        var pieces = [""]
        for character in text {
            if Self.quotes.contains(character) {
                pieces.append("")
                isQuoted.toggle()
            } else {
                pieces[pieces.count - 1].append(character)
            }
        }
        for (index, piece) in pieces.enumerated() {
            // Pieces alternate between outside and inside. A quote still open is being typed, so its last word may continue.
            if index % 2 == 1 {
                add(piece, isOpen: index == pieces.count - 1, tokenizer: &tokenizer)
            } else {
                for word in piece.split(whereSeparator: \.isWhitespace) { add(String(word), isOpen: true, tokenizer: &tokenizer) }
            }
        }
    }

    private mutating func add(_ text: String, isOpen: Bool, tokenizer: inout SearchTokenizer) {
        guard phrases.count < Self.maximumPhrases else { return }
        var text = text
        if isOpen, let last = text.unicodeScalars.last, Hangul.isLoneLetter(last.value) {
            text.unicodeScalars.removeLast()
        }
        let split = tokenizer.tokenize(text)
        guard let last = split.tokens.last else { return }
        let words = split.tokens.map { String(decoding: split.word($0), as: UTF8.self) }
        let ending: Phrase.Ending
        if !isOpen || text.last?.isWhitespace == true {
            ending = .exact
        } else if !last.isSingle {
            ending = .prefix
        } else {
            let scalar = words[words.count - 1].unicodeScalars.first
            ending = scalar.map { Hangul.isOpenSyllable($0.value) } == true ? .openSyllable : .exact
        }
        let phrase = Phrase(words: words, ending: ending)
        if !phrases.contains(phrase) { phrases.append(phrase) }
    }

    /// For FTS5. Every word holds only letters, digits and marks and stands in quotes, so nothing typed is syntax.
    var expression: String? {
        guard !phrases.isEmpty else { return nil }
        return phrases.map(\.expression).joined(separator: " AND ")
    }
}

extension SearchQuery.Phrase {
    fileprivate var expression: String {
        switch ending {
        case .exact: return Self.quoted(words)
        case .prefix: return Self.quoted(words) + "*"
        case .openSyllable:
            guard let base = words.last?.unicodeScalars.first?.value else { return Self.quoted(words) }
            let forms = (0..<Hangul.finalCount).compactMap { Unicode.Scalar(base + $0) }
            return "(" + forms.map { Self.quoted(words.dropLast() + [String($0)]) }.joined(separator: " OR ") + ")"
        }
    }

    private static func quoted(_ words: [String]) -> String { "\"" + words.joined(separator: " ") + "\"" }

    /// The places in the source where the phrase occurs, by the same rules as the index.
    func matches(in text: TokenizedText) -> [Range<Int>] {
        let wanted = words.map { Array($0.utf8) }
        guard let first = wanted.first, let last = wanted.last, text.tokens.count >= wanted.count else { return [] }
        let base = ending == .openSyllable ? words.last?.unicodeScalars.first?.value : nil

        func endMatches(_ token: TokenizedText.Token) -> Bool {
            let word = text.word(token)
            switch ending {
            case .exact: return word.elementsEqual(last)
            case .prefix: return word.starts(with: last)
            case .openSyllable:
                guard let base, let value = String(decoding: word, as: UTF8.self).unicodeScalars.first?.value else { return false }
                return (base..<base + Hangul.finalCount).contains(value)
            }
        }

        var found: [Range<Int>] = []
        for start in 0...(text.tokens.count - wanted.count) {
            let head = text.tokens[start]
            if wanted.count > 1, !text.word(head).elementsEqual(first) { continue }
            let end = text.tokens[start + wanted.count - 1]
            guard endMatches(end) else { continue }
            if wanted.count > 2, !(1..<wanted.count - 1).allSatisfy({ text.word(text.tokens[start + $0]).elementsEqual(wanted[$0]) }) { continue }
            found.append(head.source.lowerBound..<end.source.upperBound)
        }
        return found
    }
}
