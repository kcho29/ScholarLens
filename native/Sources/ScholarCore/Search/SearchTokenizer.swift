import Foundation

/// Text split into words the way the index stores them, with the place each came from.
struct TokenizedText {
    struct Token {
        /// In `bytes`.
        var range: Range<Int>
        /// UTF-8 offsets in the source.
        var source: Range<Int>
        /// A character of a script written without spaces, which always stands alone.
        var isSingle = false
    }

    /// The folded words, separated by spaces.
    var bytes: [UInt8] = []
    var tokens: [Token] = []

    func word(_ token: Token) -> ArraySlice<UInt8> { bytes[token.range] }
}

/// Splits text into words, ignoring case, accents, ligatures and character width.
///
/// Chinese, Japanese, Korean and Thai are split into single characters. A search for a word in these scripts is a
/// search for its characters in a row, so it is found wherever it stands and without a dictionary. Words broken by
/// a hyphen at the end of a line are added a second time in one piece.
struct SearchTokenizer {
    private enum Folding {
        case separator
        /// Invisible characters and accents that do not end a word.
        case nothing
        case letters([UInt8])
        case singles([[UInt8]])
    }

    /// Stands between the text and the rejoined words, so no phrase matches across. Queries cannot contain it.
    private static let gap = Array("\u{E000}".utf8)
    private static let asciiFolding: [UInt8] = (0..<128).map { byte in
        switch UInt8(byte) {
        case UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "a")...UInt8(ascii: "z"): UInt8(byte)
        case UInt8(ascii: "A")...UInt8(ascii: "Z"): UInt8(byte) + 32
        default: 0
        }
    }

    private var cache: [UInt32: Folding] = [:]

    /// Composes characters first, because PDFs and file names often hold Korean and accents in pieces.
    static func normalized(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 0x80 }) { return text }
        let hasHalfWidthKana = text.unicodeScalars.contains { (0xFF65...0xFF9F).contains($0.value) }
        // Half-width voicing marks only combine with their letter after both have been widened.
        return (hasHalfWidthKana ? text.decomposedStringWithCompatibilityMapping : text).precomposedStringWithCanonicalMapping
    }

    /// `text` should be normalized.
    mutating func tokenize(_ text: String) -> TokenizedText {
        var text = text
        return text.withUTF8 { tokenize($0) }
    }

    /// A character folded like the index does, with Korean syllables taken apart into letters. Empty for punctuation.
    mutating func letters(of character: Character) -> (units: [UInt32], isSingle: Bool) {
        let split = tokenize(Self.normalized(String(character)))
        let units = split.tokens.flatMap { token in
            String(decoding: split.word(token), as: UTF8.self).unicodeScalars.flatMap { Hangul.letters(of: $0.value) }
        }
        return (units, split.tokens.first?.isSingle == true)
    }

    private mutating func tokenize(_ utf8: UnsafeBufferPointer<UInt8>) -> TokenizedText {
        let ascii = Self.asciiFolding
        var result = TokenizedText()
        result.bytes.reserveCapacity(utf8.count + utf8.count / 8)
        result.tokens.reserveCapacity(utf8.count / 5)
        var broken: [Int] = []
        // Index of a word followed by a hyphen and a space, as long as nothing else has followed.
        var hyphenated: Int?
        var open: (byte: Int, source: Int)?
        var end = 0

        func close(isSingle: Bool = false) {
            guard let start = open else { return }
            open = nil
            result.tokens.append(.init(range: start.byte..<result.bytes.count, source: start.source..<end, isSingle: isSingle))
            result.bytes.append(UInt8(ascii: " "))
            if let first = hyphenated, first == result.tokens.count - 2 { broken.append(first) }
            hyphenated = nil
        }
        func begin(_ index: Int) {
            if open == nil { open = (result.bytes.count, index) }
        }

        var index = 0
        while index < utf8.count {
            let byte = utf8[index]
            if byte < 0x80 {
                let folded = ascii[Int(byte)]
                if folded != 0 {
                    begin(index)
                    result.bytes.append(folded)
                    index += 1
                    end = index
                } else {
                    let endsWord = open != nil
                    close()
                    if byte == UInt8(ascii: "-"), endsWord, Self.isSpace(utf8, index + 1) {
                        hyphenated = result.tokens.count - 1
                    } else if !Self.isSpace(utf8, index) {
                        hyphenated = nil
                    }
                    index += 1
                }
                continue
            }

            let (scalar, length) = Self.decode(utf8, at: index)
            let isHyphen = scalar.value == 0x2010 || scalar.value == 0xAD
            if isHyphen, open != nil, Self.isSpace(utf8, index + length) {
                close()
                hyphenated = result.tokens.count - 1
            } else {
                switch folding(of: scalar) {
                case .separator:
                    close()
                    if !scalar.properties.isWhitespace { hyphenated = nil }
                case .nothing:
                    if open != nil { end = index + length }
                case .letters(let bytes):
                    begin(index)
                    result.bytes += bytes
                    end = index + length
                case .singles(let characters):
                    close()
                    hyphenated = nil
                    end = index + length
                    for bytes in characters {
                        begin(index)
                        result.bytes += bytes
                        close(isSingle: true)
                    }
                }
            }
            index += length
        }
        close()
        rejoin(broken, in: &result)
        return result
    }

    private func rejoin(_ broken: [Int], in result: inout TokenizedText) {
        var isFirst = true
        for index in broken {
            let head = result.tokens[index], tail = result.tokens[index + 1]
            // "3- 4" is a range, not a broken word.
            guard let last = result.word(head).last, let first = result.word(tail).first, !Self.isDigit(last), !Self.isDigit(first) else { continue }
            if isFirst {
                let start = result.bytes.count
                result.bytes += Self.gap
                result.tokens.append(.init(range: start..<result.bytes.count, source: 0..<0))
                result.bytes.append(UInt8(ascii: " "))
                isFirst = false
            }
            let start = result.bytes.count
            result.bytes += Array(result.word(head)) + Array(result.word(tail))
            result.tokens.append(.init(range: start..<result.bytes.count, source: head.source.lowerBound..<tail.source.upperBound))
            result.bytes.append(UInt8(ascii: " "))
        }
    }

    private static func isDigit(_ byte: UInt8) -> Bool { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) }

    private static func isSpace(_ utf8: UnsafeBufferPointer<UInt8>, _ index: Int) -> Bool {
        index < utf8.count && (utf8[index] == 0x20 || (0x09...0x0D).contains(utf8[index]))
    }

    /// The buffer comes from a String, so it is always valid UTF-8.
    private static func decode(_ utf8: UnsafeBufferPointer<UInt8>, at index: Int) -> (Unicode.Scalar, Int) {
        let first = UInt32(utf8[index])
        let length = first < 0xE0 ? 2 : first < 0xF0 ? 3 : 4
        guard index + length <= utf8.count else { return ("\u{FFFD}", utf8.count - index) }
        var value = first & (0x7F >> UInt32(length))
        for offset in 1..<length { value = value << 6 | UInt32(utf8[index + offset] & 0x3F) }
        return (Unicode.Scalar(value) ?? "\u{FFFD}", length)
    }

    // MARK: Folding

    private mutating func folding(of scalar: Unicode.Scalar) -> Folding {
        if let known = cache[scalar.value] { return known }
        let result = Self.fold(scalar)
        cache[scalar.value] = result
        return result
    }

    private static func fold(_ scalar: Unicode.Scalar) -> Folding {
        if scalar.properties.isDefaultIgnorableCodePoint || scalar.value == 0x640 || isAccent(scalar) { return .nothing }
        guard isWordPart(scalar) else { return .separator }

        let folded = String(scalar).decomposedStringWithCompatibilityMapping.lowercased().decomposedStringWithCompatibilityMapping
        var kept = String.UnicodeScalarView()
        for part in folded.unicodeScalars where !isAccent(part) {
            guard isWordPart(part) else { return .separator }
            if let plain = plainForms[part] { kept.append(contentsOf: plain.unicodeScalars) } else { kept.append(part) }
        }
        let composed = String(kept).precomposedStringWithCanonicalMapping
        guard let first = composed.unicodeScalars.first else { return .nothing }
        if isUnspaced(first) { return .singles(composed.unicodeScalars.map { Array(String($0).utf8) }) }
        return .letters(Array(composed.utf8))
    }

    private static func isWordPart(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .nonspacingMark, .spacingMark, .enclosingMark, .decimalNumber, .letterNumber, .otherNumber: true
        default: false
        }
    }

    /// Accents, Hebrew points and Arabic vowel signs. Marks that are letters in their script, such as Indic vowels
    /// and the Japanese voicing mark, have other classes and are kept.
    private static func isAccent(_ scalar: Unicode.Scalar) -> Bool {
        let combining = scalar.properties.canonicalCombiningClass.rawValue
        return (10...36).contains(combining) || (200...240).contains(combining)
    }

    /// Letters people type without their stroke or in two letters, which Unicode does not decompose.
    private static let plainForms: [Unicode.Scalar: String] = [
        "ß": "ss", "æ": "ae", "œ": "oe", "ø": "o", "ł": "l", "đ": "d", "ð": "d", "þ": "th", "ħ": "h", "ı": "i", "ς": "σ",
    ]

    private static func isUnspaced(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF: true  // Thai, Lao, Burmese, Khmer
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7FF: true  // Korean
        case 0x3005...0x3007, 0x3040...0x30FF, 0x31F0...0x31FF: true  // Japanese
        default: scalar.properties.isIdeographic
        }
    }
}

