import Foundation

extension ContextBuilder {
    /// What the assistant is told about a highlighted passage: the passage and what comes before it, never after.
    public static func spoilerSafeContext(_ text: DocumentText, selection: String, page: Int) -> String {
        let preceding = precedingText(text, selection: selection, page: page)
        return "Selected text: \"\(selection)\"" + (preceding.isEmpty ? "" : "\n\n" + preceding)
    }

    /// The document up to the end of the selection, keeping the last `limit` units.
    ///
    /// Rendered text and extracted text often differ in line breaks, ligatures or Markdown marks, so the
    /// selection is matched on its letters and digits. If it still cannot be found on its page, that page is
    /// left out: the web app sent the whole page in that case, which revealed what follows.
    public static func precedingText(_ text: DocumentText, selection: String, page: Int, limit: Int = 4000) -> String {
        guard !UTF16Text(selection).trimmed().isEmpty else { return "" }
        var visible = text.pages.filter { $0.number < page }
        if let current = text.pages.first(where: { $0.number == page }), let end = selectionEnd(selection, in: current.text) {
            visible.append(.init(number: page, text: UTF16Text(current.text).prefix(end).string))
        }
        var result = UTF16Text(labelled(visible))
        if result.count > limit {
            result = UTF16Text("..." + result.suffix(limit).string)
            // Start at a page label if one is close.
            if let label = result.firstIndex(of: "[Page "), label < 100 { result = result.slice(label, result.count) }
        }
        return result.trimmed().string
    }

    /// Where the first occurrence of `selection` ends in `page`. An occurrence before the one that was
    /// selected gives less context, which is safe.
    static func selectionEnd(_ selection: String, in page: String) -> Int? {
        let needle = LetterStream(selection), haystack = LetterStream(page)
        let pageUnits = UTF16Text(page)
        guard !needle.letters.isEmpty else {
            let symbols = UTF16Text(selection).trimmed()
            return pageUnits.firstIndex(of: symbols.string).map { $0 + symbols.count }
        }
        if let last = haystack.firstMatch(of: needle) {
            // Take in closing punctuation that was selected too.
            var end = haystack.letters[last].end
            var cursor = end
            for unit in UTF16Text(selection).units[needle.letters[needle.letters.count - 1].end...] where !UTF16Text.isSpace(unit) {
                while cursor < pageUnits.count, UTF16Text.isSpace(pageUnits.units[cursor]) { cursor += 1 }
                guard cursor < pageUnits.count, pageUnits.units[cursor] == unit else { break }
                cursor += 1
                end = cursor
            }
            return end
        }
        // A selection that runs onto the next page matches up to the end of this one.
        return haystack.endsWithStart(of: needle) ? pageUnits.count : nil
    }
}

/// The letters and digits of a text with compatibility forms folded ("ﬁ" is "fi"), remembering where words
/// break and where each letter ends in the original.
private struct LetterStream {
    struct Letter {
        var scalar: Unicode.Scalar
        var startsWord: Bool
        /// UTF-16 offset just after the source character.
        var end: Int
    }

    private(set) var letters: [Letter] = []

    init(_ text: String) {
        var folded: [Unicode.Scalar: [Unicode.Scalar]] = [:]
        let linkTargets = Self.linkTargets(in: text)
        var nextTarget = 0
        var offset = 0
        var startsWord = true
        for scalar in text.unicodeScalars {
            let end = offset + UTF16.width(scalar)
            defer { offset = end }
            while nextTarget < linkTargets.count, linkTargets[nextTarget].upperBound <= offset { nextTarget += 1 }
            if nextTarget < linkTargets.count, linkTargets[nextTarget].contains(offset) {
                startsWord = true
                continue
            }
            if scalar.isASCII, !scalar.properties.isAlphabetic, !("0"..."9").contains(scalar) {
                // Markdown marks can sit inside a word without breaking it.
                if !"*_`~".unicodeScalars.contains(scalar) { startsWord = true }
                continue
            }
            if scalar.properties.isDefaultIgnorableCodePoint { continue } // Soft hyphens and joiners.
            let parts = scalar.isASCII ? [scalar] : folded[scalar] ?? Self.fold(scalar)
            if !scalar.isASCII { folded[scalar] = parts }
            if parts.isEmpty { startsWord = true }
            for part in parts {
                letters.append(Letter(scalar: part, startsWord: startsWord, end: end))
                startsWord = false
            }
        }
    }

    /// Index of the last matched letter. Long selections may differ in spacing; short ones must also agree on
    /// word breaks, or "here" would match "he reads". The first and last words may be partial.
    func firstMatch(of needle: LetterStream) -> Int? {
        let ignoresBreaks = needle.letters.count >= 12
        guard letters.count >= needle.letters.count else { return nil }
        for start in 0...(letters.count - needle.letters.count) where matches(needle, at: start, count: needle.letters.count, ignoringBreaks: ignoresBreaks) {
            return start + needle.letters.count - 1
        }
        return nil
    }

    /// Whether this text ends with at least the first 12 letters of `needle`.
    func endsWithStart(of needle: LetterStream) -> Bool {
        let longest = min(letters.count, needle.letters.count - 1)
        guard longest >= 12 else { return false }
        return (12...longest).contains { matches(needle, at: letters.count - $0, count: $0, ignoringBreaks: true) }
    }

    private func matches(_ needle: LetterStream, at start: Int, count: Int, ignoringBreaks: Bool) -> Bool {
        for index in 0..<count {
            let mine = letters[start + index], theirs = needle.letters[index]
            guard mine.scalar == theirs.scalar else { return false }
            if index > 0, !ignoringBreaks, mine.startsWord != theirs.startsWord { return false }
        }
        return true
    }

    private static func fold(_ scalar: Unicode.Scalar) -> [Unicode.Scalar] {
        String(scalar).decomposedStringWithCompatibilityMapping.unicodeScalars.filter {
            $0.properties.isAlphabetic || $0.properties.numericType != nil || $0.properties.canonicalCombiningClass != .notReordered
        }
    }

    /// The "](address)" part of Markdown links, which the reader does not see.
    private static func linkTargets(in text: String) -> [Range<Int>] {
        guard text.contains("]("), let expression = try? NSRegularExpression(pattern: #"\]\([^()\s]*(?:\([^()\s]*\)[^()\s]*)*(?:\s+"[^"\n]*")?\)"#) else { return [] }
        return expression.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map { $0.range.location..<$0.range.upperBound }
    }
}
