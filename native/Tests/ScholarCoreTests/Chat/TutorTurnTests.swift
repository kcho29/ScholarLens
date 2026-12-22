import Testing
@testable import ScholarCore

/// Small models never wrote the word that ends the diagnostic, and the reader stayed there.
struct TutorTurnTests {
    private func turn(_ phase: TutorSession.Phase, answers: Int) -> TutorTurn {
        var messages = [ChatMessage(role: .user, content: "[Session started]", isHidden: true), ChatMessage(role: .assistant, content: "Q0")]
        for index in 0..<answers {
            if index > 0 { messages.append(ChatMessage(role: .assistant, content: "Q\(index)")) }
            messages.append(ChatMessage(role: .user, content: "A\(index)"))
        }
        return TutorTurn(TutorSession(phase: phase, scope: "", depth: .recall, chunks: ["Text"], messages: messages))
    }

    private func reply(_ content: String, _ status: TutorReply.Status) -> TutorReply { TutorReply(content: content, evaluationState: "", status: status) }

    @Test func theDiagnosticEndsAfterTwoAnswers() {
        #expect(turn(.diagnostic, answers: 0).status(of: reply("Q", .diagnosticComplete)) == .continue)
        #expect(turn(.diagnostic, answers: 1).status(of: reply("Q", .continue)) == .continue)
        #expect(turn(.diagnostic, answers: 1).status(of: reply("Q", .diagnosticComplete)) == .diagnosticComplete)
        #expect(turn(.diagnostic, answers: 2).status(of: reply("Q", .continue)) == .diagnosticComplete)
        #expect(turn(.diagnostic, answers: 2).status(of: reply("", .continue)) == .continue, "nothing was assessed")
    }

    @Test func onlyTheModelSaysThatASectionIsMastered() {
        #expect(turn(.evaluating, answers: 9).status(of: reply("Q", .continue)) == .continue)
        #expect(turn(.evaluating, answers: 1).status(of: reply("Q", .chunkMastered)) == .chunkMastered)
        #expect(turn(.evaluating, answers: 1).status(of: reply("Q", .diagnosticComplete)) == .continue)
    }

    @Test func aShorterHistoryStillEndsWithTheAnswer() {
        var messages: [ChatMessage] = []
        for index in 0..<4 { messages += [ChatMessage(role: .assistant, content: "Q\(index)"), ChatMessage(role: .user, content: "A\(index)")] }
        let session = TutorSession(phase: .evaluating, scope: "", depth: .recall, chunks: ["Text"], messages: messages)
        #expect(TutorTurn(session).request.messages.map(\.content) == ["Q2", "A2", "Q3", "A3"])
        #expect(TutorTurn(session, history: 2).request.messages.map(\.content) == ["Q3", "A3"])
    }
}
