import AppKit
import Testing
@testable import ScholarUI

@MainActor private func kinds(_ document: MarkdownDocument) -> [String] {
    document.segments.map { segment in
        switch segment.content {
        case .prose: "prose"
        case .code: "code"
        case .table: "table"
        case .math: "math"
        case .rule: "rule"
        }
    }
}

@MainActor private func text(_ document: MarkdownDocument) -> String {
    document.segments.map { segment in
        switch segment.content {
        case .prose(let parts): parts.map(\.copyText).joined(separator: "\n")
        case .code(let code): code.code
        case .table(let table): table.source
        case .math(let formula, _): formula.source
        case .rule: "---"
        }
    }.joined(separator: "\n")
}

@MainActor private func links(_ text: String, pageCount: Int = 20) -> [String] {
    var found: [String] = []
    for segment in MarkdownDocument.parsed(text, pageCount: pageCount).segments {
        guard case .prose(let parts) = segment.content else { continue }
        for part in parts {
            part.enumerateAttribute(.link, in: NSRange(location: 0, length: part.length)) { value, range, _ in
                if let url = value as? URL { found.append("\((part.string as NSString).substring(with: range))→\(url.absoluteString)") }
            }
        }
    }
    return found
}

private func formulas(_ text: String) -> [String] {
    MarkdownScan(Array(text.utf8), isComplete: true).formulas.map { ($0.formula.isDisplay ? "D:" : "") + $0.formula.latex }
}

