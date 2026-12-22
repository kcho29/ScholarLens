import ScholarCore

/// The document text a conversation has sent so far. The first block never changes, and what a later question
/// needs goes in front of that question. Every request then starts exactly like the one before it, which lets a
/// local server reuse its work.
struct SentText: Sendable {
    /// Past this many UTF-16 units it starts over with the current question, because small models hold little more.
    static let limit = 16_000

    /// Divides the usual amount of text, for a model with little room.
    let share: Int
    let text: DocumentText
    let sections: [DocumentSection]
    /// The first block, with its label.
    private(set) var context: String
    /// Text placed before later questions, by message id.
    private(set) var additions: [String: String] = [:]
    private var questions: Set<String>
    private var passages: Set<Int>
    private var units: Int

    init(_ text: DocumentText, sections: [DocumentSection], question: ChatMessage, share: Int = 1) {
        self.share = share
        self.text = text
        self.sections = sections
        let first = ContextBuilder.documentContext(text, sections: sections, query: question.content, limit: 8000 / share)
        context = if first.text.isEmpty {
            "The document has no readable text. Say so when a question depends on what it says."
        } else {
            (first.isComplete ? "Full document text:" : "Relevant pages of the document:") + "\n\n" + first.text
        }
        questions = [question.id]
        passages = first.passages
        units = first.text.utf16.count
    }

    /// What to send for `question`, given what was sent before.
    static func next(after sent: SentText?, _ text: DocumentText, sections: [DocumentSection], question: ChatMessage, share: Int = 1) -> SentText {
        guard var sent, sent.share == share, sent.sections == sections, sent.text == text else { return SentText(text, sections: sections, question: question, share: share) }
        guard sent.questions.insert(question.id).inserted else { return sent }
        if !sent.add(for: question) {
            sent = SentText(text, sections: sections, question: question, share: share)
            // The first page takes much of the first block. This question must not go without its own pages.
            _ = sent.add(for: question)
        }
        return sent
    }

    /// Adds what `question` needs and was not sent yet. False when there is no room for it.
    private mutating func add(for question: ChatMessage) -> Bool {
        let more = ContextBuilder.documentContext(text, sections: sections, query: question.content, limit: 8000 / share, excluding: passages)
        guard !more.text.isEmpty else { return true }
        guard units + more.text.utf16.count <= Self.limit / share else { return false }
        additions[question.id] = "More pages of the document, for the next question:\n\n" + more.text
        passages.formUnion(more.passages)
        units += more.text.utf16.count
        return true
    }
}
