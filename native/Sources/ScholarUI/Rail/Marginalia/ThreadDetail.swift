import ScholarCore
import SwiftUI

/// The conversation about one passage. Give it an `.id` per annotation.
struct ThreadDetail: View {
    @Environment(AppModel.self) private var app
    let annotation: Annotation
    @Bindable var session: ReaderSession

    var body: some View {
        let threads = app.marginalia, documentID = session.document.id
        @Bindable var conversation = threads.conversation(annotation.id, in: documentID)
        let reply = conversation.reply
        VStack(spacing: 0) {
            TranscriptView(
                messages: annotation.messages, reply: reply, pageCount: session.pageCount,
                onPage: { session.go(to: $0) },
                onQuote: { session.pendingQuote = $0 },
                onRetry: annotation.messages.last?.role == .assistant && app.modelManager.readiness == .ready ? { threads.answerAgain($0, in: annotation.id, of: documentID) } : nil
            ) {
                ContentUnavailableView("No messages", systemImage: "bubble.left", description: Text("Ask about this passage below."))
            }
            if reply.state == .waiting, app.modelManager.readiness == .needsSetup {
                Text("Your question will be answered once the assistant is set up.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.m)
            }
            RequiresModel {
                if isUnanswered(reply) {
                    HStack(spacing: Space.s) {
                        Text("This question has not been answered.").foregroundStyle(.secondary)
                        Button("Answer") { threads.answer(annotation.id, in: documentID) }.help("Send this question again")
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Space.m)
                }
                ComposerView(
                    text: $conversation.draft, quote: $session.pendingQuote, placeholder: "Ask a follow-up question…", isAnswering: reply.isActive,
                    onSend: { threads.ask($0, in: annotation.id, of: documentID) }, onStop: reply.stop
                )
            }
        }
        // For threads that never sent theirs, such as ones imported from the web app.
        .onAppear { threads.askFirstQuestion(of: annotation.id, in: documentID) }
    }

    /// After a relaunch or an undone deletion, or when stopped before the first word. A failure has its own button.
    private func isUnanswered(_ reply: StreamingReply) -> Bool {
        guard annotation.messages.last?.role == .user, !reply.isActive else { return false }
        if case .failed = reply.state { return false }
        return true
    }
}
