import Foundation
import Testing
@testable import ScholarCore

/// Behaviour that differs from the web app on purpose, and edge cases. The rest is in WebParityTests.
struct ContextBuilderTests {
    private func document(_ pages: String...) -> DocumentText {
        DocumentText(pages: pages.enumerated().map { .init(number: $0.offset + 1, text: $0.element) })
    }

    // MARK: Spoiler Guard

    @Test func textWithoutSpacesIsSplitIntoChunks() {
        let text = DocumentText(pages: [.init(number: 1, text: String(repeating: "注意力機制", count: 2000))])
        let chunks = ContextBuilder.chunks(text, pages: [1])
        #expect(chunks.count > 5 && chunks.allSatisfy { $0.count <= 1600 && !$0.contains(" ") })
        #expect(ContextBuilder.scopeOutline(text, pages: [1]).count == 403)
        #expect(ContextBuilder.chunks(DocumentText(pages: [.init(number: 1, text: "two words 注意力 end")]), pages: [1]) == ["two words 注意力 end"])
    }

    @Test func aPaperWithNothingReadYetIsNotCalledUnreadable() {
        let cover = DocumentSearch.Source(id: "a", name: "Cover.pdf", text: .init(pages: [.init(number: 1, text: ""), .init(number: 2, text: "Later text")]), lastReadPage: 1)
        let other = DocumentSearch.Source(id: "b", name: "Other.pdf", text: .init(pages: [.init(number: 1, text: "Words")]))
        let alone = ContextBuilder.projectContext([cover], query: "q", spoilerGuard: true)
        #expect(alone.text.isEmpty && alone.unreadable.isEmpty && alone.unread == ["Cover.pdf"])
        let both = ContextBuilder.projectContext([cover, other], query: "q", spoilerGuard: true)
        #expect(both.text.contains("Cover.pdf") && !both.text.contains("Later text"))
    }

    @Test func theTextAfterASelectionIsNeverIncluded() {
        let text = document("Page one.", "Before the ﬁrst claim, trans- former models work. SECRET", "SECRET")
        for selection in ["first claim", "ﬁrst  claim", "first\nclaim,", "trans-\nformer models", "transformer models work", "claim,\u{A0}trans\u{AD}- former"] {
            let context = ContextBuilder.precedingText(text, selection: selection, page: 2)
            #expect(!context.contains("SECRET"), "\(selection)")
            #expect(context.contains("Before the"), "\(selection)")
        }
    }

    @Test func aSelectionThatCannotBeFoundHidesItsPage() {
        let text = document("Page one.", "Something else. SECRET", "SECRET")
        #expect(ContextBuilder.precedingText(text, selection: "not on this page", page: 2) == "[Page 1]\nPage one.")
        #expect(ContextBuilder.spoilerSafeContext(document("SECRET"), selection: "missing", page: 1) == "Selected text: \"missing\"")
    }

    @Test func markdownSelectionsAreFoundAsShown() {
        let shown = MarkdownText.visibleText("Intro. The **Transformer** relies on [self-attention](https://a.b \"T\") and `code` *only*. SECRET")
        let context = ContextBuilder.precedingText(document(shown), selection: "Transformer relies on self-attention and code only.", page: 1)
        #expect(context == "[Page 1]\nIntro. The Transformer relies on self-attention and code only.")
    }

    @Test func theSelectedOccurrenceOfRepeatedWordsIsUsed() {
        let page = "The model is small. Then the model grows by layers. Finally the model stops. SECRET"
        let text = document(page)
        func context(_ before: String?) -> String { ContextBuilder.precedingText(text, selection: "model", page: 1, before: before) }
        #expect(context(nil) == "[Page 1]\nThe model")
        #expect(context("The ") == "[Page 1]\nThe model")
        #expect(context("small.\nThen the ") == "[Page 1]\nThe model is small. Then the model")
        #expect(context("The model is small. Then the model grows by\nlayers. Finally the ").hasSuffix("Finally the model"))
        #expect(context("text from somewhere else entirely") == "[Page 1]\nThe model")
        #expect(context("") == "[Page 1]\nThe model")
        #expect(ContextBuilder.precedingText(document("a = b, then c = d. SECRET"), selection: "=", page: 1, before: "a = b, then c ") == "[Page 1]\na = b, then c =")
    }

