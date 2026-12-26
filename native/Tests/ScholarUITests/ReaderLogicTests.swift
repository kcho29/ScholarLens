import AppKit
import ScholarCore
import Testing
@testable import ScholarUI

@Suite struct PageLayoutTests {
    @Test func spreads() {
        #expect(PageLayout.single.spread(containing: 4, of: 9) == 4...4)
        #expect(PageLayout.paired.spread(containing: 4, of: 9) == 3...4)
        #expect(PageLayout.paired.spread(containing: 9, of: 9) == 9...9)
        #expect(PageLayout.book.spread(containing: 1, of: 9) == 1...1)
        #expect(PageLayout.book.spread(containing: 5, of: 9) == 4...5)
        #expect(PageLayout.book.spread(containing: 8, of: 8) == 8...8)
        #expect(PageLayout.paired.spread(containing: 99, of: 3) == 3...3)
        #expect(PageLayout.paired.spread(containing: 1, of: 0) == 1...1)
    }

    /// Next and previous reach every page exactly once, in both directions.
    @Test(arguments: PageLayout.allCases, 1...10)
    func turningVisitsEverySpread(layout: PageLayout, count: Int) {
        var page = 1, seen = Array(layout.spread(containing: 1, of: count)), starts = [1]
        while let next = layout.page(after: page, of: count) {
            page = next
            starts.append(page)
            seen += layout.spread(containing: page, of: count)
        }
        #expect(seen == Array(1...count))
        var back = [page]
        while let previous = layout.page(before: page, of: count) { page = previous; back.append(page) }
        #expect(back == starts.reversed())
    }

    @Test func cropKeepsOuterMarginsOfASpread() {
        // Cropping takes the outside of a spread, and the distance the inside.
        #expect(PageLayout.paired.visibleArea(of: 1, croppedBy: 10) == PercentRect(x: 5, y: 10, width: 95, height: 80))
        #expect(PageLayout.paired.visibleArea(of: 1, croppedBy: 0, overlap: 20) == PercentRect(x: 0, y: 0, width: 80, height: 100))
        #expect(PageLayout.paired.visibleArea(of: 2, croppedBy: 0, overlap: 20) == PercentRect(x: 20, y: 0, width: 80, height: 100))
        #expect(PageLayout.book.visibleArea(of: 2, croppedBy: 0, overlap: 20) == PercentRect(x: 0, y: 0, width: 80, height: 100))
        #expect(PageLayout.book.visibleArea(of: 1, croppedBy: 0, overlap: 20) == PercentRect(x: 0, y: 0, width: 100, height: 100))
        #expect(PageDistance.gap(0) == 10 && PageDistance.overlap(0) == 0 && PageDistance.gap(-5) == 0 && PageDistance.overlap(-25) == 20)
        #expect(PageLayout.single.visibleArea(of: 2, croppedBy: 10) == PercentRect(x: 5, y: 10, width: 90, height: 80))
    }

    @Test func zoomStaysInRange() {
        #expect(PageZoom.larger(than: 9.95) == 10)
        #expect(PageZoom.smaller(than: 0.6) == 0.5)
        #expect(PageZoom.smaller(than: 0.4) == 0.4)
    }
}

@Suite struct FindPatternTests {
    private func found(_ query: String, in text: String) -> [String] {
        guard let pattern = FindPattern.make(query) else { return [] }
        return pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map { (text as NSString).substring(with: $0.range) }
    }

    @Test func matchesHowPDFsStoreText() {
        #expect(found("THE", in: "the other The") == ["the", "the", "The"])
        #expect(found("deep  learning", in: "deep\nlearning") == ["deep\nlearning"])
        #expect(found("attention", in: "atten-\ntion") == ["atten-\ntion"])
        #expect(found("difficult", in: "diﬃcult") == ["diﬃcult"])
        #expect(found("don't", in: "don’t") == ["don’t"])
        #expect(found("self-attention", in: "self-\nattention") == ["self-\nattention"])
        #expect(found("naïve 😀", in: "a naïve 😀 b") == ["naïve 😀"])
    }

