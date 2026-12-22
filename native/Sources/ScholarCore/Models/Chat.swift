import Foundation

public struct ChatMessage: Identifiable, Codable, Sendable, Hashable {
    public enum Role: String, Codable, Sendable { case user, assistant }

    public var id: String
    public var role: Role
    public var content: String
    /// Sent to the model but not shown, such as the tutor's phase transitions.
    public var isHidden: Bool
    /// The tutor's full reply with its hidden tags, sent back as history so the model keeps to the format.
    public var raw: String?
    public var createdAt: Date

    public init(id: String = UUID().uuidString, role: Role, content: String, isHidden: Bool = false, raw: String? = nil, createdAt: Date = .now) {
        self.id = id
        self.role = role
        self.content = content
        self.isHidden = isHidden
        self.raw = raw
        self.createdAt = createdAt
    }
}

/// Which saved conversation a transcript belongs to.
public enum ChatKey: Codable, Sendable, Hashable {
    case project(String)
    case document(String)
}

public enum TutorDepth: String, Codable, Sendable, CaseIterable {
    case recall = "Recall", comprehension = "Comprehension", mastery = "Mastery"
}

public struct TutorSession: Codable, Sendable, Hashable {
    public enum Phase: String, Codable, Sendable {
        case diagnostic = "DIAGNOSTIC", evaluating = "EVALUATING", completed = "COMPLETED"
    }

    public var phase: Phase
    public var isActive: Bool
    public var scope: String
    public var scopeOutline: String
    public var depth: TutorDepth
    public var learningGoal: String
    public var baselineKnowledge: String
    public var chunks: [String]
    public var currentChunk: Int
    public var evaluationState: String
    public var messages: [ChatMessage]
    public var startedAt: Date

    public init(phase: Phase = .diagnostic, isActive: Bool = true, scope: String, scopeOutline: String = "", depth: TutorDepth, learningGoal: String = "", baselineKnowledge: String = "", chunks: [String], currentChunk: Int = 0, evaluationState: String = "", messages: [ChatMessage] = [], startedAt: Date = .now) {
        self.phase = phase
        self.isActive = isActive
        self.scope = scope
        self.scopeOutline = scopeOutline
        self.depth = depth
        self.learningGoal = learningGoal
        self.baselineKnowledge = baselineKnowledge
        self.chunks = chunks
        self.currentChunk = currentChunk
        self.evaluationState = evaluationState
        self.messages = messages
        self.startedAt = startedAt
    }
}