    @Test func labelsAndCutsAtTheLimit() {
        let short = document(String(repeating: "x ", count: 1994) + "end")
        #expect(ContextBuilder.precedingText(short, selection: "end", page: 1).utf16.count == 4000)
        let long = document("first " + String(repeating: "y ", count: 3000), "The end")
        let context = ContextBuilder.precedingText(long, selection: "end", page: 2)
        #expect(context.hasPrefix("...") && context.utf16.count == 4003)
        #expect(ContextBuilder.precedingText(document(String(repeating: "y ", count: 50), "z end"), selection: "end", page: 2, limit: 60) == "[Page 2]\nz end")
    }

    @Test func aSelectionAcrossPagesStopsAtThePageEnd() {
        let text = document("Early. The final sentence of this page", "continues here SECRET")
        let context = ContextBuilder.precedingText(text, selection: "final sentence of this page continues here", page: 1)
        #expect(context == "[Page 1]\nEarly. The final sentence of this page")
    }

    @Test func symbolsAndOddArguments() {
        let text = document("a § b SECRET")
        #expect(ContextBuilder.precedingText(text, selection: "§", page: 1) == "[Page 1]\na §")
        #expect(ContextBuilder.precedingText(text, selection: "¶", page: 1) == "")
        #expect(ContextBuilder.precedingText(text, selection: " \n", page: 1) == "")
        #expect(ContextBuilder.precedingText(text, selection: "a", page: 0) == "")
        #expect(ContextBuilder.precedingText(text, selection: "a", page: 9) == "[Page 1]\na § b SECRET")
        #expect(ContextBuilder.precedingText(DocumentText(pages: []), selection: "a", page: 1) == "")
    }

    // MARK: Retrieval

    @Test func longArticlesAreSearchedInsteadOfDropped() {
        let filler = Array(repeating: "Filler words about nothing much.", count: 1200).joined(separator: " ")
        let text = document("Opening line. " + filler + " The zebra result is here. " + filler)
        let context = ContextBuilder.relevantPages(text, query: "What is the zebra result?").text
        #expect(context.hasPrefix("[Page 1]\nOpening line."))
        #expect(context.contains("The zebra result is here."))
        #expect(context.contains("\n...\n"))
        #expect(context.utf16.count <= 8000)
    }

    /// The web app sent the first page alone when the best one did not fit beside it.
    @Test(arguments: [(3000, 3000), (3000, 6500), (6000, 3500), (7900, 7900), (9000, 9000)])
    func theBestPageIsNeverLeftOut(first: Int, best: Int) {
        func words(_ word: String, _ units: Int) -> String { String(repeating: word + " ", count: units / (word.count + 1)) }
        // The first page mentions the word more often than the page that explains it.
        let text = document("Title. " + words("zebra", 60) + words("intro", first - 67), "Nothing.", words("filler", best / 2) + "zebra stripes explained. " + words("filler", best / 2 - 30))
        let retrieved = ContextBuilder.relevantPages(text, query: "zebra stripes explained")
        #expect(retrieved.text.contains("zebra stripes explained."))
        #expect(retrieved.text.hasPrefix("[Page 1]\nTitle."))
        #expect(retrieved.text.utf16.count <= 8000)
        #expect(retrieved.text.contains(text.pages[0].text) == (first == 3000), "the first page is whole when there is room")
        let later = ContextBuilder.relevantPages(text, query: "intro", excluding: retrieved.passages)
        #expect(later.passages.isDisjoint(with: retrieved.passages))
    }

    @Test func questionsInOtherScriptsFindTheirPages() {
        let text = document("Intro.", "Nothing.", "어텐션은 문장을 번역한다.", "注意力机制很重要。", "Le café est là.")
        #expect(ContextBuilder.relevantPages(text, query: "어텐션 설명").text.contains("[Page 3]"))
        #expect(ContextBuilder.relevantPages(text, query: "注意力").text.contains("[Page 4]"))
        #expect(ContextBuilder.relevantPages(text, query: "CAFÉ?").text.contains("[Page 5]"))
        #expect(ContextBuilder.relevantPages(text, query: "어텐션을 요약해 줘").text.contains("[Page 3]"))
        #expect(ContextBuilder.relevantPages(text, query: "什么是注意力机制").text.contains("[Page 4]"))
        #expect(DocumentSearch.search("어텐션", in: [.init(id: "a", name: "A", text: text)]).map(\.page) == [3])
    }

    @Test func sectionsWithoutTextFallBackToTheDocument() {
        let section = DocumentSection(title: "References", startPage: 8, endPage: 9, level: 0)
        #expect(ContextBuilder.documentContext(document("Attention."), sections: [section], query: "attention").text == "[Page 1]\nAttention.")
    }

