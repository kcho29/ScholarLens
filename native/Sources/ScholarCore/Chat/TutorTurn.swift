import Foundation

/// What to send for the tutor's next message, and which outcomes make sense for it.
struct TutorTurn {
    let request: ChatRequest
    private let phase: TutorSession.Phase
    private let isAnswer: Bool
    private let answers: Int

    init(_ session: TutorSession, history: Int = 4) {
        phase = session.phase
        let isDiagnostic = session.phase == .diagnostic
        // A new session or section begins with the app speaking, not the reader.
        isAnswer = session.messages.last.map { $0.role == .user && !$0.isHidden } ?? false

        answers = session.messages.count { $0.role == .user && !$0.isHidden }

        let messages: [ChatMessage]
        if isAnswer {
            messages = session.messages.filter { !$0.isHidden }.suffix(history).map { message in
                var message = message
                if message.role == .assistant, let raw = message.raw, !raw.isEmpty { message.content = raw }
                return message
            }
        } else {
            let opening = if isDiagnostic {
                "Begin the diagnostic assessment. Ask your baseline questions."
            } else if session.currentChunk == 0 {
                "Begin the quiz session. Ask your first question."
            } else {
                "I am ready for the next section. Ask your first question."
            }
            messages = [ChatMessage(role: .user, content: opening)]
        }

        let prompt = if isDiagnostic {
            ChatPrompts.diagnostic(outline: session.scopeOutline, goal: session.learningGoal)
        } else {
            ChatPrompts.tutor(
                chunk: session.chunks.indices.contains(session.currentChunk) ? session.chunks[session.currentChunk] : "",
                depth: session.depth,
                evaluation: isAnswer ? session.evaluationState : nil,
                baseline: session.baselineKnowledge,
                goal: session.learningGoal
            )
        }
        request = ChatRequest(messages: messages, context: prompt)
    }

    /// Models sometimes finish a phase they are not in, or before the reader has said anything.
    func status(of reply: TutorReply) -> TutorReply.Status {
        let expected: TutorReply.Status = phase == .diagnostic ? .diagnosticComplete : .chunkMastered
        // The prompt asks for one or two questions, but small models never write the word that ends this phase.
        if phase == .diagnostic, answers >= 2, !reply.content.isEmpty { return .diagnosticComplete }
        return isAnswer && reply.status == expected ? expected : .continue
    }
}