/// Korean syllables, which are typed one letter at a time.
enum Hangul {
    static let finalCount: UInt32 = 28

    static func isSyllable(_ value: UInt32) -> Bool { (0xAC00...0xD7A3).contains(value) }

    /// True for "겨", which may still become "경".
    static func isOpenSyllable(_ value: UInt32) -> Bool { isSyllable(value) && (value - 0xAC00) % finalCount == 0 }

    /// A letter that is not part of a syllable yet, as in the middle of typing.
    static func isLoneLetter(_ value: UInt32) -> Bool { (0x3131...0x318E).contains(value) || (0x1100...0x11FF).contains(value) }

    private static let initials: [UInt32] = [0x3131, 0x3132, 0x3134, 0x3137, 0x3138, 0x3139, 0x3141, 0x3142, 0x3143, 0x3145, 0x3146, 0x3147, 0x3148, 0x3149, 0x314A, 0x314B, 0x314C, 0x314D, 0x314E]
    private static let finals: [[UInt32]] = [[], [0x3131], [0x3132], [0x3131, 0x3145], [0x3134], [0x3134, 0x3148], [0x3134, 0x314E], [0x3137], [0x3139], [0x3139, 0x3131], [0x3139, 0x3141], [0x3139, 0x3142], [0x3139, 0x3145], [0x3139, 0x314C], [0x3139, 0x314D], [0x3139, 0x314E], [0x3141], [0x3142], [0x3142, 0x3145], [0x3145], [0x3146], [0x3147], [0x3148], [0x314A], [0x314B], [0x314C], [0x314D], [0x314E]]

    /// The letters in typing order. Initial and final consonants look the same, so "간" is a start of "가나".
    static func letters(of value: UInt32) -> [UInt32] {
        // Folding turns a letter on its own into the initial or the vowel of an unfinished syllable.
        if (0x1100...0x1112).contains(value) { return [initials[Int(value - 0x1100)]] }
        if (0x1161...0x1175).contains(value) { return [0x314F + value - 0x1161] }
        guard isSyllable(value) else { return [value] }
        let index = value - 0xAC00
        return [initials[Int(index / 588)], 0x314F + index % 588 / finalCount] + finals[Int(index % finalCount)]
    }
}
