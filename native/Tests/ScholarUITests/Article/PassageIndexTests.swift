import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

struct PassageIndexTests {
    @Test func spacesDoNotMatter() async {
        let text = "One two\n\nthree  four\u{A0}five"
        let index = PassageIndex(text)
        let range = await index.locate("two three\nfour five", before: nil)
        #expect(range == 4..<(text as NSString).length)
        #expect(await index.locate("two Three", before: nil) == nil)
        #expect(await index.locate("  ", before: nil) == nil)
        #expect(await PassageIndex("").locate("a", before: nil) == nil)
    }

    @Test func beforeChoosesAmongRepeats() async {
        let index = PassageIndex("a cat sat. the cat ran. my cat hid.")
        #expect(await index.locate("cat", before: "sat. the ") == 15..<18)
        #expect(await index.locate("cat", before: "my ") == 27..<30)
        // Without it, and in older data, the first one.
        #expect(await index.locate("cat", before: nil) == 2..<5)
        #expect(await index.locate("cat", before: "nothing like it") == 2..<5)
    }

    /// Every selection has to lead back to itself, however alike its surroundings are.
    @Test func selectionsFindTheirWayBack() async throws {
        let text = String(repeating: "Refrain, sung once more by all. ", count: 60) + "End 👩‍🚀. " + String(repeating: "Refrain, sung once more by all. ", count: 5)
        let index = PassageIndex(text)
        let whole = text as NSString
        var from = 0
        while true {
            let next = whole.range(of: "sung", range: NSRange(location: from, length: whole.length - from))
            if next.location == NSNotFound { break }
            let stored = try #require(await index.selection(next.location..<NSMaxRange(next)))
            #expect(await index.locate(stored.selection.text, before: stored.selection.before) == next.location..<NSMaxRange(next))
            from = NSMaxRange(next)
        }
        #expect(from > 1900)
    }

    @Test func selectionsAreTrimmedAndKeepWholeCharacters() async throws {
        let text = String(repeating: "👋", count: 80) + "\n\n  word \n"
        let index = PassageIndex(text)
        let stored = try #require(await index.selection(160..<(text as NSString).length))
        #expect(stored.selection.text == "word" && stored.range == 164..<168)
        #expect(stored.selection.before?.contains("\u{FFFD}") == false)
        #expect(await index.selection(160..<163) == nil)
        #expect(await index.selection(9999..<10000) == nil)
    }

    @Test func passagesFromTheWebAppAreFoundDespiteMarkup() async {
        // The web app drew snake_case as italics and lists with other marks.
        let index = PassageIndex("Set `learning_rate` to 3e-4; then train.")
        #expect(await index.locate("Set learningrate to 3e-4", before: nil) == 0..<27)
    }

    @Test func assistantFindsTheSamePlace() async throws {
        let html = "<p>The model is good.</p><p>Later the model is <b>bad</b>.</p><p>Secret ending.</p>"
        let extracted = HTMLText.visibleText(html)
        let index = PassageIndex(extracted)
        let second = (extracted as NSString).range(of: "model", options: .backwards)
        let stored = try #require(await index.selection(second.location..<NSMaxRange(second)))
        let context = ContextBuilder.spoilerSafeContext(DocumentText(pages: [.init(number: 1, text: extracted)]), selection: stored.selection.text, page: 1, before: stored.selection.before)
        #expect(context.contains("Later the") && !context.contains("Secret") && !context.contains("bad"))
    }
}
