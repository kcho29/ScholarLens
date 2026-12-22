import Foundation
import Observation

/// Names one conversation, wherever it is shown.
public enum ConversationID: Hashable, Sendable {
    /// Nil is the chat over the whole library.
    case project(String?)
    case document(String)
    case annotation(documentID: String, id: String)
    case tutor(String)

    fileprivate var documentID: String? {
        switch self {
        case .project: nil
        case .document(let id), .tutor(let id), .annotation(let id, _): id
        }
    }
}

/// What a chat needs besides its saved messages. It belongs to the chat, not to the view showing it,
/// so an answer keeps arriving while the reader looks at something else.
@MainActor @Observable
public final class Conversation {
    public let id: ConversationID
    /// Text typed but not sent.
    public var draft = ""
    public let reply = StreamingReply()
    @ObservationIgnored private var kept: [ObjectIdentifier: AnyObject] = [:]

    /// One object of each type that lives as long as the chat, for what a pane must not lose when it is replaced.
    func keeping<State: AnyObject>(_ make: () -> State) -> State {
        if let state = kept[ObjectIdentifier(State.self)] as? State { return state }
        let state = make()
        kept[ObjectIdentifier(State.self)] = state
        return state
    }

    init(id: ConversationID) { self.id = id }
}

/// Every conversation used since launch.
@MainActor
public final class Conversations {
    private var open: [ConversationID: Conversation] = [:]

    public init() { MathRenderer.warmUp() }

    /// The same object every time, until the conversation is discarded.
    public subscript(id: ConversationID) -> Conversation {
        if let conversation = open[id] { return conversation }
        let conversation = Conversation(id: id)
        open[id] = conversation
        return conversation
    }

    /// Ends the request for good and forgets the draft. For chats that have been deleted.
    public func discard(_ id: ConversationID) { discard { $0 == id } }

    func discardAll(of documentID: String) { discard { $0.documentID == documentID } }

    func discardThreads(of documentID: String, except kept: Set<String>) {
        discard { id in
            guard case .annotation(documentID, let annotation) = id else { return false }
            return !kept.contains(annotation)
        }
    }

    /// Stops every answer and saves what has arrived. Call before quitting, ahead of `AppModel.flush()`.
    public func stopAll() {
        for conversation in open.values { conversation.reply.stop() }
    }

    private func discard(where matches: (ConversationID) -> Bool) {
        for id in open.keys.filter(matches) { open.removeValue(forKey: id)?.reply.cancel() }
    }
}
