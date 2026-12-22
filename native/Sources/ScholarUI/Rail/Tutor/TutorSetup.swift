import Foundation
import Observation
import ScholarCore

/// What the reader has filled in before a tutor session.
@MainActor @Observable
final class TutorSetup {
    var scope = ""
    /// Indices into `ReaderSession.sections`. They take the place of `scope`.
    var sections: Set<Int> = []
    var depth = TutorDepth.comprehension
    var goal = ""

    func reset() {
        scope = ""
        sections = []
        depth = .comprehension
        goal = ""
    }

    struct NoText: LocalizedError {
        var errorDescription: String? { "There is no readable text on those pages. Choose others." }
    }

    func pages(in text: DocumentText, sections all: [DocumentSection]) throws -> IndexSet {
        let chosen = sections.sorted().filter(all.indices.contains).map { all[$0] }
        return chosen.isEmpty
            ? try PageScope.pages(for: scope, in: text)
            : try PageScope.pages(for: chosen, in: text)
    }

    /// A session ready for its first question. Throws with a reason to show when there is nothing to ask about.
    func makeSession(text: DocumentText, sections all: [DocumentSection]) throws -> TutorSession {
        let pages = try pages(in: text, sections: all)
        let chunks = ContextBuilder.chunks(text, pages: pages)
        guard !chunks.isEmpty else { throw NoText() }
        return TutorSession(
            scope: PageScope.description(of: pages),
            scopeOutline: ContextBuilder.scopeOutline(text, pages: pages),
            depth: depth,
            learningGoal: goal.trimmingCharacters(in: .whitespacesAndNewlines),
            chunks: chunks,
            messages: [ChatMessage(role: .user, content: "[Session started]", isHidden: true)]
        )
    }
}
