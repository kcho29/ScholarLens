import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite struct ChatSnapshots {
    @Test(arguments: [false, true]) func richMarkdown(dark: Bool) async {
        let view = Hosted(MarkdownView(Sample.rich, pageCount: 15).padding(16), width: 380, height: 1160, dark: dark)
        await view.settle()
        view.snapshot("rich-\(dark ? "dark" : "light")")
        #expect(view.views(ChatTextView.self).count > 4)
    }
}

@MainActor @Suite struct ChatPaneSnapshots {
    private struct Pane: View {
        let messages: [ChatMessage]
        let reply: StreamingReply
        @State var draft = ""
        @State var quote: String?

        var body: some View {
            VStack(spacing: 0) {
                TranscriptView(messages: messages, reply: reply, pageCount: 15, onPage: { _ in }, onQuote: { quote = $0 }, onRetry: { _ in }) { Text("Ask about this document") }
                Divider()
                ComposerView(text: $draft, quote: $quote, placeholder: "Ask about this document", isAnswering: reply.isActive, onSend: { _ in }, onStop: { reply.stop() })
            }
        }
    }

    private static let history = [
        ChatMessage(id: "1", role: .user, content: "What is attention?"),
        ChatMessage(id: "2", role: .assistant, content: "It weighs the values by how well each key matches the query, as on page 3:\n\n$$\\alpha_{ij} = \\frac{\\exp(e_{ij})}{\\sum_k \\exp(e_{ik})}$$"),
        ChatMessage(id: "h", role: .user, content: "hidden", isHidden: true),
        ChatMessage(id: "3", role: .user, content: "> The Transformer allows for significantly more parallelization\n\nWhy? Explain it for someone who knows RNNs but has never seen $QK^T$."),
    ]

    @Test(arguments: [false, true]) func conversation(dark: Bool) async {
        let reply = StreamingReply()
        let (events, feed) = AsyncThrowingStream<ChatEvent, Error>.makeStream()
        reply.start(pageCount: 15, { events }) { _ in }
        let view = Hosted(Pane(messages: Self.history, reply: reply, draft: "And what about\nmemory?", quote: "The Transformer allows for significantly more parallelization, and can reach a new state of the art."), width: 360, height: 640, dark: dark)
        await view.settle()
        let suffix = dark ? "dark" : "light"
        view.snapshot("pane-waiting-\(suffix)")
        feed.yield(.text("An RNN must finish step **t - 1** before step"))
        await view.settle()
        view.snapshot("pane-streaming-\(suffix)")
        feed.finish(throwing: ChatFailure())
        await view.settle()
        view.snapshot("pane-failed-\(suffix)")
        #expect(reply.state == .failed("Can’t connect to 127.0.0.1:1234. Make sure LM Studio or Ollama is running."))
    }

    @Test(arguments: [false, true]) func finished(dark: Bool) async {
        let reply = StreamingReply()
        let view = Hosted(Pane(messages: Self.history + [ChatMessage(id: "4", role: .assistant, content: "Because every position is computed at once (p. 2).")], reply: reply), width: 360, height: 560, dark: dark)
        await view.settle()
        let text = view.views(ChatTextView.self).last { $0.string.contains("every position") }
        text?.setSelectedRange(NSRange(location: 8, length: 14))
        await view.settle()
        view.snapshot("pane-quote-\(dark ? "dark" : "light")")
    }
}

struct ChatFailure: LocalizedError {
    var errorDescription: String? { "Can’t connect to 127.0.0.1:1234. Make sure LM Studio or Ollama is running." }
}
