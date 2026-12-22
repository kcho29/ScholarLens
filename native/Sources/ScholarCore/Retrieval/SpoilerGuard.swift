import Foundation

extension ContextBuilder {
    /// What the assistant is told about a highlighted passage: the passage and what comes before it, never after.
    /// - Parameter before: Text shown just before the selection on its page; see `precedingText`.
    public static func spoilerSafeContext(_ text: DocumentText, selection: String, page: Int, before: String? = nil, limit: Int = 4000) -> String {
        let preceding = precedingText(text, selection: selection, page: page, before: before, limit: limit)
        return "Selected text: \"\(selection)\"" + (preceding.isEmpty ? "" : "\n\n" + preceding)
    }

    /// The document up to the end of the selection, keeping the last `limit` units.
    ///
    /// Rendered and extracted text differ in line breaks and ligatures, so the selection is matched on its
    /// letters and digits. If it cannot be found on its page, that page is left out: the web app sent the whole
    /// page in that case, which revealed what follows.
    /// - Parameter before: Text shown just before the selection on its page. It tells repeated words apart;
    ///   100 characters are plenty, and more does no harm. Without it the first occurrence is used, which can
    ///   leave out context but never reveals more.
    public static func precedingText(_ text: DocumentText, selection: String, page: Int, before: String? = nil, limit: Int = 4000) -> String {
        guard !UTF16Text(selection).trimmed().isEmpty else { return "" }
        var visible = text.pages.filter { $0.number < page }
        if let current = text.pages.first(where: { $0.number == page }), let end = selectionEnd(selection, before: before, in: current.text) {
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

    /// Where `selection` ends in `page`, or nil if it is not there.
    private static func selectionEnd(_ selection: String, before: String?, in page: String) -> Int? {
        let needle = LetterStream(selection), haystack = LetterStream(page)
        let before = before.map(LetterStream.init)
        let pageUnits = UTF16Text(page)
        guard let lastLetter = needle.letters.last else {
            let symbols = UTF16Text(selection).trimmed()
            var places: [Int] = []
            while let next = pageUnits.firstIndex(of: symbols.string, from: places.last.map { $0 + 1 } ?? 0) { places.append(next) }
            return haystack.best(places.map { place in haystack.letters.count { $0.end <= place } }, before: before)
                .map { places[$0] + symbols.count }
        }
        let starts = haystack.matches(of: needle)
        if let choice = haystack.best(starts, before: before) {
            // Take in closing punctuation that was selected too.
            var end = haystack.letters[starts[choice] + needle.letters.count - 1].end
            var cursor = end
            for unit in UTF16Text(selection).units[lastLetter.end...] where !UTF16Text.isSpace(unit) {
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
        var offset = 0
        var startsWord = true
        for scalar in text.unicodeScalars {
            let end = offset + UTF16.width(scalar)
            defer { offset = end }
            if scalar.isASCII, !scalar.properties.isAlphabetic, !("0"..."9").contains(scalar) {
                startsWord = true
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

    /// Indices of the letters where `needle` begins. Long selections may differ in spacing; short ones must also
    /// agree on word breaks, or "here" would match "he reads". The first and last words may be partial.
    func matches(of needle: LetterStream) -> [Int] {
        let length = needle.letters.count
        guard length > 0, letters.count >= length else { return [] }
        return (0...(letters.count - length)).filter { matches(needle, at: $0, count: length, ignoringBreaks: length >= 12) }
    }

    /// Which of the ascending `starts` follows `before` most closely: the first one, unless `before` clearly
    /// belongs to another.
    func best(_ starts: [Int], before: LetterStream?) -> Int? {
        guard let before, !before.letters.isEmpty, starts.count > 1 else { return starts.isEmpty ? nil : 0 }
        let agreement = starts.map { start in
            zip(letters[..<start].reversed(), before.letters.reversed()).prefix { $0.scalar == $1.scalar }.count
        }
        guard let highest = agreement.max(), highest >= min(8, before.letters.count) else { return 0 }
        return agreement.firstIndex(of: highest)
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
}
