import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@Suite struct AnnotationNotebookTests {
    @Test func sortsByPageAndStaysStableWithinEachPage() {
        let stored = [
            Annotation(id: "p55", kind: .highlight, page: 55, text: "late"),
            Annotation(id: "p1-a", kind: .highlight, page: 1, text: "first on one"),
            Annotation(id: "p3-a", kind: .comment, page: 3, text: "first on three", note: "remark a"),
            Annotation(id: "p1-b", kind: .comment, page: 1, text: "second on one", note: "remark b"),
            Annotation(id: "p2-a", kind: .textBox, page: 2, note: "margin"),
            Annotation(id: "p3-b", kind: .highlight, page: 3, text: "second on three"),
            Annotation(id: "p1-c", kind: .assistant(.define), page: 1, text: "third on one"),
        ]

        let notebook = AnnotationNotebook(annotations: stored, isPaged: true)
        #expect(notebook.groups.map(\.page) == [1, 2, 3, 55])
        #expect(notebook.groups[0].annotations.map(\.id) == ["p1-a", "p1-b", "p1-c"])
        #expect(notebook.groups[1].annotations.map(\.id) == ["p2-a"])
        #expect(notebook.groups[2].annotations.map(\.id) == ["p3-a", "p3-b"])
        #expect(notebook.groups[3].annotations.map(\.id) == ["p55"])
        #expect(notebook.containsPage(3) && !notebook.containsPage(4))

        #expect(notebook.rows.map(\.id) == [
            .page(1), .annotation("p1-a"), .annotation("p1-b"), .annotation("p1-c"),
            .page(2), .annotation("p2-a"),
            .page(3), .annotation("p3-a"), .annotation("p3-b"),
            .page(55), .annotation("p55"),
        ])
    }

    @Test func nonpagedTextKeepsStorageOrderWithoutPageHeaders() {
        let items = [
            Annotation(id: "a", kind: .highlight, page: 1, text: "opening"),
            Annotation(id: "b", kind: .comment, page: 1, text: "middle", note: "thought"),
        ]
        for kind in [DocumentKind.web, .markdown, .html, .text] {
            #expect(!AnnotationNotebook.isPaged(kind: kind, annotations: items))
        }
        #expect(AnnotationNotebook.isPaged(kind: .pdf, annotations: items))
        #expect(AnnotationNotebook.isPaged(kind: .markdown, annotations: items + [Annotation(id: "c", kind: .highlight, page: 2, text: "imported")]))

        let flat = AnnotationNotebook(annotations: items, isPaged: false)
        #expect(flat.groups.count == 1 && flat.groups.first?.page == nil)
        #expect(flat.rows.map(\.id) == [.annotation("a"), .annotation("b")])
        #expect(AnnotationNotebook(annotations: [], isPaged: false).groups.isEmpty)
    }

    @Test func readerCommentLeadsBeforeQuotedExcerpt() {
        let commented = Annotation(
            id: "c", kind: .comment, page: 3, text: "  An attention function maps a query  ",
            color: .blue, note: "  Compare with memory networks. \n"
        )
        let entry = AnnotationEntry(annotation: commented, replyState: nil, isPaged: true)
        #expect(entry.comment == "Compare with memory networks.")
        #expect(entry.passage == "An attention function maps a query")
        #expect(entry.kindTitle == "Note")
        #expect(entry.pageSpan == nil)
        #expect(entry.accessibilitySummary == "Compare with memory networks., An attention function maps a query, Note, page 3")

        let asked = Annotation(
            id: "e", kind: .assistant(.explain), page: 4, text: "dot products grow large",
            prompt: "  Why divide by sqrt(d_k)?  ",
            messages: [ChatMessage(role: .user, content: "Q"), ChatMessage(role: .assistant, content: "A")]
        )
        let threadEntry = AnnotationEntry(annotation: asked, replyState: .finished, isPaged: true)
        #expect(threadEntry.comment == "Why divide by sqrt(d_k)?")
        #expect(threadEntry.status == "2 messages")
        #expect(threadEntry.accessibilitySummary == "Why divide by sqrt(d_k)?, dot products grow large, Explain, 2 messages, page 4")

        let unpaged = AnnotationEntry(annotation: commented, replyState: nil, isPaged: false)
        #expect(!unpaged.accessibilitySummary.contains("page 3"))
    }

    @Test func liveThreadStatusesAndMultiPageSpans() {
        let spanning = Annotation(
            id: "s", kind: .highlight, page: 3, text: "across a break",
            continuation: [PageRects(page: 4, rects: [PercentRect(x: 10, y: 10, width: 20, height: 2)])],
            color: .green
        )
        let spanEntry = AnnotationEntry(annotation: spanning, replyState: nil, isPaged: true)
        #expect(spanEntry.kindTitle == "Green highlight")
        #expect(spanEntry.pageSpan == "pp. 3–4")
        #expect(MarginaliaPane.pageTitle(for: spanning) == "Pages 3–4")
        #expect(MarginaliaPane.pageTitle(for: Annotation(kind: .highlight, page: 3)) == "Page 3")
        #expect(AnnotationEntry(annotation: spanning, replyState: nil, isPaged: false).pageSpan == nil)

        let unanswered = Annotation(
            id: "t", kind: .assistant(.define), page: 2, text: "softmax",
            messages: [ChatMessage(role: .user, content: "Define softmax")]
        )
        #expect(AnnotationEntry(annotation: unanswered, replyState: .waiting, isPaged: true).status == "Answering…")
        #expect(AnnotationEntry(annotation: unanswered, replyState: .streaming, isPaged: true).status == "Answering…")
        #expect(AnnotationEntry(annotation: unanswered, replyState: .failed("offline"), isPaged: true).status == "Not answered")
        #expect(AnnotationEntry(annotation: unanswered, replyState: .idle, isPaged: true).status == "Not answered")

        var answered = unanswered
        answered.messages.append(ChatMessage(role: .assistant, content: "Normalized exponentials.", isHidden: true))
        answered.messages.append(ChatMessage(role: .assistant, content: "A probability distribution."))
        #expect(AnnotationEntry(annotation: answered, replyState: .finished, isPaged: true).status == "2 messages")
    }

    @Test func scrollRestorationFindsEntryOrNearestRemainingPage() {
        let notebook = AnnotationNotebook(annotations: [
            Annotation(id: "a", kind: .highlight, page: 2, text: "two"),
            Annotation(id: "b", kind: .highlight, page: 8, text: "eight"),
        ], isPaged: true)

        #expect(notebook.restorationTarget(id: "b", page: 8) == .annotation("b"))
        #expect(notebook.restorationTarget(id: "deleted", page: 8) == .page(8))
        #expect(notebook.restorationTarget(id: "deleted", page: 7) == .page(8))
        #expect(notebook.restorationTarget(id: "deleted", page: 3) == .page(2))
        #expect(notebook.restorationTarget(id: nil, page: nil) == nil)

        let unpaged = AnnotationNotebook(annotations: [Annotation(id: "a", kind: .highlight, page: 1, text: "one")], isPaged: false)
        #expect(unpaged.restorationTarget(id: "deleted", page: 1) == nil)
    }

    @MainActor @Test func narrowRailRendersCurrentPageMoreMenuAndNoInvisibleTrashButtons() async {
        AccessibleNode.turnOn()
        let test = await Marginalia()
        test.app.setAnnotations([
            Annotation(id: "late", kind: .highlight, page: 9, text: "Ninth page excerpt", color: .green),
            Annotation(id: "early", kind: .comment, page: 2, text: "Second page excerpt", color: .pink, note: "Reader remark first"),
        ], for: "a")
        test.session.currentPage = 2

        let rail = test.rail(width: 300)
        await rail.settle(12)
        let nodes = AccessibleNode(rail.host).all
        let labels = nodes.map { $0.label.isEmpty ? $0.value : $0.label }.filter { !$0.isEmpty }

        // Storage order stays untouched while the notebook renders page 2 before page 9.
        #expect(test.app.annotations(for: "a").map(\.id) == ["late", "early"])
        let page2Index = labels.firstIndex { $0 == "Page 2, current page" }
        let page9Index = labels.firstIndex { $0 == "Page 9" }
        #expect(page2Index != nil && page9Index != nil)
        if let page2Index, let page9Index { #expect(page2Index < page9Index) }

        #expect(labels.contains("Notebook options"))
        #expect(labels.contains("Scroll to page 2 notes"))
        #expect(!labels.contains { $0.hasPrefix("Delete ") })
        #expect(labels.contains { $0.hasPrefix("Reader remark first, Second page excerpt") })
    }
}
