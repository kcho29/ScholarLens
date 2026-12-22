import AppKit
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Observable private final class Draft {
    var text = ""
    var quote: String?
    var isAnswering = false
    var sent: [String] = []
}

private struct Composer: View {
    @Bindable var draft: Draft
    var body: some View {
        VStack {
            Spacer()
            ComposerView(text: $draft.text, quote: $draft.quote, placeholder: "Ask", isAnswering: draft.isAnswering, onSend: { draft.sent.append($0) }, onStop: {})
        }
    }
}

@MainActor @Suite struct Composers {
    private func host(_ draft: Draft) async throws -> (Hosted<Composer>, ComposerTextView) {
        let view = Hosted(Composer(draft: draft), width: 320, height: 400)
        await view.settle()
        let field = try #require(view.views(ComposerTextView.self).first)
        view.window.makeFirstResponder(field)
        return (view, field)
    }

    private func press(_ field: ComposerTextView, shift: Bool = false) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? .shift : [], timestamp: 0, windowNumber: field.window?.windowNumber ?? 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        field.keyDown(with: event)
    }

    @Test func returnSendsAndShiftReturnAddsALine() async throws {
        let draft = Draft()
        let (view, field) = try await host(draft)
        field.insertText("  one", replacementRange: field.selectedRange())
        try press(field, shift: true)
        field.insertText("two ", replacementRange: field.selectedRange())
        #expect(draft.text == "  one\ntwo ")
        try press(field)
        #expect(draft.sent == ["one\ntwo"])
        await view.settle()
        #expect(draft.text.isEmpty && field.string.isEmpty)
        try press(field)
        #expect(draft.sent.count == 1, "a blank message was sent")
    }

    @Test func composingKoreanDoesNotSendOrLoseText() async throws {
        let draft = Draft()
        let (view, field) = try await host(draft)
        field.insertText("안", replacementRange: field.selectedRange())
        field.setMarkedText("녀", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        // A redraw during composition, as happens while an answer arrives.
        draft.isAnswering = true
        await view.settle()
        draft.isAnswering = false
        await view.settle()
        #expect(field.hasMarkedText() && field.string == "안녀")
        field.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(draft.sent.isEmpty)
        #expect(field.string.hasPrefix("안"))
    }

    @Test func committedKoreanIsSentOnceAndCleared() async throws {
        let draft = Draft()
        let (view, field) = try await host(draft)
        field.setMarkedText("녕", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        field.insertText("녕", replacementRange: field.markedRange())
        try press(field)
        await view.settle()
        #expect(draft.sent == ["녕"] && field.string.isEmpty && !field.hasMarkedText())
    }

    @Test func clearingFromOutsideEndsAComposition() async throws {
        let draft = Draft()
        let (view, field) = try await host(draft)
        field.setMarkedText("녀", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        draft.text = "x"
        await view.settle()
        draft.text = ""
        await view.settle()
        #expect(field.string.isEmpty && !field.hasMarkedText())
    }

    @Test func nothingIsSentWhileAnswering() async throws {
        let draft = Draft()
        draft.isAnswering = true
        let (_, field) = try await host(draft)
        field.insertText("next", replacementRange: field.selectedRange())
        try press(field)
        #expect(draft.sent.isEmpty && draft.text == "next")
    }

    @Test func growsThenScrolls() async throws {
        let draft = Draft()
        let (view, field) = try await host(draft)
        let one = try #require(field.enclosingScrollView).frame.height
        draft.text = "1\n2\n3"
        await view.settle()
        let three = field.enclosingScrollView!.frame.height
        draft.text = (1...40).map(String.init).joined(separator: "\n")
        await view.settle()
        let many = field.enclosingScrollView!.frame.height
        #expect(three > one * 2.5 && many > three && many < one * 9)
        view.snapshot("composer-tall")
    }

    @Test func quotesComeFirstOnEveryLine() async throws {
        #expect(ComposerView.message(text: " why? ", quote: "a\n\nb") == "> a\n>\n> b\n\nwhy?")
        #expect(ComposerView.message(text: " ", quote: nil) == nil)
        #expect(ComposerView.message(text: "", quote: " \n") == nil)
        #expect(ComposerView.message(text: "", quote: "a") == "> a")
        let draft = Draft()
        let (view, field) = try await host(draft)
        view.window.makeFirstResponder(nil)
        draft.quote = "passage"
        await view.settle()
        #expect(view.window.firstResponder === field, "quoting should move typing to the field")
        field.insertText("why", replacementRange: field.selectedRange())
        try press(field)
        #expect(draft.sent == ["> passage\n\nwhy"] && draft.quote == nil)
    }
}
