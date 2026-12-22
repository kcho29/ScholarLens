import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Observable private final class Chat {
    var messages: [ChatMessage]
    let reply = StreamingReply()
    var quote: String?
    var pages: [Int] = []
    var feed: AsyncThrowingStream<ChatEvent, Error>.Continuation?

    init(_ messages: [ChatMessage]) { self.messages = messages }

    func ask(_ question: String) {
        messages.append(ChatMessage(role: .user, content: question))
        let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        self.feed = feed
        reply.start({ events }) { self.messages.append($0) }
    }
}

private struct ChatView: View {
    let chat: Chat
    var body: some View {
        TranscriptView(messages: chat.messages, reply: chat.reply, pageCount: 9, onPage: { chat.pages.append($0) }, onQuote: { chat.quote = $0 }) { Text("Empty") }
    }
}

@MainActor private func history(_ count: Int) -> [ChatMessage] {
    (0..<count).map { index in
        index.isMultiple(of: 2)
            ? ChatMessage(role: .user, content: "Question \(index)")
            : ChatMessage(role: .assistant, content: "Answer \(index) with $x_{\(index)}$ and **bold** text, which goes on for long enough to need more than one line.\n\n- one\n- two\n\n```\ncode \(index)\n```")
    }
}

@MainActor @Suite(.serialized) struct Transcripts {
    private func host(_ chat: Chat) async -> (Hosted<ChatView>, NSScrollView) {
        let view = Hosted(ChatView(chat: chat), width: 360, height: 500)
        await view.settle(10)
        let scroll = view.views(NSScrollView.self).max { $0.frame.height < $1.frame.height }!
        return (view, scroll)
    }

    private func distance(_ scroll: NSScrollView) -> CGFloat {
        (scroll.documentView?.frame.height ?? 0) - scroll.contentView.bounds.maxY
    }

