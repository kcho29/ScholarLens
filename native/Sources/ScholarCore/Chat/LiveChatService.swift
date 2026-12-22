import Foundation

public struct LiveChatService: ChatService {
    private let engine: any ModelEngine
    private let secrets: any SecretStore
    private let session: URLSession
    private let geminiBaseURL: URL

    public init(engine: any ModelEngine, secrets: any SecretStore) {
        self.init(engine: engine, secrets: secrets, configuration: .ephemeral)
    }

    init(engine: any ModelEngine, secrets: any SecretStore, configuration: URLSessionConfiguration, geminiBaseURL: URL = URL(string: "https://generativelanguage.googleapis.com/v1beta")!) {
        self.engine = engine
        self.secrets = secrets
        self.geminiBaseURL = geminiBaseURL
        configuration.urlCache = nil
        configuration.httpShouldSetCookies = false
        session = URLSession(configuration: configuration, delegate: RedirectRefuser(), delegateQueue: nil)
    }

    public func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error> {
        answer(request, settings: settings, event: { if case .text(let text) = $0 { text } else { nil } })
    }

    public func events(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<ChatEvent, Error> {
        answer(request, settings: settings, event: { $0 })
    }

    private func answer<Element: Sendable>(_ request: ChatRequest, settings: AppSettings, event: @escaping @Sendable (ChatEvent) -> Element?) -> AsyncThrowingStream<Element, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var stray = StrayReasoning()
                    let result = try await run(request, settings: settings) { text in
                        if let element = event(stray.append(text)) { continuation.yield(element) }
                    }
                    if result.isEmpty { throw result.emptyError }
                    // What arrived stays on screen, but must not pass for a whole answer.
                    if result.wasBlocked { throw ChatError.blocked }
                    if result.hitLimit, let element = event(.cutOff) { continuation.yield(element) }
                    continuation.finish()
                } catch {
                    // Stopping on purpose is not a failure.
                    continuation.finish(throwing: Self.isCancellation(error) ? nil : error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply {
        do {
            return try await tutorTurn(TutorTurn(session), settings: settings, onPartial: onPartial)
        } catch ChatError.contextTooLong {
            // Its last question and the answer are the least it needs.
            return try await tutorTurn(TutorTurn(session, history: 2), settings: settings, onPartial: onPartial)
        }
    }

    private func tutorTurn(_ turn: TutorTurn, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply {
        var parser = TutorReplyParser()
        do {
            let result = try await run(turn.request, settings: settings) { delta in
                if let visible = parser.append(delta) { onPartial(visible) }
            }
            var reply = parser.finish()
            reply.status = turn.status(of: reply)
            reply.isCutOff = result.hitLimit || result.wasBlocked
            if reply.content.isEmpty, reply.status == .continue { throw result.emptyError }
            if !reply.content.isEmpty { onPartial(reply.content) }
            return reply
        } catch where Self.isCancellation(error) {
            throw CancellationError()
        }
    }

    public func testConnection(_ settings: AppSettings) async throws {
        let target = try await target(for: settings)
        do {
            let (data, response) = try await session.data(for: target.testRequest())
            try Self.check(response, body: data, target: target)
            let json = try? JSONSerialization.jsonObject(with: data)
            if let failure = (json as? [String: Any]).flatMap({ ServerFailure($0) }) { throw failure.error(for: target) }
            guard json != nil else { throw ChatError.notAModelServer(target.name) }
        } catch {
            throw Self.explain(error, target: target, hasStarted: false)
        }
    }

    // MARK: Streaming

    private struct RunResult {
        var isEmpty = true
        var hitLimit = false
        var isOutOfRoom = false
        var wasBlocked = false

        var emptyError: ChatError {
            wasBlocked ? .blocked : hitLimit ? .outputLimitReached : .emptyAnswer
        }
    }

    private func target(for settings: AppSettings) async throws -> ChatTarget {
        switch settings.provider {
        case .builtIn:
            guard let path = settings.builtInModelPath, !path.isEmpty else { throw ChatError.noBuiltInModel }
            let baseURL = try await engine.ensureRunning(modelPath: path)
            return .builtIn(baseURL: baseURL, modelPath: path, key: await engine.apiKey())
        case .endpoint:
            return try .endpoint(settings.endpoint, model: settings.endpointModel)
        case .gemini:
            return try .gemini(baseURL: geminiBaseURL, model: settings.geminiModel, key: secrets.geminiKey())
        }
    }

    private func run(_ request: ChatRequest, settings: AppSettings, emit: (String) -> Void) async throws -> RunResult {
        let target = try await target(for: settings)
        try Task.checkCancellation()
        var result = RunResult()
        var filter = ReasoningFilter()

        func show(_ text: String) {
            guard !text.isEmpty else { return }
            if result.isEmpty { result.isEmpty = text.allSatisfy(\.isWhitespace) }
            emit(text)
        }
        func handle(_ object: [String: Any]) throws -> Bool {
            let chunk = try Chunk(object, target: target)
            show(filter.append(chunk.text))
            if chunk.hitLimit { result.hitLimit = true }
            if chunk.isOutOfRoom { result.isOutOfRoom = true }
            if chunk.wasBlocked { result.wasBlocked = true }
            return chunk.isLast
        }

        do {
            let (bytes, response) = try await session.bytes(for: target.chatRequest(request))
            defer { bytes.task.cancel() }

            let status = (response as? HTTPURLResponse)?.statusCode ?? 200
            let type = response.mimeType?.lowercased() ?? ""
            if !(200..<300).contains(status) || type.contains("json") || type.contains("html") {
                // Not a stream: an error, or a server that ignores `stream` and answers in one piece.
                var body = Data()
                for try await byte in bytes.prefix(4 << 20) { body.append(byte) }
                try Self.check(response, body: body, target: target)
                guard let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                    throw ChatError.notAModelServer(target.name)
                }
                _ = try handle(object)
            } else {
                var parser = ServerSentEventParser()
                var sawEvent = false
                var isDone = false
                for try await byte in bytes {
                    guard let event = parser.append(byte) else { continue }
                    sawEvent = true
                    isDone = try event.isEnd || Self.object(in: event, target: target).map(handle) ?? false
                    if isDone { break }
                }
                if !isDone, let event = parser.finish() {
                    sawEvent = true
                    isDone = try event.isEnd || Self.object(in: event, target: target).map(handle) ?? false
                }
                try Task.checkCancellation()
                if !sawEvent { throw ChatError.notAModelServer(target.name) }
                // When our server crashes, the connection closes as if the answer were complete. Other servers may
                // not say when they are done.
                if !isDone, target.provider == .builtIn { throw ChatError.builtInStopped }
            }
            show(filter.finish())
            if result.isOutOfRoom { throw ChatError.contextTooLong }
            return result
        } catch {
            throw Self.explain(error, target: target, hasStarted: !result.isEmpty)
        }
    }

    /// Nil for a mangled chunk, which is skipped as on the web, unless it is the server explaining a failure.
    private static func object(in event: ServerSentEventParser.Event, target: ChatTarget) throws -> [String: Any]? {
        let object = try? JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any]
        guard event.name == "error", object?["error"] == nil else { return object }
        throw ServerFailure(["error": object ?? event.data])?.error(for: target) ?? ChatError.server(status: nil, message: "")
    }

    /// What one piece of either API's answer says.
    private struct Chunk {
        var text = ""
        var hitLimit = false
        /// The conversation filled the model's context before the answer reached its own limit.
        var isOutOfRoom = false
        var wasBlocked = false
        var isLast = false

        init(_ object: [String: Any], target: ChatTarget) throws {
            if let failure = ServerFailure(object) { throw failure.error(for: target) }

            if case .gemini = target.provider {
                let candidate = (object["candidates"] as? [[String: Any]])?.first
                let parts = (candidate?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
                text = parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined()
                let reason = candidate?["finishReason"] as? String ?? ""
                hitLimit = reason == "MAX_TOKENS"
                wasBlocked = ["SAFETY", "RECITATION", "BLOCKLIST", "PROHIBITED_CONTENT", "SPII"].contains(reason)
                    || (object["promptFeedback"] as? [String: Any])?["blockReason"] is String
                // Some models report a finish reason on every chunk, so wait for the stream to close.
                return
            }

            guard let choice = (object["choices"] as? [[String: Any]])?.first else { return }
            // `reasoning_content` is deliberately ignored.
            let message = choice["delta"] as? [String: Any] ?? choice["message"] as? [String: Any]
            text = message?["content"] as? String ?? ""
            let reason = choice["finish_reason"] as? String ?? ""
            hitLimit = reason == "length"
            wasBlocked = reason == "content_filter"
            // Only our own server is known to have no other limit.
            if hitLimit, target.provider == .builtIn, let written = (object["timings"] as? [String: Any])?["predicted_n"] as? Int {
                isOutOfRoom = written < ChatTarget.maxTokens
            }
            // Not every server sends [DONE] or closes the connection.
            isLast = !reason.isEmpty
        }
    }

    // MARK: Errors

    private static func check(_ response: URLResponse, body: Data, target: ChatTarget) throws {
        guard let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) else { return }
        throw ServerFailure(body: body, status: status).error(for: target)
    }

    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }

    /// Leaves our own errors and cancellation alone.
    private static func explain(_ error: Error, target: ChatTarget, hasStarted: Bool) -> Error {
        guard let error = error as? URLError, error.code != .cancelled else { return error }
        switch error.code {
        case .timedOut:
            return ChatError.timedOut
        case .notConnectedToInternet where target.provider != .builtIn:
            return ChatError.offline
        default:
            break
        }
        if target.provider == .builtIn { return ChatError.builtInStopped }
        if hasStarted || error.code == .networkConnectionLost { return ChatError.connectionLost }
        return target.provider == .endpoint ? ChatError.unreachable(target.name) : ChatError.geminiUnreachable
    }
}

extension ServerSentEventParser.Event {
    var isEnd: Bool { data.trimmingCharacters(in: .whitespaces) == "[DONE]" }
}

/// A redirect would resend the Gemini key to another host, or turn a POST into a GET.
private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest) async -> URLRequest? { nil }
}
