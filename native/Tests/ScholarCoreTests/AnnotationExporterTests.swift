import Foundation
import Testing
@testable import ScholarCore

@Suite struct AnnotationExporterTests {
    let document = Document(name: "On *Attention*.pdf", kind: .pdf)

    private func mark(_ text: String, page: Int = 1, x: Double = 10, y: Double) -> Annotation {
        Annotation(kind: .highlight, page: page, text: text, rects: [PercentRect(x: x, y: y, width: 30, height: 2)])
    }

    @Test func writesEveryKind() {
        let list = [
            Annotation(kind: .textBox, page: 2, frame: PercentRect(x: 5, y: 50, width: 0, height: 0), note: "- check\n2. sums"),
            Annotation(kind: .assistant(.explain), page: 2, text: "a_b", rects: [PercentRect(x: 1, y: 60, width: 1, height: 1)], prompt: "simply", messages: [
                ChatMessage(role: .user, content: "Hidden", isHidden: true), ChatMessage(role: .user, content: "Why?"), ChatMessage(role: .assistant, content: "Because **so**.\n```swift\nlet x"),
            ]),
            Annotation(kind: .comment, page: 1, text: "line one\nline *two*", rects: [PercentRect(x: 1, y: 1, width: 1, height: 1)], note: "mine"),
            mark("green", page: 1, y: 30),
        ]
        #expect(AnnotationExporter.markdown(for: document, annotations: list) == #"""
        # On \*Attention\*.pdf

        ## Page 1

        **Comment**

        > line one
        > line \*two\*

        mine

        **Highlight (yellow)**

        > green

        ## Page 2

        **Note**

        \- check  
        2\. sums

        **Explanation**

        > a\_b

        **Question:** simply

        **You:**

        Why?

        **Assistant:**

        Because **so**.
        ```swift
        let x
        ```

        """#)
    }

    @Test func positionOrdersAPageWithoutText() {
        let list = [mark("c", y: 40), mark("b", x: 60, y: 10.2), mark("a", x: 10, y: 10), mark("z", page: 10, y: 1), mark("y", page: 2, y: 1)]
        #expect(AnnotationExporter.inReadingOrder(list).map(\.text) == ["a", "b", "c", "y", "z"])
    }

    @Test func theTextOrdersColumns() {
        let text = DocumentText(pages: [.init(number: 1, text: "left top\nleft  bottom right top right bottom")])
        let list = [mark("right top", x: 55, y: 10), mark("left bottom", y: 80), mark("left\ntop", y: 11), mark("right bottom", x: 55, y: 82)]
        #expect(AnnotationExporter.inReadingOrder(list, text: text).map(\.text) == ["left\ntop", "left bottom", "right top", "right bottom"])
    }

    @Test func repeatedWordsAreOrderedByWhatStandsBefore() {
        let text = DocumentText(pages: [.init(number: 1, text: "model one, then two, then model three")])
        var late = mark("model", x: 5, y: 10)
        late.before = "one, then two, then "
        let list = [late, mark("two", x: 60, y: 10)]
        #expect(AnnotationExporter.inReadingOrder(list, text: text).map(\.text) == ["two", "model"])
    }

    @Test func nothingToExportIsStillAValidFile() {
        #expect(AnnotationExporter.markdown(for: document, annotations: []).hasSuffix("No annotations.\n"))
    }

    @Test func olderAnnotationsDecodeWithoutAContinuation() throws {
        let data = try JSONEncoder().encode(mark("a", y: 1))
        #expect(!String(decoding: data, as: UTF8.self).contains("continuation"))
        #expect(try JSONDecoder().decode(Annotation.self, from: data).continuation == nil)
    }
}