    @Test func longSectionsAreCutAtTheBudget() {
        let section = DocumentSection(title: "All", startPage: 1, endPage: 1, level: 0)
        let context = ContextBuilder.documentContext(document(String(repeating: "x", count: 20_000)), sections: [section], query: "").text
        #expect(context.hasSuffix("x\n\n[Section text truncated...]"))
        #expect(context.count == 10_000 + "\n\n[Section text truncated...]".count)
    }

    @Test func aBlankFirstPageDoesNotHideTheRest() {
        let retrieved = ContextBuilder.relevantPages(document("", "Real text."), query: "zebra")
        #expect(retrieved == .init(text: "[Page 2]\nReal text.", passages: [0, 1], isComplete: true))
    }

    @Test func laterQuestionsAddOnlyNewPages() {
        let text = document("Intro.", "About zebras.", "About lions.", "About zebras and lions.")
        let first = ContextBuilder.documentContext(text, query: "zebras")
        #expect(first.passages == [0, 1, 3] && !first.isComplete)
        let second = ContextBuilder.documentContext(text, query: "lions", excluding: first.passages)
        #expect(second == .init(text: "[Page 3]\nAbout lions.", passages: [2], isComplete: true))
        #expect(ContextBuilder.documentContext(text, query: "zebras", excluding: first.passages).text == "")
        #expect(ContextBuilder.documentContext(text, query: "what is this", excluding: first.passages).text == "")
        #expect(ContextBuilder.documentContext(text, query: "what is this").isComplete)
    }

    // MARK: Projects

    private func source(_ name: String, _ text: DocumentText, page: Int? = nil) -> DocumentSearch.Source { .init(id: name, name: name, text: text, lastReadPage: page) }

    @Test func spoilerGuardStopsAtTheLastReadPage() {
        let filler = String(repeating: "zebra words ", count: 2000)
        let sources = [source("A", document(filler, "zebra SECRET")), source("B", document("Seen.", "zebra SECRET"), page: 1), source("C", document("Whole.", "Ending."))]
        var read = sources
        read[0].lastReadPage = 1
        let guarded = ContextBuilder.projectContext(read, query: "secret zebra", spoilerGuard: true)
        #expect(!guarded.text.contains("SECRET"))
        #expect(guarded.text.contains("Seen.") && guarded.text.contains("Ending."))
        #expect(guarded.unreadable.isEmpty)
        #expect(ContextBuilder.projectContext(read, query: "secret zebra").text.components(separatedBy: "SECRET").count == 3)
    }

    @Test func pagesOfProjectDocumentsAreNumbered() {
        let context = ContextBuilder.projectContext([source("A.pdf", document("", "Two.", "Three.")), source("Notes.md", document("Hello."))], query: "x").text
        #expect(context == "Full text from project documents:\n\n--- A.pdf ---\n[Page 2]\nTwo.\n\n[Page 3]\nThree.\n\n--- Notes.md ---\nHello.")
    }

    @Test func shortDocumentsLeaveTheirSpaceToLongOnes() {
        func lengths(_ lengths: Int...) -> [Int] {
            let sources = lengths.enumerated().map { source("\($0.offset)", document(String(repeating: "x", count: $0.element))) }
            let text = ContextBuilder.projectContext(sources, query: "", limit: 900).text
            return text.components(separatedBy: "---\n").dropFirst().map { $0.prefix { $0 == "x" }.count }
        }
        #expect(lengths(100, 2000) == [100, 800])
        #expect(lengths(2000, 100, 500, 40) == [380, 100, 380, 40])
        #expect(lengths(2000, 2000, 2000) == [300, 300, 300])
        #expect(lengths(400, 500) == [400, 500])
        #expect(lengths(900) == [900])
    }

    @Test func documentsWithoutTextAreNamed() {
        let context = ContextBuilder.projectContext([source("Scan.pdf", document("", " ")), source("Notes", document("Hello."))], query: "x")
        #expect(context.unreadable == ["Scan.pdf"])
        #expect(context.text == "Full text from project documents:\n\n--- Notes ---\nHello.\n\nThese documents have no readable text: Scan.pdf")
    }

    @Test func crossReferenceQuotesOtherDocumentsOnly() {
        let text = document("We use BN here. SECRET")
        func context(_ others: [DocumentSearch.Source]) -> String { ContextBuilder.crossReferenceContext(text, name: "This.pdf", selection: "BN", page: 1, others: others) }
        let start = "The reader is reading \"This.pdf\". When you mention a page of another document, name that document beside it.\n\nSelected text: \"BN\"\n\n[Page 1]\nWe use BN\n\n"
        #expect(context([source("Other", document("Nothing.", "BN is batch normalisation."))]) == start + "Excerpts from the other documents in this folder:\n\n[Source 1: Other, Page 2]\nBN is batch normalisation.")
        #expect(context([source("Other", document("Nothing."))]) == start + "The other documents in this folder do not mention this passage.")
        #expect(context([]) == start + "There are no other documents in this folder.")
        #expect(context([source("Scan", document(""))]).hasSuffix("no readable text: Scan"))
    }