    private func move(_ scroll: NSScrollView, by delta: CGFloat) {
        scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.minY + delta))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    @Test func opensAtTheEndAndFollowsOnlyThere() async {
        let chat = Chat(history(40))
        let (view, scroll) = await host(chat)
        #expect(abs(distance(scroll)) < 2, "opened \(distance(scroll)) from the end")

        chat.ask("New?")
        await view.settle(10)
        #expect(abs(distance(scroll)) < 2, "after asking \(distance(scroll))")

        for index in 0..<30 {
            chat.feed?.yield(.text("Sentence number \(index) of the answer, which is not short.\n\n"))
            await view.settle(2)
        }
        await view.settle(10)
        #expect(abs(distance(scroll)) < 2, "while following \(distance(scroll))")

        move(scroll, by: -60)
        await view.settle()
        let place = scroll.contentView.bounds.minY
        for index in 0..<20 {
            chat.feed?.yield(.text("More \(index), after the reader scrolled up.\n\n"))
            await view.settle(2)
        }
        await view.settle(10)
        #expect(abs(scroll.contentView.bounds.minY - place) < 2, "moved by \(scroll.contentView.bounds.minY - place)")
        view.snapshot("transcript-scrolled-up")

        move(scroll, by: distance(scroll))
        await view.settle()
        for _ in 0..<10 {
            chat.feed?.yield(.text("Following again.\n\n"))
            await view.settle(2)
        }
        chat.feed?.finish()
        await view.settle(10)
        #expect(abs(distance(scroll)) < 2, "at the end \(distance(scroll))")
        #expect(chat.messages.count == 42 && chat.reply.state == .finished)
        view.snapshot("transcript-end")
    }

    /// The end was empty space, because the new rows were taken to be as tall as the long answer.
    @Test func aQuestionAfterALongAnswerIsShown() async {
        let chat = Chat([ChatMessage(role: .user, content: "Hello"), ChatMessage(role: .assistant, content: (0..<60).map { "Paragraph \($0)" }.joined(separator: "\n\n"))])
        let (view, scroll) = await host(chat)
        func isShown(_ text: String) -> Bool {
            view.views(ChatTextView.self).contains { $0.string.hasPrefix(text) && scroll.contentView.bounds.contains($0.convert($0.bounds, to: scroll.contentView)) }
        }
        for round in 0..<12 {
            chat.ask("Question \(round)")
            await view.settle(10)
            #expect(isShown("Question \(round)"))
            chat.feed?.yield(.text("Reply \(round)"))
            chat.feed?.finish()
            await view.settle(10)
            #expect(isShown("Reply \(round)") && abs(distance(scroll)) < 2)
        }
    }

    /// SwiftUI asks about several widths while a panel slides in, and the last one is not always the one it gives.
    @Test func textIsLaidOutForTheWidthItGets() throws {
        let view = ChatTextView.make()
        view.show([NSAttributedString(string: String(repeating: "some words ", count: 40), attributes: [.font: NSFont.systemFont(ofSize: 13)])])
        _ = view.measure(width: 250, hugging: true)
        _ = view.measure(width: 900, hugging: true)
        view.setFrameSize(CGSize(width: 250, height: 400))
        let layout = try #require(view.layoutManager), container = try #require(view.textContainer)
        layout.ensureLayout(for: container)
        #expect(container.size.width <= 251)
    }

    @Test func fiveHundredMessagesOpenQuickly() async {
        _ = MarkdownDocument.parsed("$x$", pageCount: 0)
        let chat = Chat(history(500))
        let clock = ContinuousClock()
        var hosted: Hosted<ChatView>?
        let time = clock.measure { hosted = Hosted(ChatView(chat: chat), width: 360, height: 600) }
        await hosted?.settle(10)
        let built = hosted?.views(ChatTextView.self).count ?? 0
        print("PERF 500 messages: \(time), \(built) text views")
        #expect(built > 0 && built < 150)
        #expect(time < .seconds(2))
    }

    @Test func hiddenMessagesAreLeftOut() async {
        let chat = Chat([ChatMessage(role: .user, content: "[Session started]", isHidden: true), ChatMessage(role: .assistant, content: "Welcome")])
        let (view, _) = await host(chat)
        #expect(view.views(ChatTextView.self).map(\.string) == ["Welcome"])
    }

    @Test func linksQuotesAndCopies() async throws {
        let chat = Chat([ChatMessage(role: .assistant, content: "On page 3, $x^2$ holds.\n\nAlso [this](https://x.org)."), ChatMessage(role: .user, content: "Mine")])
        let (view, _) = await host(chat)
        let text = try #require(view.views(ChatTextView.self).first { $0.string.contains("holds") })
        let url = try #require(text.textStorage?.attribute(.link, at: 4, effectiveRange: nil))
        #expect(text.textView(text, clickedOnLink: url, at: 4))
        #expect(chat.pages == [3])

        text.setSelectedRange(NSRange(location: 0, length: text.string.utf16.count))
        #expect(text.selectedCopyText == "On page 3, $x^2$ holds.\nAlso this.")
        let board = NSPasteboard(name: .init("ScholarLensTests-\(UUID())"))
        defer { board.releaseGlobally() }
        board.clearContents()
        #expect(text.writeSelection(to: board, types: text.writablePasteboardTypes))
        #expect(board.string(forType: .string) == "On page 3, $x^2$ holds.\nAlso this.")

        // Selecting in another message lets go of the first.
        let other = try #require(view.views(ChatTextView.self).first { $0.string == "Mine" })
        other.setSelectedRange(NSRange(location: 0, length: 4))
        #expect(text.selectedRange().length == 0 && other.selectedRange().length == 4)
    }

    /// Scrolling down with the pointer over a wide code block must move the transcript.
    @Test func wideCodeDoesNotTrapVerticalScrolling() async throws {
        let code = "```\n" + String(repeating: "wide ", count: 60) + "\n```"
        let chat = Chat((0..<12).map { ChatMessage(id: "\($0)", role: .assistant, content: "Text\n\n" + code) })
        let (view, scroll) = await host(chat)
        #expect(abs(distance(scroll)) < 2)
        let text = try #require(view.views(ChatTextView.self).last { $0.string.contains("wide") })
        #expect(text.enclosingScrollView !== scroll, "the code should scroll sideways")
        let before = scroll.contentView.bounds.minY
        for _ in 0..<5 {
            let wheel = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: 40, wheel2: 0, wheel3: 0))
            text.scrollWheel(with: try #require(NSEvent(cgEvent: wheel)))
            await view.settle(2)
        }
        await view.settle(20)
        #expect(scroll.contentView.bounds.minY < before - 50, "moved \(before - scroll.contentView.bounds.minY)")
    }

    @Test func bubblesAreAsWideAsTheirText() async throws {
        let (view, _) = await host(Chat([ChatMessage(role: .user, content: "Short\nand a bit longer")]))
        let text = try #require(view.views(ChatTextView.self).first)
        #expect(text.frame.width > 60 && text.frame.width < 140)
        #expect(text.frame.height > 30 && text.frame.height < 45)
    }

    /// A selection made in a finished paragraph survives the text that arrives after it.
    @Test func selectionSurvivesStreaming() async throws {
        let chat = Chat([])
        chat.ask("?")
        let live = Hosted(ChatView(chat: chat), width: 360, height: 500)
        chat.feed?.yield(.text("First paragraph.\n\nSecond"))
        await live.settle(10)
        let text = try #require(live.views(ChatTextView.self).first { $0.string.contains("First") })
        text.setSelectedRange(NSRange(location: 0, length: 5))
        chat.feed?.yield(.text(" goes on.\n\nThird."))
        await live.settle(10)
        #expect(text.string == "First paragraph.\nSecond goes on.\nThird.")
        #expect(text.selectedCopyText == "First")
    }
}
