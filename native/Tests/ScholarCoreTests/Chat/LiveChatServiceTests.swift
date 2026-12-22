import Foundation
import Synchronization
import Testing
@testable import ScholarCore

@Suite(.timeLimit(.minutes(1)))
struct LiveChatServiceTests {
    private let done = "data: [DONE]\n\n"

    // MARK: OpenAI-compatible

    @Test(arguments: [1, 3, 5, .max])
    func streamsTextHoweverTheBytesArrive(pieceSize: Int) async throws {
        let text = ": hi\r\n\r\n" + delta("Étude ").replacing("\n", with: "\r\n") + delta("注意力 👩‍🔬") + "data: {broken\n\n" + delta("!", finish: nil) + done
        let server = try await LoopbackServer(.stream(text, pieceSize: pieceSize))
        #expect(try await LiveChatService.test().answer(.endpoint(server.baseURL)) == "Étude 注意力 👩‍🔬!")
        let request = try #require(server.requests.first)
        #expect(request.method == "POST" && request.target == "/v1/chat/completions")
        #expect(request.headers["content-type"] == "application/json")
        #expect(request.headers["authorization"] == nil)
        #expect(request.json?["model"] as? String == "m")
    }

    @Test func deliversTextBeforeTheAnswerIsComplete() async throws {
        let server = try await LoopbackServer(.stream(delta("first"), staysOpen: true))
        for try await text in LiveChatService.test().stream(.init(messages: [.init(role: .user, content: "x")]), settings: .endpoint(server.baseURL)) {
            #expect(text == "first")
            break
        }
    }

    @Test func endsWithoutDone() async throws {
        let closing = try await LoopbackServer(.stream(delta("a") + delta("b").trimmingCharacters(in: .newlines)))
        #expect(try await LiveChatService.test().answer(.endpoint(closing.baseURL)) == "ab")
        let hanging = try await LoopbackServer(.stream(delta("a") + delta("", finish: "stop"), staysOpen: true))
        #expect(try await LiveChatService.test().answer(.endpoint(hanging.baseURL)) == "a")
    }

    @Test func takesBackReasoningThatWasNeverOpened() async throws {
        let server = try await LoopbackServer(.stream(delta("Okay, the user asks") + delta(" this.</th") + delta("ink>\n\nYes") + delta(", it does.") + done))
        var shown = ""
        for try await event in LiveChatService.test().events(.init(messages: [.init(role: .user, content: "Q")]), settings: .endpoint(server.baseURL)) {
            switch event {
            case .text(let text): shown += text
            case .replace(let text): shown = text
            case .cutOff: break
            }
        }
        #expect(shown == "Yes, it does.")
        var inCode = StrayReasoning()
        #expect(inCode.append("The tag `</think>` ends it.") == .text("The tag `</think>` ends it."))
    }

    @Test func hidesReasoning() async throws {
        let server = try await LoopbackServer(.stream(delta("SECRET", field: "reasoning_content") + delta("<thi") + delta("nk>SECRET</think>") + delta("\nYes") + done))
        #expect(try await LiveChatService.test().answer(.endpoint(server.baseURL)) == "Yes")
    }

