import ScholarCore
import SwiftUI

/// Questions about the open document. Its answers use the best matching pages, or the chosen sections.
struct DocumentChatPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        DocumentChatContent(session: session, chat: .of(session.document.id, in: model)).id(ObjectIdentifier(session))
    }
}

private struct DocumentChatContent: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: ReaderSession
    let chat: DocumentChat

    private var reply: StreamingReply { chat.conversation.reply }
    private var messages: [ChatMessage] { model.chats[chat.key] ?? [] }

    var body: some View {
        VStack(spacing: 0) {
            ChatHeader(canClear: !messages.isEmpty, onClear: chat.clear) {
                if session.document.kind.isPaginated, (!session.sections.isEmpty || session.pageCount > 1 && session.text?.hasText == true) {
                    SectionPicker(session: session, chat: chat)
                } else {
                    Text(session.document.kind == .web ? "This article" : session.document.kind == .pptx ? "Slides" : "This document")
                }
            }
            Hairline()
            TranscriptView(
                messages: messages, reply: reply, pageCount: DocumentChat.pageCount(of: session), onPage: { session.go(to: $0) },
                onQuote: { session.pendingQuote = $0 }, onRetry: session.text == nil ? nil : { chat.answerAgain($0, in: session) }
            ) {
                ChatInvitation(title: "Ask questions about this document", detail: "Answers use the pages that best match your question, or the sections you choose.", questions: canAsk ? Self.questions : []) { chat.ask($0, in: session) }
            }
            if let notice { ChatNotice(text: notice, symbol: "exclamationmark.triangle") }
            composer
        }
        .onChange(of: session.sections, initial: true) { chat.restoreSections(in: session) }
        // A pinned page waits for the text, and a document without an outline never changes its sections.
        .onChange(of: session.text != nil) { chat.restoreSections(in: session) }
    }

    /// Questions that suit any document.
    private static let questions = ["What is the main idea?", "Which terms should I know?", "What questions stay open?"]

    private var canAsk: Bool { session.text?.hasText == true && model.modelManager.readiness == .ready }

    private var composer: some View {
        @Bindable var conversation = chat.conversation
        return RequiresModel {
            if session.text != nil { UnansweredRow(messages: messages, reply: reply) { chat.answerLast(in: session) } }
            ComposerView(
                text: $conversation.draft, quote: $session.pendingQuote, placeholder: placeholder, isAnswering: reply.isActive, isEnabled: session.text != nil,
                onSend: { chat.ask($0, in: session) }, onStop: reply.stop
            )
        }
    }

    private var placeholder: String {
        if let page = session.chatPage { return "Ask about page \(page)…" }
        if !session.activeSections.isEmpty { return session.activeSections.count == 1 ? "Ask about this section…" : "Ask about these sections…" }
        if session.text != nil { return "Ask about this document…" }
        if case .failed = session.loading { return "This document can’t be asked about" }
        return "Reading the document…"
    }

    private var notice: String? {
        if let text = session.text {
            guard text.hasText else {
                return session.renderCurrentPage == nil
                    ? "This document has no readable text, so answers can’t use what it says."
                    : "This document has no readable text. A picture of the page you are on is sent instead, for models that can see."
            }
            let chosen = session.chatSections
            let isEmpty = !chosen.isEmpty && !DocumentText(pages: text.pages.filter { page in chosen.contains { $0.startPage <= page.number && page.number <= $0.endPage } }).hasText
            return isEmpty ? "The chosen sections have no text for the assistant, so the rest of the document is used." : nil
        }
        if case .failed(let reason) = session.loading { return "The text of this document could not be read. \(reason)" }
        return nil
    }
}
