import Foundation
@testable import ScholarCore
import Testing
@testable import ScholarUI

struct PassageFinderTests {
    /// Marks what is between ‹ and ›.
    private func snippet(_ marked: String) -> SearchSnippet {
        var text = "", ranges: [(Int, Int)] = [], start = 0
        for character in marked {
            switch character {
            case "‹": start = text.count
            case "›": ranges.append((start, text.count))
            default: text.append(character)
            }
        }
        return SearchSnippet(text: text, matches: ranges.map { text.index(text.startIndex, offsetBy: $0.0)..<text.index(text.startIndex, offsetBy: $0.1) })
    }

    private func found(_ marked: String, in text: String) -> [String] {
        PassageFinder.matches(of: snippet(marked), on: 3, in: text).map {
            #expect($0.page == 3)
            return (text as NSString).substring(with: $0.range)
        }
    }

    @Test func theRightOneOfSeveralIsFound() {
        let text = "The cell divides. A cell wall is stiff. The cell dies."
        let match = PassageFinder.matches(of: snippet("…wall is stiff. The ‹cell› dies."), on: 1, in: text)
        #expect(match.map(\.range) == [(text as NSString).range(of: "cell", options: .backwards)])
        #expect(found("…The ‹cell› divides. A ‹cell› wall…", in: text) == ["cell", "cell"])
    }

    @Test func layoutDoesNotMatter() {
        #expect(found("a ‹neural network› learns", in: "a neu-\nral\n  net\u{AD}work learns") == ["neu-\nral\n  net\u{AD}work"])
        #expect(found("very ‹efficient› code", in: "very e\u{FB03}cient code") == ["e\u{FB03}cient"])
        #expect(found("the ‹Café› is", in: "🙂 the Cafe\u{301} is").first?.hasPrefix("Cafe") == true)
        #expect(found("이 ‹논문›은", in: "🙂 이\n논문은 좋다") == ["논문"])
    }

    @Test func contextThatIsElsewhereIsLeftOut() {
        #expect(found("[Slide 3] Title words [Notes] say the ‹answer› here", in: "Title words\u{0}say the answer here").last == "answer")
        #expect(found("nothing alike ‹answer› at all", in: "An answer.") == ["answer"])
    }

    @Test func whatIsNotThereIsNotMarked() {
        #expect(found("the ‹missing› word", in: "Something else") == [])
        #expect(found("the ‹missing› word", in: "") == [])
        #expect(found("no marks", in: "no marks") == [])
        #expect(found("the ‹—› dash", in: "the dash") == [])
    }
}