    @Test func explainsEmptyAnswers() async throws {
        let limited = try await LoopbackServer(.stream(delta("hmm", field: "reasoning_content") + delta("", finish: "length") + done))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(limited.baseURL)) } as? ChatError == .outputLimitReached)
        let thinking = try await LoopbackServer(.stream(delta("<think>hmm") + delta("", finish: "length") + done))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(thinking.baseURL)) } as? ChatError == .outputLimitReached)
        let empty = try await LoopbackServer(.stream(delta("", finish: "stop") + done))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(empty.baseURL)) } as? ChatError == .emptyAnswer)
        let partial = try await LoopbackServer(.stream(delta("Some text", finish: "length") + done))
        #expect(try await LiveChatService.test().answer(.endpoint(partial.baseURL)) == "Some text")
    }

    @Test func reportsAnswersCutOffByTheLengthLimit() async throws {
        func events(_ chat: LiveChatService, _ settings: AppSettings) async throws -> [ChatEvent] {
            try await chat.events(.init(messages: [.init(role: .user, content: "Hi")]), settings: settings).reduce(into: []) { $0.append($1) }
        }
        let cut = try await LoopbackServer(.stream(delta("Some text", finish: "length") + done))
        #expect(try await events(.test(), .endpoint(cut.baseURL)) == [.text("Some text"), .cutOff])
        let whole = try await LoopbackServer(.stream(delta("Some text", finish: "stop") + done))
        #expect(try await events(.test(), .endpoint(whole.baseURL)) == [.text("Some text")])
        let gemini = try await LoopbackServer(.stream(#"data: {"candidates":[{"content":{"parts":[{"text":"Hi"}]},"finishReason":"MAX_TOKENS"}]}"# + "\n\n"))
        #expect(try await events(.test(key: "k", gemini: gemini.origin), .gemini) == [.text("Hi"), .cutOff])
    }

    /// An answer that ran into the end of the context looks like a long one, except for its length.
    @Test func tellsAFullContextFromALongAnswer() async throws {
        func outcome(_ written: Int, builtIn: Bool = true) async throws -> ([ChatEvent], ChatError?) {
            let last = #"data: {"choices":[{"delta":{},"finish_reason":"length"}],"timings":{"predicted_n":\#(written)}}"# + "\n\n"
            let server = try await LoopbackServer(.stream(delta("Some text") + last + done))
            let chat = LiveChatService.test(engine: FakeEngine([(server.baseURL, "key")]))
            var events: [ChatEvent] = []
            do {
                for try await event in chat.events(.init(messages: [.init(role: .user, content: "Hi")]), settings: builtIn ? .builtIn : .endpoint(server.baseURL)) { events.append(event) }
            } catch { return (events, error as? ChatError) }
            return (events, nil)
        }
        #expect(try await outcome(300) == ([.text("Some text")], .contextTooLong))
        #expect(try await outcome(ChatTarget.maxTokens) == ([.text("Some text"), .cutOff], nil))
        // Another server may have a limit of its own.
        #expect(try await outcome(300, builtIn: false) == ([.text("Some text"), .cutOff], nil))
    }

    @Test func readsServersThatIgnoreStreaming() async throws {
        let server = try await LoopbackServer(.json(#"{"choices":[{"message":{"content":"<think>x</think>Whole"},"finish_reason":"stop"}]}"#))
        #expect(try await LiveChatService.test().answer(.endpoint(server.baseURL)) == "Whole")
    }

    @Test func reportsErrorsInsideTheStream() async throws {
        for text in [
            #"data: {"error":{"code":500,"message":"slot crashed"}}"#, "event: error\ndata: {\"message\":\"slot crashed\",\"code\":500}",
            #"error: {"code":500,"message":"slot crashed"}"#,
        ] {
            let server = try await LoopbackServer(.stream(delta("Some") + text + "\n\n"))
            var received = ""
            let failure = await error {
                for try await piece in LiveChatService.test().stream(.init(messages: []), settings: .endpoint(server.baseURL)) { received += piece }
            }
            #expect(received == "Some")
            #expect(failure as? ChatError == .server(status: 500, message: "slot crashed"), "\(text)")
        }
        let plain = try await LoopbackServer(.stream("event: error\ndata: it broke\n\n"))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(plain.baseURL)) } as? ChatError == .server(status: nil, message: "it broke"))
    }

    @Test(arguments: [
        (400, #"{"error":{"code":400,"message":"the request exceeds the available context size, try increasing it","type":"exceed_context_size_error"}}"#, ChatError.contextTooLong),
        (400, #"{"error":"Trying to keep the first 9000 tokens when context the overflows. However, the model is loaded with context length of only 4096 tokens"}"#, .contextTooLong),
        (404, #"{"error":{"message":"model \"m\" not found, try pulling it first","type":"api_error"}}"#, .modelNotFound("m")),
        (404, #"{"error":{"message":"No models loaded. Please load a model in the developer page.","type":"invalid_request_error","code":"model_not_found"}}"#, .modelNotFound("m")),
        (503, #"{"error":{"code":503,"message":"Loading model","type":"unavailable_error"}}"#, .modelLoading),
        (500, #"{"error":{"code":500,"message":"image input is not supported - hint: if this is unexpected, you may need to provide the mmproj"}}"#, .imagesUnsupported),
        (429, "", .rateLimited),
        (502, "<html>Bad gateway</html>", .server(status: 502, message: "")),
        (200, #"{"error":"Unexpected endpoint or method. (POST /chat/completions)"}"#, nil),
        (404, "404 page not found", nil),
        (401, "", nil),
        (302, "", nil),
    ] as [(Int, String, ChatError?)])
    func explainsServerErrors(status: Int, body: String, expected: ChatError?) async throws {
        let server = try await LoopbackServer(.json(body, status: status))
        let failure = await error { try await LiveChatService.test().answer(.endpoint(server.baseURL)) } as? ChatError
        let address = server.baseURL.absoluteString
        let fallback: ChatError = switch status {
        case 401: .endpointNeedsKey(address)
        case 302: .server(status: 302, message: "")
        default: .notAModelServer(address)
        }
        #expect(failure == expected ?? fallback)
    }

    @Test func explainsConnectionFailures() async throws {
        #expect(await error { try await LiveChatService.test().answer(.endpoint(URL(string: "http://127.0.0.1:1/v1")!)) } as? ChatError == .unreachable("http://127.0.0.1:1/v1"))
        let crash = try await LoopbackServer(.stream(delta("Some"), breaksOff: true))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(crash.baseURL)) } as? ChatError == .connectionLost)
        let web = try await LoopbackServer(.init(headers: ["Content-Type": "text/html"], pieces: [Data("<html></html>".utf8)]))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(web.baseURL)) } as? ChatError == .notAModelServer(web.baseURL.absoluteString))
        let redirect = try await LoopbackServer(.init(status: 307, headers: ["Location": web.baseURL.absoluteString]))
        #expect(await error { try await LiveChatService.test().answer(.endpoint(redirect.baseURL)) } as? ChatError == .server(status: 307, message: ""))
        #expect(web.requests.count == 1, "redirects are not followed")
    }

    @Test func tidiesTheAddress() throws {
        for address in [" http://localhost:1234/v1/ ", "localhost:1234/v1", "http://localhost:1234/v1/chat/completions"] {
            #expect(try ChatTarget.endpoint(address, model: "m").baseURL.absoluteString == "http://localhost:1234/v1")
        }
        #expect(try ChatTarget.endpoint("https://me:pw@host/v1", model: "m").name == "https://host/v1")
        for address in ["", "ftp://x", "http://", "not a url"] {
            #expect(throws: ChatError.self) { try ChatTarget.endpoint(address, model: "m") }
        }
    }

    @Test func secretsAreNeverSentUnencrypted() async throws {
        for address in ["http://me:pw@lab.example.org:8000/v1", "http://me@10.0.0.5/v1", "http://lab.example.org/v1?key=abc"] {
            let failure = await error { try await LiveChatService.test().answer(.endpoint(#require(URL(string: address)))) } as? ChatError
            guard case .insecureEndpoint(let name) = failure else { Issue.record("\(address): \(String(describing: failure))"); continue }
            #expect(!name.contains("pw") && !name.contains("abc"))
        }
        let elsewhere = try #require(URL(string: "http://models.example.org/v1beta"))
        #expect(throws: ChatError.insecureEndpoint("Gemini")) { try ChatTarget.gemini(baseURL: elsewhere, model: "m", key: "secret").testRequest() }
        #expect(throws: ChatError.insecureEndpoint("The built-in model")) { try ChatTarget.builtIn(baseURL: elsewhere, modelPath: "/m", key: "secret").testRequest() }
        // Plain http is fine without a secret, and with one when it stays on this Mac or is encrypted.
        for address in ["http://lab.example.org:8000/v1", "http://me:pw@127.0.0.1:8000/v1", "https://me:pw@lab.example.org/v1"] {
            #expect(throws: Never.self) { try ChatTarget.endpoint(address, model: "m").testRequest() }
        }
    }

    // MARK: Cancellation

    @Test func cancellingClosesTheConnection() async throws {
        let server = try await LoopbackServer(.stream(delta("first"), staysOpen: true))
        let (started, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await LiveChatService.test().stream(.init(messages: []), settings: .endpoint(server.baseURL)).reduce(into: "") { $0 += $1; signal.yield() }
        }
        for await _ in started { break }
        task.cancel()
        _ = await task.result
        #expect(await isClosed(server))
    }

    @Test func leavingTheLoopClosesTheConnection() async throws {
        let server = try await LoopbackServer(.stream(delta("first"), staysOpen: true))
        for try await _ in LiveChatService.test().stream(.init(messages: []), settings: .endpoint(server.baseURL)) { break }
        #expect(await isClosed(server))
    }

    @Test func cancellingATutorTurnClosesTheConnection() async throws {
        let server = try await LoopbackServer(.stream(delta("<response>Q"), staysOpen: true))
        let (started, signal) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await LiveChatService.test().tutorTurn(session(), settings: .endpoint(server.baseURL)) { _ in signal.yield() }
        }
        for await _ in started { break }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await isClosed(server))
    }

    private func isClosed(_ server: LoopbackServer) async -> Bool {
        for _ in 0..<200 where !server.closedByClient { try? await Task.sleep(for: .milliseconds(10)) }
        return server.closedByClient
    }

    // MARK: Built in

    @Test func builtInAsksTheEngineForAddressAndKeyEveryTime() async throws {
        let first = try await LoopbackServer(.stream(delta("one") + done))
        let second = try await LoopbackServer(.stream(delta("two") + done))
        let third = try await LoopbackServer(.json(#"{"data":[]}"#))
        let fourth = try await LoopbackServer(.stream(delta("four") + done))
        let engine = FakeEngine([(first.baseURL, "key-1"), (second.baseURL, "key-2"), (third.baseURL, "key-3"), (fourth.baseURL, nil)])
        let chat = LiveChatService.test(engine: engine)
        #expect(try await chat.answer(.builtIn) == "one")
        #expect(try await chat.answer(.builtIn) == "two")
        try await chat.testConnection(.builtIn)
        #expect(try await chat.answer(.builtIn) == "four")
        #expect(first.requests.first?.headers["authorization"] == "Bearer key-1")
        #expect(second.requests.first?.headers["authorization"] == "Bearer key-2")
        #expect(third.requests.first?.headers["authorization"] == "Bearer key-3")
        #expect(third.requests.first?.target == "/v1/models")
        #expect(try #require(fourth.requests.first).headers["authorization"] == nil)
        #expect(engine.paths.withLock { $0 } == Array(repeating: "/models/tiny.gguf", count: 4))
    }

    /// When it crashes, the connection closes as cleanly as after a whole answer.
    @Test func aBuiltInAnswerWithoutAnEndIsAFailure() async throws {
        let crashed = try await LoopbackServer(.stream(delta("Half an") + delta(" ans")))
        #expect(await error { try await LiveChatService.test(engine: FakeEngine([(crashed.baseURL, "k")])).answer(.builtIn) } as? ChatError == .builtInStopped)
        let unbroken = try await LoopbackServer(.stream(delta("Whole") + delta("", finish: "stop").trimmingCharacters(in: .newlines)))
        #expect(try await LiveChatService.test(engine: FakeEngine([(unbroken.baseURL, "k")])).answer(.builtIn) == "Whole")
    }

    @Test func builtInErrors() async throws {
        #expect(await error { try await LiveChatService.test().answer(AppSettings()) } as? ChatError == .noBuiltInModel)
        #expect(await error { try await LiveChatService.test().answer(.builtIn) } is NotImplemented, "the engine explains itself")
        let gone = FakeEngine([(URL(string: "http://127.0.0.1:1/v1")!, "k")])
        #expect(await error { try await LiveChatService.test(engine: gone).answer(.builtIn) } as? ChatError == .builtInStopped)
        let leaky = try await LoopbackServer(.json(#"{"error":{"message":"bad key-9"}}"#, status: 500))
        let engine = FakeEngine([(leaky.baseURL, "key-9")])
        #expect(await error { try await LiveChatService.test(engine: engine).answer(.builtIn) } as? ChatError == .server(status: 500, message: "bad •••"))
    }

    // MARK: Gemini

    private func gemini(_ json: String) -> String { "data: \(json)\r\n\r\n" }

    @Test func streamsFromGemini() async throws {
        let text = gemini(#"{"candidates":[{"content":{"parts":[{"text":"SECRET","thought":true}],"role":"model"},"finishReason":"STOP"}]}"#)
            + gemini(#"{"candidates":[{"content":{"parts":[{"text":"Hé"},{"text":"llo"}],"role":"model"}}]}"#)
            + gemini(#"{"candidates":[{"content":{"role":"model"},"finishReason":"STOP"}],"usageMetadata":{"totalTokenCount":3}}"#)
        let server = try await LoopbackServer(.stream(text, pieceSize: 7))
        #expect(try await LiveChatService.test(key: " AIza-key\n", gemini: server.origin.appending(path: "v1beta")).answer(.gemini) == "Héllo")
        let request = try #require(server.requests.first)
        #expect(request.target == "/v1beta/models/gemini-3.5-flash-lite:streamGenerateContent?alt=sse")
        #expect(request.headers["x-goog-api-key"] == "AIza-key")
    }

    @Test func explainsGeminiErrors() async throws {
        #expect(await error { try await LiveChatService.test().answer(.gemini) } as? ChatError == .missingGeminiKey)
        #expect(await error { try await LiveChatService.test(key: "a\nb").answer(.gemini) } as? ChatError == .invalidGeminiKey)
        let cases: [(Int, String, ChatError)] = [
            (400, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT","details":[{"reason":"API_KEY_INVALID"}]}}"#, .invalidGeminiKey),
            (400, #"{"error":{"code":400,"message":"Bad AIza-key field","status":"INVALID_ARGUMENT"}}"#, .server(status: 400, message: "Bad ••• field")),
            (400, #"[{"error":{"code":400,"message":"The input token count (2) exceeds the maximum number of tokens allowed (1).","status":"INVALID_ARGUMENT"}}]"#, .contextTooLong),
            (403, #"{"error":{"code":403,"message":"no","status":"PERMISSION_DENIED"}}"#, .permissionDenied),
            (404, #"{"error":{"code":404,"message":"models/x is not found","status":"NOT_FOUND"}}"#, .modelNotFound("gemini-3.5-flash-lite")),
            (429, #"{"error":{"code":429,"message":"quota","status":"RESOURCE_EXHAUSTED"}}"#, .rateLimited),
        ]
        for (status, body, expected) in cases {
            let server = try await LoopbackServer(.json(body, status: status))
            let chat = LiveChatService.test(key: "AIza-key", gemini: server.origin)
            #expect(await error { try await chat.answer(.gemini) } as? ChatError == expected)
        }
        for (body, expected) in [
            (#"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#, ChatError.outputLimitReached),
            (#"{"candidates":[{"finishReason":"SAFETY"}]}"#, .blocked),
            (#"{"promptFeedback":{"blockReason":"SAFETY"}}"#, .blocked),
            (#"{"candidates":[{"content":{"parts":[{"text":"The authors say"}]},"finishReason":"RECITATION"}]}"#, .blocked),
        ] {
            let server = try await LoopbackServer(.stream(gemini(body)))
            #expect(await error { try await LiveChatService.test(key: "k", gemini: server.origin).answer(.gemini) } as? ChatError == expected)
        }
    }

    @Test func noErrorShowsTheKey() async throws {
        let failure = await error { try await LiveChatService.test(key: "AIza-key").answer(.gemini) }
        #expect(failure as? ChatError == .geminiUnreachable)
        #expect(!String(reflecting: failure).contains("AIza"))
    }

    // MARK: Test connection

    @Test func testsEachProvider() async throws {
        let models = try await LoopbackServer(.json(#"{"object":"list","data":[]}"#))
        try await LiveChatService.test().testConnection(.endpoint(models.baseURL))
        #expect(models.requests.first?.target == "/v1/models")

        // A thinking model can spend all five tokens before any text, which the web app calls a failure.
        let gemini = try await LoopbackServer(.json(#"{"candidates":[{"finishReason":"MAX_TOKENS"}]}"#))
        try await LiveChatService.test(key: "k", gemini: gemini.origin).testConnection(.gemini)
        #expect(gemini.requests.first?.target == "/models/gemini-3.5-flash-lite:generateContent")

        let page = try await LoopbackServer(.init(headers: ["Content-Type": "text/html"], pieces: [Data("<html>".utf8)]))
        #expect(await error { try await LiveChatService.test().testConnection(.endpoint(page.baseURL)) } as? ChatError == .notAModelServer(page.baseURL.absoluteString))
        #expect(await error { try await LiveChatService.test().testConnection(.endpoint(URL(string: "http://127.0.0.1:1")!)) } as? ChatError == .unreachable("http://127.0.0.1:1"))
        #expect(await error { try await LiveChatService.test().testConnection(.gemini) } as? ChatError == .missingGeminiKey)
        #expect(await error { try await LiveChatService.test().testConnection(AppSettings()) } as? ChatError == .noBuiltInModel)
    }

    // MARK: Tutor

    private func session(_ phase: TutorSession.Phase = .evaluating, answered: Bool = true) -> TutorSession {
        TutorSession(phase: phase, scope: "", depth: .recall, chunks: ["c"], messages: [.init(role: .user, content: "An answer", isHidden: !answered)])
    }

    @Test func tutorStreamsOnlyTheResponse() async throws {
        let raw = "<evaluation>SECRET</evaluation>\n<response>What is b?</response>\n<status>CHUNK_MASTERED</status>"
        let server = try await LoopbackServer(.stream(raw.map { delta(String($0)) }.joined() + done))
        let partials = Mutex<[String]>([])
        let reply = try await LiveChatService.test().tutorTurn(session(), settings: .endpoint(server.baseURL)) { text in partials.withLock { $0.append(text) } }
        #expect(reply == TutorReply(content: "What is b?", evaluationState: "SECRET", status: .chunkMastered, raw: raw))
        let shown = partials.withLock { $0 }
        #expect(shown.count > 5 && shown.last == "What is b?")
        #expect(shown.allSatisfy { "What is b?".hasPrefix($0) })
    }

    /// BUG-58: the web app asked Gemini for the local model.
    @Test func theTutorAsksGeminiForTheGeminiModel() async throws {
        let server = try await LoopbackServer(.stream(gemini(#"{"candidates":[{"content":{"parts":[{"text":"<response>Q</response>"}]}}]}"#)))
        var settings = AppSettings.gemini
        settings.endpointModel = "local-model"
        #expect(try await LiveChatService.test(key: "k", gemini: server.origin).tutorTurn(session(), settings: settings) { _ in }.content == "Q")
        #expect(server.requests.first?.target == "/models/gemini-3.5-flash-lite:streamGenerateContent?alt=sse")
    }

    @Test func tutorIgnoresAStatusThatDoesNotFitThePhase() async throws {
        func status(_ status: String, _ session: TutorSession) async throws -> TutorReply.Status {
            let server = try await LoopbackServer(.stream(delta("<response>Q</response><status>\(status)</status>") + done))
            return try await LiveChatService.test().tutorTurn(session, settings: .endpoint(server.baseURL)) { _ in }.status
        }
        #expect(try await status("DIAGNOSTIC_COMPLETE", session(.diagnostic)) == .diagnosticComplete)
        #expect(try await status("CHUNK_MASTERED", session(.diagnostic)) == .continue)
        #expect(try await status("DIAGNOSTIC_COMPLETE", session()) == .continue)
        #expect(try await status("DIAGNOSTIC_COMPLETE", session(.diagnostic, answered: false)) == .continue)
        #expect(try await status("CHUNK_MASTERED", session(answered: false)) == .continue)
    }

    @Test func tutorExplainsAReplyWithNothingToShow() async throws {
        let server = try await LoopbackServer(.stream(delta("<evaluation>long", finish: "length") + done))
        #expect(await error { try await LiveChatService.test().tutorTurn(session(), settings: .endpoint(server.baseURL)) { _ in } } as? ChatError == .outputLimitReached)
    }
}