@Suite struct MathDelimiters {
    @Test(arguments: [
        ("a $x_1$ b", ["x_1"]),
        ("a $$x$$ b", ["D:x"]),
        (#"a \(x\) and \[y\]"#, ["x", "D:y"]),
        ("$$\na\n\nb\n$$", ["D:a\n\nb"]),
        ("> $$\n> a\n> $$", ["D:a"]),
        ("$$\nf(x)\n> 0\n$$", ["D:f(x)\n> 0"]),
        (">> $$\n>> a\n>> $$", ["D:a"]),
        ("$n$th and $k$NN, ($x$)", ["n", "k", "x"]),
        ("$3$ and $2 \\times 3$", ["3", "2 \\times 3"]),
        ("$5x$ is $5 + x$", ["5x", "5 + x"]),
        ("$x$$y$", ["x", "y"]),
        ("$한글$", ["한글"]),
    ]) func found(text: String, expected: [String]) { #expect(formulas(text) == expected) }

    @Test(arguments: [
        "It costs $5 and $10.", "from $5 to $10", "$5-$10", "$5/$10", "**$5** and **$10**", "$1,000 or $2.50 a month",
        "paid $5 and got 10$ back", "US$5, HK$10", "$ x $", "a $", "$", "$$", "$$$$", "\\$x\\$", "`$x$`", "``a ` $x$``", "```\n$x$\n```", "~~~py\n$$x$$\n~~~",
        "- a\n  ```\n  $x$\n  ```", "$a\n\nb$", "\\(a\n\nb\\)", "\\\\(x)", "$x\n```\n$\n```",
    ]) func notFound(text: String) { #expect(formulas(text).isEmpty) }

    @Test func aFenceAfterAStrayBacktickIsStillCode() {
        #expect(formulas("a ` b\n```\n$x$\n```\n$y$") == ["y"])
    }
}

@MainActor @Suite struct MarkdownRendering {
    @Test func everyBlockKind() {
        let document = MarkdownDocument.parsed(Sample.rich, pageCount: 15)
        #expect(kinds(document) == ["prose", "math", "prose", "math", "prose", "table", "prose", "code", "rule", "prose"])
        let copied = text(document)
        #expect(copied.contains("Training cost about $5 and $10 per run."))
        #expect(copied.contains(#"for large $d_k$ the"#))
        #expect(copied.contains("[x] Read the abstract") && copied.contains("[ ] Check the appendix"))
        #expect(copied.contains(#"$\notacommand{x}$, and <b>HTML</b> stays text."#))
    }

    @Test(arguments: [">", "> ", "- > ", "1. >"]) func endlessQuotationsDoNotUseUpTheStack(mark: String) {
        #expect(text(.parsed(String(repeating: mark, count: 20_000) + "word", pageCount: 0)).contains("word"))
        #expect(text(.parsed(">> a > b", pageCount: 0)) == "a > b")
    }

    @Test func htmlIsTextAndNeverRendered() {
        #expect(text(.parsed("<script>alert(1)</script>\n\n<img src=x onerror=y> a<br>b", pageCount: 0)) == "<script>alert(1)</script>\n<img src=x onerror=y> a<br>b")
    }

    @Test func lineBreaksAreKeptAsOnTheWeb() {
        #expect(text(.parsed("one\ntwo  \nthree", pageCount: 0)) == "one\ntwo\nthree")
    }

    @Test func numberingSurvivesLooseLists() {
        #expect(text(.parsed("3. a\n\n1. b\n\n1. c\n\nend", pageCount: 0)) == "3. a\n4. b\n5. c\nend")
    }

    @Test func privateCharactersInTheSourceCannotImitateFormulas() {
        #expect(!text(.parsed("a \u{EDD0}0\u{EDD1} $x$", pageCount: 0)).contains("\u{EDD0}"))
    }

    @Test func pipesInsideTableFormulasDoNotSplitCells() throws {
        let document = MarkdownDocument.parsed("| a | b |\n|---|---|\n| $|x|$ | `c` |", pageCount: 0)
        guard case .table(let table) = try #require(document.segments.first).content else { Issue.record("not a table"); return }
        #expect(table.rows.map { $0.map(\.copyText) } == [["$|x|$", "c"]])
    }

    @Test(arguments: [
        #"\frac{1"#, #"\left("#, #"\unknown{x}"#, #"\begin{foo}x\end{foo}"#, "}", String(repeating: "{", count: 5000),
        String(repeating: #"\sqrt{"#, count: 900) + String(repeating: "}", count: 900), String(repeating: #"\hat "#, count: 900) + "x", String(repeating: "x^", count: 2000) + "x",
    ]) func brokenFormulasShowTheirSource(latex: String) {
        #expect(text(.parsed("before\n\n$$\(latex)$$\n\nafter", pageCount: 0)).contains(latex))
    }

    @Test(arguments: [
        #"\begin{array}{c|c} 1 & 2 \\ \hline 3 & 4 \end{array}"#, #"a = b \tag{1}"#, #"\begin{align*} a &= b \nonumber \\ c &= d \end{align*}"#,
        #"\begin{pmatrix} a & b \\ c & d \end{pmatrix}"#, #"\operatorname*{arg\,max}_\theta \mathcal{L}"#, #"p \coloneqq \mathbbm{1}"#, "50\\% \\text{가격}",
    ]) func commonLatexIsTypeset(latex: String) {
        #expect(MathRenderer.render(Formula(latex: latex, isDisplay: true, source: latex), isDisplay: true, fontSize: 16) != nil)
    }
}

@MainActor @Suite struct Links {
    @Test func pageReferences() {
        #expect(links("See Page 12, p. 3, p.4 and [Page 5].") == ["Page 12→scholarlens-page:12", "p. 3→scholarlens-page:3", "p.4→scholarlens-page:4", "[Page 5]→scholarlens-page:5"])
        #expect(links("pages 4-6 and pp. 7–9") == ["pages 4-6→scholarlens-page:4", "pp. 7–9→scholarlens-page:7"])
        #expect(links("(page 2) **page 3** page\n4") == ["page 2→scholarlens-page:2", "page 3→scholarlens-page:3", "page\u{2028}4→scholarlens-page:4"])
    }

    @Test(arguments: ["page 0", "page 21", "page 999999", "homepage 3", "page 3rd", "`page 3`", "step. 3", "p 3", "webpage. 3", "```\npage 3\n```"])
    func notPageReferences(text: String) { #expect(links(text).isEmpty) }

    @Test func noPagesWithoutADocument() { #expect(links("page 3", pageCount: 0).isEmpty) }

    @Test func onlyWebAndMailAddressesOpen() {
        #expect(links("[a](https://x.org) [b](javascript:alert(1)) [c](file:///etc) [d](scholarlens-page:3) [e](mailto:a@b.co) [f](/x)") == ["a→https://x.org", "e→mailto:a@b.co"])
        #expect(links("https://x.org/a_(b). (www.y.org) me@z.org") == ["https://x.org/a_(b)→https://x.org/a_(b)", "www.y.org→http://www.y.org", "me@z.org→mailto:me@z.org"])
        #expect(links("[Page 3](#page-3)") == ["Page 3→scholarlens-page:3"])
        #expect(links("![chart](https://x.org/a.png)") == ["chart→https://x.org/a.png"])
    }
}

@MainActor @Suite struct StreamedMarkdown {
    /// Shown at every length, an answer only ever grows: no block changes kind and no text disappears.
    @Test(arguments: [
        Sample.rich,
        "Intro\n\n| a | b |\n|---|---|\n| 1 | $x$ |\n| 2 | **y** |\n\nText with `code` and **bold $x$ words** and [a link](https://x.org/abc) end.\n\n---\n\n- one\n- two\n\n1. first\n\n2. second\n",
        "Prices are $5 and $10 today. Then $x^2$ and \\(y\\).\n\n```swift\nlet a = \"```\"\n```\n\\[ a\n= b \\]\nafter",
        "Title\n- item\n- **bold** item\n\t- nested `x`\n> quote $$a$$ more\n\n    indented code\n\nend",
    ]) func neverChangesShape(source: String) {
        let stream = MarkdownStream(pageCount: 15)
        let final = MarkdownDocument.parsed(source, pageCount: 15)
        let finalKinds = kinds(final), finalText = text(final).filter { !$0.isWhitespace }
        var prefix = "", shown = 0
        for character in source {
            prefix.append(character)
            let document = stream.update(prefix, isComplete: false)
            let now = text(document).filter { !$0.isWhitespace }
            #expect(finalKinds.starts(with: kinds(document)), "\(kinds(document)) after \(prefix.suffix(40).debugDescription)")
            #expect(finalText.hasPrefix(now), "\(now.suffix(40)) after \(prefix.suffix(40).debugDescription)")
            #expect(now.count >= shown, "text disappeared after \(prefix.suffix(40).debugDescription)")
            shown = now.count
        }
        let whole = stream.update(source, isComplete: true)
        #expect(kinds(whole) == finalKinds && text(whole) == text(final))
    }

    @Test func finishedBlocksAreKept() {
        let stream = MarkdownStream(pageCount: 0)
        guard case .prose(let first) = stream.update("One.\n\nTwo", isComplete: false).segments[0].content,
              case .prose(let second) = stream.update("One.\n\nTwo and more", isComplete: false).segments[0].content
        else { Issue.record("no prose"); return }
        #expect(first[0] === second[0])
        #expect(stream.finishedCount == 6)
    }

    @Test func anAnswerThatIsReplacedStartsOver() {
        let stream = MarkdownStream(pageCount: 0)
        _ = stream.update("One.\n\nTwo", isComplete: false)
        #expect(text(stream.update("Three.\n\nFour", isComplete: true)) == "Three.\nFour")
    }

    @Test func aFormulaThatNeverEndsIsShownInTheEnd() {
        let stream = MarkdownStream(pageCount: 0)
        #expect(text(stream.update("a $x + 1", isComplete: false)) == "a")
        #expect(text(stream.update("a $x + 1", isComplete: true)) == "a $x + 1")
        #expect(text(stream.update("a $$x " + String(repeating: "word ", count: 700), isComplete: false)).count > 3000)
    }

    /// Fragments thrown together in every order: nothing crashes, and streaming ends exactly where
    /// opening the saved answer does. Cutting it into blocks may differ from one uncut parse only for
    /// nonsense, such as a formula that starts in a heading and ends two lines later.
    @Test func randomTextEndsTheSameAsOnePass() {
        var random = SplitMix(state: 7)
        let fragments = ["\n", "\n\n", "# ", "- ", "1. ", "  ", "    ", "> ", "|", "|---|", "| a | b |", "`", "```", "~~~", "$", "$$", "\\(", "\\)", "\\[", "\\]", "\\", "**", "*", "_", "~~", "[", "](", ")", "]", "!", "a<b>", "x", "word ", "5", "한", "👩‍🔬", "^2", "\\frac{1}{2}", "page 3", "https://a.b", "&amp;", "\r\n", "\t"]
        var differences = 0
        for _ in 0..<1000 {
            let stream = MarkdownStream(pageCount: 5)
            var source = ""
            for _ in 0..<Int.random(in: 1...30, using: &random) {
                source += fragments.randomElement(using: &random)!
                _ = stream.update(source, isComplete: false)
            }
            let streamed = stream.update(source, isComplete: true)
            let bytes = Array(source.utf8)
            let (protected, formulas) = FormulaToken.protect(bytes, range: 0..<bytes.count, scan: MarkdownScan(bytes, isComplete: true))
            let uncut = MarkdownDocument(MarkdownBuilder.build(protected, formulas: formulas, pageCount: 5))
            let saved = MarkdownStream(pageCount: 5).update(source, isComplete: true)
            #expect(kinds(streamed) == kinds(saved) && text(streamed) == text(saved), "\(source.debugDescription)")
            if kinds(streamed) != kinds(uncut) || text(streamed) != text(uncut) { differences += 1 }
        }
        #expect(differences <= 5)
    }
}

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
