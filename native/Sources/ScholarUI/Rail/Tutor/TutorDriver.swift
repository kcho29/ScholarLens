import Foundation
import ScholarCore

/// Runs one document's tutor session. It holds no state of its own: the session is in `AppModel`, and the
/// message on its way is in the conversation, so both carry on while another document is showing.
@MainActor
struct TutorDriver {
    let model: AppModel
    let documentID: String
    var pageCount = 0

    var session: TutorSession? { model.tutorSessions[documentID] }
    var conversation: Conversation { model.conversations[.tutor(documentID)] }

    func start(_ session: TutorSession) {
        guard self.session?.isUnderWay != true else { return }
        // Ends whatever an earlier session left behind.
        model.conversations.discard(.tutor(documentID))
        model.setTutorSession(session, for: documentID)
        ask()
    }

    func answer(_ text: String, documentText: DocumentText? = nil) {
        guard var session, session.hasQuestion, !conversation.reply.isActive else { return }
        session.messages.append(ChatMessage(role: .user, content: text))
        model.setTutorSession(session, for: documentID)
        ask(documentText: documentText)
    }

    /// Goes to the next section, or completes the session after the last, without waiting for the tutor's verdict.
    func skipSection() {
        guard var session, session.canSkipSection, !conversation.reply.isActive else { return }
        session.skipSection()
        model.setTutorSession(session, for: documentID)
        ask()
    }

    /// Ends the session and forgets it. A message on its way never arrives.
    func end() { model.setTutorSession(nil, for: documentID) }

    /// Gets the tutor's next message, if one is due. Also continues after a stop, a failure or a relaunch.
    func ask(documentText: DocumentText? = nil) {
        guard var session, session.awaitsTutor, !conversation.reply.isActive else { return }
        let stored = session
        session.repair(from: documentText)
        if session != stored { model.setTutorSession(session, for: documentID) }

        let turn = Turn()
        let answered = session.messages.last?.id
        let reply = conversation.reply
        reply.start(pageCount: pageCount) { [weak model, weak reply, documentID] in
            turn.result = nil
            return Self.events(of: turn, model: model, reply: reply, documentID: documentID)
        } onEnd: { [weak model, weak reply, documentID, pageCount] message in
            // Half a message may lack its question, and its verdict never came. Drop it and stay where we were.
            guard let model, reply?.state == .finished, let result = turn.result,
                  var session = model.tutorSessions[documentID], session.awaitsTutor, session.messages.last?.id == answered
            else { return }
            var message = message
            message.raw = result.raw
            session.receive(result, as: message)
            model.setTutorSession(session, for: documentID)
            // The next section's first question follows by itself.
            TutorDriver(model: model, documentID: documentID, pageCount: pageCount).ask()
        }
    }

    /// The complete reply, which carries more than the text that `StreamingReply` hands back.
    private final class Turn { var result: TutorReply? }

    private static func events(of turn: Turn, model: AppModel?, reply: StreamingReply?, documentID: String) -> AsyncThrowingStream<ChatEvent, Error> {
        AsyncThrowingStream { continuation in
            guard let model, let session = model.tutorSessions[documentID] else { return continuation.finish() }
            let chat = model.services.chat, settings = model.settings
            let task = Task {
                do {
                    let result = try await chat.tutorTurn(session, settings: settings) { continuation.yield(.replace($0)) }
                    guard !Task.isCancelled else { return }
                    turn.result = result
                    // A model can announce the next step and say nothing.
                    let isBlank = result.content.allSatisfy(\.isWhitespace)
                    if !isBlank {
                        continuation.yield(.replace(result.content))
                    } else if result.status != .continue {
                        continuation.yield(.replace(result.status == .chunkMastered ? "You have covered this section." : "Thank you. Let’s begin."))
                    }
                    if result.isCutOff { continuation.yield(.cutOff) }
                    continuation.finish()
                } catch is CancellationError {
                    // Cancelled below us rather than by the reader. Same outcome as Stop.
                    if !Task.isCancelled { reply?.stop() }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