    @Test func treatsSymbolsLiterally() {
        #expect(found("f(x)", in: "f(x) fx") == ["f(x)"])
        #expect(found(".*", in: "abc") == [])
        #expect(found("a.b", in: "acb a.b") == ["a.b"])
        #expect(found("aa", in: "aaaa").count == 2)
        #expect(found("the ", in: "there the end").count == 1)
        #expect(FindPattern.make("  \n") == nil)
    }
}

@MainActor @Test func damagedCropFallsBackToZero() {
    #expect(ReaderPreferences.validCrop(8.0) == 8)
    for value in [nil, "junk", 99.0, -1.0, Double.nan] as [Any?] { #expect(ReaderPreferences.validCrop(value) == 0) }
}

@Suite struct CitationTests {
    private func numbers(_ text: String) -> [[Int]] { CitationMarker.all(in: text).map(\.numbers) }

    @Test func readsMarkers() {
        #expect(numbers("as shown [12].") == [[12]])
        #expect(numbers("see [3, 7] and [4–6]") == [[3, 7], [4, 5, 6]])
        #expect(numbers("in [12, p. 4] and [2, Theorem 3]") == [[12], [2]])
        #expect(numbers("both [1][2]") == [[1], [2]])
    }

    @Test(arguments: ["x ∈ [1, 5]", "a[1]", "f(x)[2]", "[0, 1]", "[1.5]", "[a]", "[9–3]", "[1–900]", "y = [1, 2]", "[]"])
    func ignoresWhatIsNotACitation(text: String) { #expect(numbers(text) == []) }

    @Test func readsABibliography() {
        let index = CitationIndex(pages: SamplePaper.pages)
        #expect(index.lookup([1])?.first == ReferenceEntry(number: 1, text: "A. Adler. Marking up the margins. Journal of Reading, 12(3), 1995.", page: 3))
        #expect(index.lookup([3])?.first?.text == "C. Clark. Memory and notes. In Proceedings, 2010.")
        #expect(index.lookup([1, 2])?.map(\.number) == [1, 2])
        #expect(index.lookup([9]) == nil)
        #expect(index.lookup([1, 9]) == nil)
        #expect(index.lookup([]) == nil)
    }

    @Test func readsEntriesWithFullStops() {
        let index = CitationIndex(pages: ["8. Bibliography\n1. Adler, A.: On margins.\n2. Baker, B.: On books and read-\ning them."])
        #expect(index.lookup([2])?.first?.text == "Baker, B.: On books and reading them.")
    }

    @Test func staysSilentWhenUnsure() {
        func entry(_ number: Int, in page: String) -> [ReferenceEntry]? { CitationIndex(pages: [page]).lookup([number]) }
        // No heading, out of order, labels apart from their text, and two lists that disagree.
        #expect(entry(1, in: "[1] A. Adler. On margins.\n[2] B. Baker. On books.") == nil)
        #expect(entry(2, in: "References\n[1] A. Adler. On margins.\n[4] D. Dunn. On ink.\n[2] B. Baker. On books.") == nil)
        #expect(entry(2, in: "References\n[1]\n[2]\nA. Adler. On margins.\nB. Baker. On books.") == nil)
        let chapters = CitationIndex(pages: ["References\n[1] A. Adler. On margins.\n[2] B. Baker. On books.", "References\n[1] C. Clark. On notes.\n[2] D. Dunn. On ink."])
        #expect(chapters.lookup([1]) == nil)
    }

    @Test func dropsRunningHeadersInsideEntries() {
        let pages = (1...3).map { "A Paper About Reading\n\($0)\nBody text for the page \($0) goes here.\nMore." }
            + ["A Paper About Reading\n4\nReferences\n[1] A. Adler. On the long history\nof reading and", "A Paper About Reading\n5\nwriting. 1995.\n[2] B. Baker. On books."]
        #expect(CitationIndex(pages: pages).lookup([1])?.first?.text == "A. Adler. On the long history of reading and writing. 1995.")
    }

    @Test func lastEntryDoesNotSwallowWhatFollows() {
        let index = CitationIndex(pages: ["References\n[1] A. Adler. On margins, a long title that fills\nthe line. 1995.\n[2] B. Baker. On books, a long title that fills it\nwell. 2001.\nProofs of the main theorem go here and run on\nfor many lines."])
        #expect(index.lookup([2])?.first?.text == "B. Baker. On books, a long title that fills it well. 2001.")
    }
}

@Suite struct ReaderShortcutTests {
    private func resolve(_ key: String, _ modifiers: NSEvent.ModifierFlags = [], typing: Bool = false) -> ReaderShortcut? {
        ReaderShortcut.resolve(characters: key, modifiers: modifiers, isTyping: typing)
    }

    private let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)

    @Test func plainKeysWaitWhileTyping() {
        // Arrow keys arrive with the function and keypad flags set.
        #expect(resolve(left, [.function, .numericPad]) == .previousPage)
        #expect(resolve("f") == .toggleFullScreen)
        #expect(resolve("F", .shift) == .toggleFullScreen)
        #expect(resolve("\u{1b}") == .escape)
        for key in [left, "f", "F", "\u{1b}"] { #expect(resolve(key, typing: true) == nil) }
        #expect(resolve(left, .shift) == nil)
        #expect(resolve("x") == nil)
        #expect(resolve("") == nil)
    }

    @Test func commandsWorkWhileTyping() {
        #expect(resolve("f", .command, typing: true) == .find)
        #expect(resolve("g", .command) == .findNext)
        #expect(resolve("G", [.command, .shift]) == .findPrevious)
        #expect(resolve("+", [.command, .shift]) == .zoomIn)
        #expect(resolve("=", .command) == .zoomIn)
        #expect(resolve("2", .command) == .layout(.paired))
        // These colour the selection.
        #expect(resolve("2", [.command, .control]) == nil)
        #expect(resolve("f", [.command, .control]) == nil)
        #expect(resolve(left, .command) == nil)
    }
}

@MainActor @Suite struct IdleVisibilityTests {
    @Test func hidesWhenThePointerRests() async throws {
        let idle = IdleVisibility(startDelay: .milliseconds(20), moveDelay: .milliseconds(20))
        try await Task.sleep(for: .milliseconds(60))
        #expect(idle.isVisible)
        idle.start()
        try await wait { !idle.isVisible }
        idle.pointerMoved()
        #expect(idle.isVisible)
        idle.isHeld = true
        try await Task.sleep(for: .milliseconds(80))
        #expect(idle.isVisible)
        idle.isHeld = false
        try await wait { !idle.isVisible }
        idle.finish()
        #expect(idle.isVisible)
    }
}

/// Polls until `condition` holds, or fails after five seconds.
@MainActor func wait(_ what: Comment = "Timed out", sourceLocation: SourceLocation = #_sourceLocation, until condition: () async -> Bool) async throws {
    for _ in 0..<500 {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record(what, sourceLocation: sourceLocation)
}

@Suite struct CurrentHeadingTests {
    /// Above a heading partway down a page, the reader is still in the section before it.
    @Test func aSectionCarriesOverUntilTheNextHeading() {
        func section(_ start: Int, _ end: Int, _ offset: Double?, level: Int = 0) -> DocumentSection {
            var section = DocumentSection(title: "S", startPage: start, endPage: end, level: level)
            section.startOffset = offset
            return section
        }
        let low = [section(1, 9, nil), section(3, 5, 9, level: 1), section(5, 9, 60, level: 1)]
        #expect(low.heading(at: 5) == 1)
        #expect(low.heading(at: 5, offset: 70) == 2)
        // A heading at the top of its page starts the page.
        let top = [section(1, 9, nil), section(3, 4, 9, level: 1), section(5, 9, 9, level: 1)]
        #expect(top.heading(at: 5) == 2)
    }
}