    // MARK: Tutor

    @Test(arguments: [(800, [800]), (801, [800, 101]), (1600, [800, 800, 200])])
    func chunkSizes(words: Int, expected: [Int]) {
        let chunks = ContextBuilder.chunks(document(Array(repeating: "w", count: words).joined(separator: " ")), pages: [1])
        #expect(chunks.map { $0.split(separator: " ").count } == expected)
    }

    @Test func emptyDocumentsGiveEmptyResults() {
        let empty = DocumentText(pages: [])
        #expect(ContextBuilder.chunks(empty, pages: [1]) == [])
        #expect(ContextBuilder.scopeOutline(empty, pages: [1]) == "")
        #expect(ContextBuilder.relevantPages(empty, query: "attention").text == "")
        #expect(ContextBuilder.projectContext([], query: "attention") == .init(text: "", unreadable: []))
    }

    @Test func overlapLargerThanTheChunkStillEnds() {
        #expect(ContextBuilder.chunks(document("a b c"), pages: [1], size: 2, overlap: 5) == ["a b", "b c"])
    }
}

struct PageScopeTests {
    private let text = DocumentText(pages: (1...10).map { .init(number: $0, text: "Page") })

    @Test(arguments: [
        ("Pages 5-10", [5...10]), ("pages 5 to 10", [5...10]), ("Slides 2–4", [2...4]), ("PAGE 3", [3...3]), ("read page 3 please", [3...3]),
        ("Pages 4-2", [2...4]), ("Pages 8-99", [8...10]), ("Pages 0-3", [1...3]), ("3-5", [3...5]), ("p. 7", [7...7]), ("pp. 2–4", [2...4]), ("6", [6...6]),
        ("Page 3, 5", [3...3, 5...5]), ("pages 1-2, 4 and 6-7", [1...2, 4...4, 6...7]), ("page 1 & page 9", [1...1, 9...9]),
        ("Pages 2-99999999999999999999", [2...10]), (" ", [1...10]),
    ])
    func accepts(scope: String, expected: [ClosedRange<Int>]) throws {
        var pages = IndexSet()
        for range in expected { pages.insert(integersIn: range) }
        #expect(try PageScope.pages(for: scope, in: text) == pages)
        #expect(try PageScope.pages(for: PageScope.description(of: pages), in: text) == pages)
    }

    @Test(arguments: ["the introduction", "chapter 3", "page three", "pages 3 of 9 in part 2", "3x", "-", "map 3"])
    func refusesWhatItCannotRead(scope: String) {
        #expect(throws: PageScope.Problem.unreadable) { try PageScope.pages(for: scope, in: text) }
    }

    @Test func refusesPagesOutsideTheDocument() {
        for scope in ["Pages 50-60", "Page 0", "Page 99999999999999999999"] {
            #expect(throws: PageScope.Problem.outside(last: 10)) { try PageScope.pages(for: scope, in: text) }
        }
        #expect(throws: PageScope.Problem.outside(last: 0)) { try PageScope.pages(for: "", in: DocumentText(pages: [])) }
    }

    @Test func distantSectionsLeaveOutThePagesBetween() throws {
        let sections = [DocumentSection(title: "B", startPage: 6, endPage: 99, level: 0), DocumentSection(title: "A", startPage: 2, endPage: 3, level: 0)]
        let pages = try PageScope.pages(for: sections, in: text)
        #expect(PageScope.description(of: pages) == "Pages 2-3, 6-10")
    }
}

struct UTF16TextTests {
    @Test func halfAnEmojiIsNeverKept() {
        let text = UTF16Text("a😀b")
        #expect(text.count == 4)
        #expect(text.slice(0, 2).string == "a")
        #expect(text.slice(2, 4).string == "b")
        #expect(text.slice(2, 2).string == "")
        #expect(text.slice(1, 3).string == "😀")
        #expect(text.slice(-5, 99).string == "a😀b")
    }

    @Test func searchComparesCodeUnits() {
        #expect(UTF16Text("a\r\n\r\nb\n\nc").firstIndex(of: "\n\n") == 6)
        #expect(UTF16Text("xaxa").lastIndex(of: "xa") == 2)
        #expect(UTF16Text("x").firstIndex(of: "xyz") == nil)
        #expect(UTF16Text("\u{FEFF} a \u{3000}").trimmed().string == "a")
    }
}
