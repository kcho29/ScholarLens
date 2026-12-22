import Foundation
import Testing
@testable import ScholarCore

/// Behaviour that differs from the web app on purpose, and edge cases. The rest is in WebParityTests.
struct ContextBuilderTests {
    private func document(_ pages: String...) -> DocumentText {
        DocumentText(pages: pages.enumerated().map { .init(number: $0.offset + 1, text: $0.element) })
    }

    // MARK: Spoiler Guard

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

    @Test func renderedMarkdownIsFoundInItsSource() {
        let text = document("Intro. The **Transformer** relies on [self-attention](https://a.b/c_(d) \"T\") and `code` *only*. Later the Transformer relies on self-attention and code. SECRET")
        let context = ContextBuilder.precedingText(text, selection: "Transformer relies on self-attention and code only.", page: 1)
        #expect(context.hasSuffix("`code` *only"))
        // The plain sentence further on also matches, but the first occurrence wins.
        #expect(ContextBuilder.precedingText(text, selection: "relies on self-attention and code", page: 1).hasSuffix("and `code"))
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
        let context = ContextBuilder.relevantPages(text, query: "What is the zebra result?")
        #expect(context.hasPrefix("[Page 1]\nOpening line."))
        #expect(context.contains("The zebra result is here."))
        #expect(context.contains("\n...\n"))
        #expect(context.utf16.count <= 8000)
    }

    @Test func questionsInOtherScriptsFindTheirPages() {
        let text = document("Intro.", "Nothing.", "어텐션은 문장을 번역한다.", "注意力机制很重要。", "Le café est là.")
        #expect(ContextBuilder.relevantPages(text, query: "어텐션 설명").contains("[Page 3]"))
        #expect(ContextBuilder.relevantPages(text, query: "注意力").contains("[Page 4]"))
        #expect(ContextBuilder.relevantPages(text, query: "CAFÉ?").contains("[Page 5]"))
        #expect(DocumentSearch.search("어텐션", in: [.init(id: "a", name: "A", text: text)]).map(\.page) == [3])
    }

    @Test func sectionsWithoutTextFallBackToTheDocument() {
        let section = DocumentSection(title: "References", startPage: 8, endPage: 9, level: 0)
        #expect(ContextBuilder.documentContext(document("Attention."), sections: [section], query: "attention") == "[Page 1]\nAttention.")
    }

    @Test func longSectionsAreCutAtTheBudget() {
        let section = DocumentSection(title: "All", startPage: 1, endPage: 1, level: 0)
        let context = ContextBuilder.documentContext(document(String(repeating: "x", count: 20_000)), sections: [section], query: "")
        #expect(context.hasSuffix("x\n\n[Section text truncated...]"))
        #expect(context.count == 10_000 + "\n\n[Section text truncated...]".count)
    }

    // MARK: Tutor

    @Test(arguments: [
        ("Pages 4-2", 2...4), ("Pages 8-99", 8...10), ("Pages 0-3", 1...3), ("3-5", 3...5), ("p. 7", 7...7), ("pp. 2–4", 2...4), ("6", 6...6),
        ("Pages 50-60", 1...10), ("Page 0", 1...10), ("Page 99999999999999999999", 1...10), ("Pages 2-99999999999999999999", 2...10),
        ("chapter 3", 1...10), ("", 1...10),
    ])
    func scopesStayInsideTheDocument(scope: String, expected: ClosedRange<Int>) {
        let text = DocumentText(pages: (1...10).map { .init(number: $0, text: "Page") })
        #expect(ContextBuilder.pageRange(for: scope, in: text) == expected)
    }

    @Test func emptyDocumentsGiveEmptyResults() {
        let empty = DocumentText(pages: [])
        #expect(ContextBuilder.pageRange(for: "Pages 1-3", in: empty) == 1...1)
        #expect(ContextBuilder.chunks(empty, pages: 1...1) == [])
        #expect(ContextBuilder.scopeOutline(empty, pages: 1...1) == "")
        #expect(ContextBuilder.relevantPages(empty, query: "attention") == "")
        #expect(ContextBuilder.projectContext([], query: "attention") == "")
        #expect(ContextBuilder.scope(for: []) == nil)
    }

    @Test func selectedSectionsBecomeAScope() {
        let sections = [DocumentSection(title: "B", startPage: 6, endPage: 9, level: 0), DocumentSection(title: "A", startPage: 2, endPage: 3, level: 0)]
        #expect(ContextBuilder.scope(for: sections) == "Pages 2-9")
    }

    @Test func overlapLargerThanTheChunkStillEnds() {
        #expect(ContextBuilder.chunks(document("a b c"), pages: 1...1, size: 2, overlap: 5) == ["a b", "b c"])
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
