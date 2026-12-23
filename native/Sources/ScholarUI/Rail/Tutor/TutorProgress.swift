import Foundation
import ScholarCore

/// How a session moves on. Each step changes the whole session at once, so a saved session is always
/// either before a step or after it. The last message says whose turn it is.
extension TutorSession {
    var isCompleted: Bool { phase == .completed }
    /// Waiting for an answer from the reader or a message from the tutor.
    var isUnderWay: Bool { isActive && !isCompleted }
    /// The tutor speaks next: after an answer, and at the start of the session and of each section.
    var awaitsTutor: Bool { isUnderWay && messages.last?.role != .assistant }
    /// The reader has a question to reply to, even if an earlier reply went unanswered.
    var hasQuestion: Bool { isUnderWay && messages.last?.isHidden == false }

    mutating func receive(_ reply: TutorReply, as message: ChatMessage) {
        messages.append(message)
        switch (phase, reply.status) {
        case (.diagnostic, .diagnosticComplete):
            phase = .evaluating
            baselineKnowledge = reply.evaluationState
            currentChunk = 0
            evaluationState = ""
            messages.append(ChatMessage(role: .user, content: "Let's begin the specific section evaluations.", isHidden: true))
        case (.evaluating, .chunkMastered):
            currentChunk += 1
            evaluationState = ""
            if currentChunk < chunks.count {
                messages.append(ChatMessage(role: .user, content: "I am ready for the next section.", isHidden: true))
            } else {
                complete()
            }
        case (.evaluating, _):
            // A reply without an evaluation must not make the model forget what was tested.
            if !reply.evaluationState.isEmpty { evaluationState = reply.evaluationState }
        case (.diagnostic, _), (.completed, _):
            break
        }
    }

    private mutating func complete() {
        currentChunk = chunks.count
        phase = .completed
        isActive = false
    }

    private static let skip = "Let's move on to the next section."

    /// Sections the reader left without the tutor calling them mastered.
    var skippedSections: Int { messages.count { $0.isHidden && $0.content == Self.skip } }
    /// `currentChunk` also moves past skipped sections, so it alone does not say how many were mastered.
    var masteredSections: Int { max(min(currentChunk, chunks.count) - skippedSections, 0) }
    var masteryDescription: String {
        let skipped = skippedSections
        return "\(masteredSections) of \(chunks.count)" + (skipped > 0 ? ", \(skipped) skipped" : "")
    }
    var hasJustSkipped: Bool { messages.last { $0.isHidden }?.content == Self.skip }

    /// Small models never call a section mastered, whatever the reader answers. After a few answers the reader may decide.
    var canSkipSection: Bool {
        guard phase == .evaluating, hasQuestion else { return false }
        return messages.reversed().prefix { !$0.isHidden }.count { $0.role == .user } >= 3
    }

    mutating func skipSection() {
        guard canSkipSection else { return }
        messages.append(ChatMessage(role: .user, content: Self.skip, isHidden: true))
        currentChunk += 1
        evaluationState = ""
        if currentChunk >= chunks.count { complete() }
    }

    /// Fills in what sessions from the web app may lack.
    mutating func repair(from text: DocumentText?) {
        if chunks.isEmpty, let text {
            let pages = (try? PageScope.pages(for: scope, in: text)) ?? IndexSet(text.pages.map(\.number))
            chunks = ContextBuilder.chunks(text, pages: pages)
        }
        currentChunk = min(max(currentChunk, 0), max(chunks.count - 1, 0))
        if scopeOutline.isEmpty, let first = chunks.first {
            scopeOutline = ContextBuilder.scopeOutline(DocumentText(pages: [.init(number: 1, text: first)]), pages: [1])
        }
    }
}
