import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite struct MarginaliaPaneTests {
    private func highlights() async -> Marginalia {
        let test = await Marginalia()
        test.app.setAnnotations([
            Annotation(id: "1", kind: .highlight, page: 1, text: "one", note: "first"), Annotation(id: "2", kind: .comment, page: 2, text: "two", note: "second"),
            Annotation(id: "3", kind: .textBox, page: 3, frame: PercentRect(x: 1, y: 1, width: 0, height: 0), note: "box"),
        ], for: "a")
        return test
    }
    private func note(_ test: Marginalia, _ id: String) -> String? { test.thread(id)?.note }
    private func begin(_ test: Marginalia, _ id: String) { test.app.marginalia.beginNoteEdit(of: test.thread(id)!, with: test.editor) }

    @Test func anUnfinishedNoteIsSavedToItsOwnAnnotation() async throws {
        let test = await highlights(), rail = test.rail()
        test.session.activeAnnotationID = "1"
        await rail.settle()
        begin(test, "1")
        await rail.settle()
        let field = try #require(rail.views(NoteFieldView.self).first)
        #expect(field.string == "first")
        field.insertText(" more", replacementRange: field.selectedRange())
        test.session.activeAnnotationID = "2"
        await rail.settle()
        #expect(note(test, "1") == "first more" && note(test, "2") == "second")
        #expect(test.app.marginalia.noteEdit == nil && rail.views(NoteFieldView.self).isEmpty)
        begin(test, "2")
        await rail.settle()
        #expect(rail.views(NoteFieldView.self).first?.string == "second")
        test.session.railTab = .tutor
        await rail.settle()
        #expect(note(test, "2") == "second" && test.app.marginalia.noteEdit == nil)
    }

    @Test func keysSaveAndCancel() async throws {
        let test = await highlights(), rail = test.rail()
        test.session.activeAnnotationID = "1"
        begin(test, "1")
        await rail.settle()
        var field = try #require(rail.views(NoteFieldView.self).first)
        field.string = ""
        field.didChangeText()
        field.cancelOperation(nil)
        #expect(note(test, "1") == "first")
        begin(test, "1")
        await rail.settle()
        field = try #require(rail.views(NoteFieldView.self).first)
        field.string = "안녕\nthere"
        field.didChangeText()
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: rail.window.windowNumber, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        field.keyDown(with: event)
        #expect(note(test, "1") == "안녕\nthere")
        // One history with the page.
        await rail.settle()
        #expect(rail.window.undoManager?.undoActionName == "Edit Note")
        rail.window.undoManager?.undo()
        #expect(note(test, "1") == "first")
    }

    @Test func clearingANote() async {
        let test = await highlights()
        for id in ["1", "3"] {
            begin(test, id)
            test.app.marginalia.noteEdit?.text = " \n"
            test.step { test.app.marginalia.endNoteEdit(saving: true) }
        }
        #expect(note(test, "1") == "" && test.thread("3") == nil)
        test.undo.undo()
        test.undo.undo()
        #expect(note(test, "1") == "first" && note(test, "3") == "box")
    }

    @Test func aNoteChangedOnThePageShowsInAnOpenEditor() async {
        let test = await highlights(), rail = test.rail()
        test.session.activeAnnotationID = "3"
        begin(test, "3")
        await rail.settle()
        test.app.updateAnnotation("3", in: "a") { $0.note = "from the page" }
        await rail.settle()
        #expect(test.app.marginalia.noteEdit?.text == "from the page")
        #expect(rail.views(NoteFieldView.self).first?.string == "from the page")
    }

    @Test func quittingAndClosingSaveAnOpenNote() async {
        let test = await highlights()
        test.undo.groupsByEvent = true
        begin(test, "1")
        test.app.marginalia.noteEdit?.text = "typed"
        await test.app.flush()
        #expect(await test.store.load().annotations["a"]?.first?.note == "typed")
        begin(test, "2")
        test.app.marginalia.noteEdit?.text = "also typed"
        test.app.closeReader()
        #expect(await eventually { note(test, "2") == "also typed" })
        // An empty group may be left, so look at what Undo does and not at whether it is offered.
        if test.undo.canUndo { test.undo.undo() }
        #expect(note(test, "1") == "typed" && note(test, "2") == "also typed")
    }

    @Test func undoOutlivesTheRailButNotTheDocument() async {
        let test = await highlights()
        test.step { test.editor.deleteAll() }
        #expect(test.app.annotations(for: "a").isEmpty)
        await test.app.flush()
        #expect(await test.store.load().annotations["a"] == [])
        #expect(test.app.marginalia.editor(for: test.session) === test.editor)
        test.undo.undo()
        #expect(test.app.annotations(for: "a").map(\.id) == ["1", "2", "3"])
        test.app.closeReader()
        #expect(await eventually { !test.undo.canUndo })
    }

    @Test func activatingAThreadShowsIt() async throws {
        let test = await Marginalia()
        test.app.setAnnotations([Self.thread("x", "Alpha answer"), Self.thread("y", "Beta answer")], for: "a")
        let rail = test.rail()
        await rail.settle()
        func shown() -> String { rail.views(NSTextView.self).map(\.string).joined(separator: " ") }
        #expect(!shown().contains("answer"))
        test.session.activeAnnotationID = "y"
        await rail.settle()
        #expect(shown().contains("Beta answer") && !shown().contains("Alpha"))
        test.session.showAnnotation(test.thread("x")!)
        await rail.settle()
        #expect(shown().contains("Alpha answer") && test.session.navigation?.page == 2)
    }

    @Test func threadsStayReadableWithoutAModel() async {
        let test = await Marginalia(settings: AppSettings())
        test.app.setAnnotations([Self.thread("x", "Alpha answer")], for: "a")
        test.session.activeAnnotationID = "x"
        let rail = test.rail()
        #expect(await eventually { test.app.modelManager.readiness == .needsSetup })
        await rail.settle()
        #expect(rail.views(NSTextView.self).contains { $0.string.contains("Alpha answer") })
        #expect(rail.views(ComposerTextView.self).isEmpty)
        test.app.updateSettings { $0.provider = .endpoint }
        await rail.settle()
        #expect(rail.views(ComposerTextView.self).count == 1)
    }

    @Test func draftsStayWithTheirThread() async {
        let test = await Marginalia()
        test.app.setAnnotations([Self.thread("x", "A"), Self.thread("y", "B")], for: "a")
        let rail = test.rail()
        test.session.activeAnnotationID = "x"
        await rail.settle()
        test.app.marginalia.conversation("x", in: "a").draft = "half a thought"
        test.session.pendingQuote = "quoted"
        test.session.activeAnnotationID = "y"
        await rail.settle()
        #expect(rail.views(ComposerTextView.self).first?.string == "" && test.session.pendingQuote == nil)
        test.session.activeAnnotationID = "x"
        await rail.settle()
        #expect(rail.views(ComposerTextView.self).first?.string == "half a thought")
    }

    // MARK: Pictures

    static func thread(_ id: String, _ answer: String, page: Int = 2) -> Annotation {
        Annotation(id: id, kind: .assistant(.define), page: page, text: "scaled dot-product attention", messages: [
            ChatMessage(role: .user, content: "Define \"scaled dot-product attention\". Provide a general definition drawing on broad academic knowledge, then explain how it is used in this specific context."),
            ChatMessage(role: .assistant, content: answer),
        ])
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"] != nil), arguments: [300, 600], [false, true])
    func pictures(width: Int, dark: Bool) async {
        let long = "We suspect that for large values of the dimension, the dot products grow large in magnitude, pushing the softmax function into regions where it has extremely small gradients. To counteract this effect, we scale the dot products."
        let answer = "**Scaled dot-product attention** compares each query with every key, then averages the values. See [Page 3].\n\n$$\\text{softmax}\\left(\\frac{QK^T}{\\sqrt{d_k}}\\right)V$$\n\nHere it is the building block of every layer."
        let all = [
            Annotation(id: "h", kind: .highlight, page: 1, text: long, color: .green), Annotation(id: "c", kind: .comment, page: 2, text: "multi-head attention", color: .pink, note: "Compare with the ablation in the appendix, which leaves out all but one head and reports how much worse the translations get."),
            Self.thread("t", answer), Annotation(id: "e", kind: .assistant(.explain), page: 14, text: long, messages: [ChatMessage(role: .user, content: "Briefly explain this")]),
            Annotation(id: "b", kind: .textBox, page: 9, frame: PercentRect(x: 1, y: 1, width: 0, height: 0), note: "Ask Kim about the training cost"),
        ]
        func take(_ name: String, _ test: Marginalia, _ active: String?) async {
            test.session.activeAnnotationID = active
            let rail = test.rail(width: CGFloat(width), dark: dark)
            await rail.settle(30)
            rail.snapshot("marginalia-\(name)-\(width)-\(dark ? "dark" : "light")")
        }
        let test = await Marginalia()
        await take("empty", test, nil)
        test.app.setAnnotations(all, for: "a")
        await take("list", test, nil)
        await take("thread", test, "t")
        await take("unanswered", test, "e")
        await take("note", test, "c")
        await take("nonote", test, "h")
        begin(test, "c")
        await take("editing", test, "c")
        test.app.marginalia.ask("And why divide by the square root?", in: "t", of: "a")
        _ = await test.requests(1)
        await take("waiting", test, "t")
        test.chat.calls[0].feed.finish(throwing: ChatError.unreachable("127.0.0.1:1234"))
        _ = await eventually { !test.reply("t").isActive }
        await take("failed", test, "t")

        let passages = Hosted(VStack { PassageText(text: "short"); Divider(); PassageText(text: String(repeating: long + " ", count: 8)); Divider(); Spacer() }.padding(), width: CGFloat(width), height: 400, dark: dark)
        await passages.settle()
        passages.snapshot("marginalia-passage-\(width)-\(dark ? "dark" : "light")")

        let engine = FakeEngine(.notInstalled, models: [.gemma], catalog: [.small, .large])
        let new = await Marginalia(settings: AppSettings(), engine: engine)
        new.app.setAnnotations(all, for: "a")
        await new.app.modelManager.start()
        await take("setup", new, "t")
        let asked = new.create()
        await take("setup-waiting", new, asked)
    }
}
