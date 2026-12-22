import Foundation
import Testing
@testable import ScholarCore

/// Compares request bodies with those captured from the web app. See scripts/capture-prompts.mjs.
struct PromptParityTests {
    struct Message: Decodable {
        var role: ChatMessage.Role
        var content: String
    }
    struct Chat: Decodable {
        var name: String
        var messages: [Message]
        var spoilerMode, broadDefinition, hasImage: Bool
        var selectionPage, totalPages: Int
        var context: String
    }
    struct Turn: Decodable {
        var name: String
        var isOpening, isDiagnostic: Bool
        var chunk: Int
        var scopeOutline, chunkText, evaluation, baseline, goal: String
        var depth: TutorDepth
        var messages: [Message]
    }
    struct Reply: Decodable { var raw, content, evaluation, status: String }
    struct Capture: Decodable {
        var chats: [Chat]
        var turns: [Turn]
        var replies: [Reply]
    }

    let capture: Capture
    let bodies: NSDictionary
    static let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    init() throws {
        let data = Data(webCaptureJSON.utf8)
        capture = try JSONDecoder().decode(Capture.self, from: data)
        bodies = try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    /// - Parameter change: Our wording and the web app's, which is put back before comparing.
    private func body(_ target: ChatTarget, _ request: ChatRequest, replacing change: (ours: String, theirs: String)? = nil) throws -> NSDictionary {
        var data = try #require(try target.chatRequest(request).httpBody)
        // The limit differs on purpose. See `ChatTarget.maxTokens`.
        data = Data(String(decoding: data, as: UTF8.self).replacing(/"(max_tokens|maxOutputTokens)":3584/) { "\"\($0.1)\":2048" }.utf8)
        if let change { data = Data(String(decoding: data, as: UTF8.self).replacingOccurrences(of: change.ours, with: change.theirs).utf8) }
        return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
    }

    @Test func chatRequestsMatchTheWebApp() throws {
        let endpoint = try ChatTarget.endpoint("http://x/v1", model: "m")
        let gemini = try ChatTarget.gemini(baseURL: URL(string: "https://x")!, model: "gemini-2.5-flash", key: "k")
        let expected = try #require(bodies["chats"] as? [NSDictionary])
        #expect(capture.chats.count > 20)
        for (chat, web) in zip(capture.chats, expected) {
            let guidance: ChatRequest.Guidance = !chat.spoilerMode ? .open
                : chat.broadDefinition ? .definition(page: chat.selectionPage, of: chat.totalPages)
                : .guarded(page: chat.selectionPage, of: chat.totalPages)
            let request = ChatRequest(
                messages: chat.messages.map { .init(role: $0.role, content: $0.content) },
                context: chat.context, guidance: guidance, image: chat.hasImage ? Self.png : nil
            )
            // The one deliberate difference: told only that it may lack later content, a 9B model still guessed the paper's results.
            let laterContent = (
                "The document text you have ends at page \(chat.selectionPage). If the answer depends on what comes after it, such as a result or conclusion, say that it has not come up yet and do not guess it",
                "If they ask about content that hasn't appeared yet, note they'll see it later"
            )
            #expect(try body(endpoint, request, replacing: laterContent) == web["endpoint"] as? NSDictionary, "\(chat.name)")
            if let webGemini = web["gemini"] as? NSDictionary {
                #expect(try body(gemini, request, replacing: laterContent) == webGemini, "\(chat.name), Gemini")
            }
        }
    }

    private static let statusFormats = [
        (
            """
            <status>CONTINUE</status>

            In <status>, write one word only: CONTINUE while you still need the student's answer, or DIAGNOSTIC_COMPLETE once the student has answered and you have assessed their baseline.
            """,
            #"<status>[Output "CONTINUE" if you still need the student's answer, or "DIAGNOSTIC_COMPLETE" once you have assessed their baseline.]</status>"#
        ),
        (
            """
            <status>CONTINUE</status>

            In <status>, write one word only: CONTINUE if more questions remain, or CHUNK_MASTERED if the user has demonstrated sufficient understanding.
            """,
            #"<status>[Output exactly "CONTINUE" if more questions remain, or "CHUNK_MASTERED" if the user has demonstrated sufficient understanding.]</status>"#
        ),
    ]

    @Test func tutorRequestsMatchTheWebApp() throws {
        let endpoint = try ChatTarget.endpoint("http://x/v1", model: "m")
        let expected = try #require(bodies["turns"] as? [NSDictionary])
        #expect(!capture.turns.isEmpty)
        for (turn, web) in zip(capture.turns, expected) {
            var messages = turn.messages.map {
                $0.role == .assistant ? ChatMessage(role: .assistant, content: "What the reader saw", raw: $0.content) : ChatMessage(role: .user, content: $0.content)
            }
            messages.insert(.init(role: .user, content: "[Session started]", isHidden: true), at: 0)
            if turn.isOpening { messages.append(.init(role: .user, content: "hidden", isHidden: true)) }
            let session = TutorSession(
                phase: turn.isDiagnostic ? .diagnostic : .evaluating, scope: "", scopeOutline: turn.scopeOutline, depth: turn.depth,
                learningGoal: turn.goal, baselineKnowledge: turn.baseline, chunks: Array(repeating: "wrong chunk", count: turn.chunk) + [turn.chunkText],
                currentChunk: turn.chunk, evaluationState: turn.isOpening ? "left over from the last section" : turn.evaluation, messages: messages
            )
            var request = TutorTurn(session).request
            // The one deliberate difference: small models copied the web app's description of the status as their status.
            #expect(request.context.contains("<status>CONTINUE</status>"))
            for (ours, theirs) in Self.statusFormats { request.context = request.context.replacingOccurrences(of: ours, with: theirs) }
            #expect(try body(endpoint, request) == web["body"] as? NSDictionary, "\(turn.name)")
        }
    }

    @Test func tutorRepliesAreReadLikeTheWebApp() {
        #expect(!capture.replies.isEmpty)
        for web in capture.replies {
            var parser = TutorReplyParser()
            _ = parser.append(web.raw)
            let reply = parser.finish()
            #expect(reply.content == web.content)
            #expect(reply.evaluationState == web.evaluation)
            #expect(reply.status.rawValue == web.status)
        }
    }

    /// The web app repeats the image on every user message for Gemini; one copy on the last is enough.
    @Test func geminiGetsTheImageOnlyOnTheLastUserMessage() throws {
        let gemini = try ChatTarget.gemini(baseURL: URL(string: "https://x")!, model: "g", key: "k")
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0])
        let request = ChatRequest(messages: [.init(role: .user, content: "a"), .init(role: .assistant, content: "b"), .init(role: .user, content: "c")], image: jpeg)
        let contents = try #require(try body(gemini, request)["contents"] as? [[String: Any]])
        let parts = contents.map { $0["parts"] as? [[String: Any]] ?? [] }
        #expect(parts.map(\.count) == [1, 1, 2])
        #expect((parts[2][0]["inlineData"] as? [String: String]) == ["mimeType": "image/jpeg", "data": jpeg.base64EncodedString()])
    }

    @Test func aDocumentWithNoPagesDoesNotCrashThePrompt() {
        #expect(ChatPrompts.system(for: .guarded(page: 1, of: 0), context: "").contains("page 1 of 0"))
    }
}
