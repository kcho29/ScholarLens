import Foundation

/// Where a request goes and how to phrase it there. Built afresh for every request, because the
/// built-in server's port and key change whenever it restarts.
struct ChatTarget: Sendable {
    enum Provider: Sendable, Hashable {
        case builtIn
        case endpoint
        case gemini(model: String)
    }

    static let temperature = 0.7
    /// The web app's 2,048 cut off most answers to broad requests, such as a summary of every section, which take a 9B
    /// model up to about 3,100. Added to the longest prompt, about 4,400, this still fits the smallest context, 8,192.
    static let maxTokens = 3584
    /// Gemini counts what it thinks towards the limit, and would otherwise stop before or in the middle of its answer.
    static let geminiThinking = 8192

    let provider: Provider
    let baseURL: URL
    let model: String
    /// The address without credentials, for messages.
    let name: String
    private let key: String?

    static func builtIn(baseURL: URL, modelPath: String, key: String?) -> ChatTarget {
        ChatTarget(provider: .builtIn, baseURL: baseURL, model: URL(filePath: modelPath).lastPathComponent, name: "The built-in model", key: key)
    }

    static func endpoint(_ address: String, model: String) throws -> ChatTarget {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        var text = address
        if !text.isEmpty, !text.contains("://") { text = "http://" + text }
        while text.hasSuffix("/") { text.removeLast() }
        if text.hasSuffix("/chat/completions") { text.removeLast("/chat/completions".count) }
        guard var parts = URLComponents(string: text), ["http", "https"].contains(parts.scheme?.lowercased()),
              parts.host?.isEmpty == false, let url = parts.url
        else { throw ChatError.invalidEndpoint(address) }
        parts.user = nil
        parts.password = nil
        let hasQuery = parts.query != nil
        parts.query = nil
        let name = parts.string ?? "The server"
        // Nothing but a key belongs in the query of a server address.
        if url.exposesPassword || (hasQuery && url.isUnsafeForSecrets) { throw ChatError.insecureEndpoint(name) }
        return ChatTarget(provider: .endpoint, baseURL: url, model: model.trimmingCharacters(in: .whitespacesAndNewlines), name: name, key: nil)
    }

    static func gemini(baseURL: URL, model: String, key: String?) throws -> ChatTarget {
        let key = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !key.isEmpty else { throw ChatError.missingGeminiKey }
        // Anything else could not be sent as a header.
        guard key.unicodeScalars.allSatisfy({ (0x21...0x7E).contains($0.value) }) else { throw ChatError.invalidGeminiKey }
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = trimmed.isEmpty ? AppSettings().geminiModel : trimmed
        return ChatTarget(provider: .gemini(model: model), baseURL: baseURL, model: model, name: "Gemini", key: key)
    }

    /// Removes the key, in case a server quotes it back.
    func redact(_ text: String) -> String {
        guard let key, !key.isEmpty else { return text }
        return text.replacingOccurrences(of: key, with: "•••")
    }

    // MARK: Requests

    func chatRequest(_ request: ChatRequest) throws -> URLRequest {
        let turns = Self.alternating(request.messages)
        let system = ChatPrompts.system(for: request.guidance, context: request.context)
        switch provider {
        case .builtIn, .endpoint:
            // Long: a local model may need minutes to read a paper before its first word.
            return try post(
                baseURL.appending(path: "chat/completions"), timeout: 900,
                body: OpenAIBody(model: model, messages: Self.openAIMessages(turns, system: system, image: request.image))
            )
        case .gemini:
            return try post(
                geminiURL("streamGenerateContent").appending(queryItems: [.init(name: "alt", value: "sse")]), timeout: 300,
                body: GeminiBody(
                    contents: Self.geminiContents(turns, image: request.image),
                    systemInstruction: .init(parts: [.init(text: system)], role: "user"),
                    generationConfig: .init(temperature: Self.temperature, maxOutputTokens: Self.maxTokens + Self.geminiThinking)
                )
            )
        }
    }

    func testRequest() throws -> URLRequest {
        switch provider {
        case .builtIn, .endpoint:
            return try authorized(URLRequest(url: baseURL.appending(path: "models"), timeoutInterval: 15))
        case .gemini:
            return try post(
                geminiURL("generateContent"), timeout: 30,
                body: GeminiBody(contents: [.init(parts: [.init(text: "Hi")], role: "user")], generationConfig: .init(maxOutputTokens: 5))
            )
        }
    }

    private func geminiURL(_ method: String) -> URL {
        baseURL.appending(path: (model.contains("/") ? model : "models/" + model) + ":" + method)
    }

    private func post(_ url: URL, timeout: TimeInterval, body: some Encodable) throws -> URLRequest {
        var request = try authorized(URLRequest(url: url, timeoutInterval: timeout))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// Keys travel in headers, never the query string: URLs end up in logs and error messages.
    private func authorized(_ request: URLRequest) throws -> URLRequest {
        guard let key else { return request }
        guard request.url?.isUnsafeForSecrets == false else { throw ChatError.insecureEndpoint(name) }
        var request = request
        if case .gemini = provider {
            request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        } else {
            request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        }
        return request
    }

    // MARK: Messages

    private struct Turn {
        var role: ChatMessage.Role
        var content: String
    }

    /// Strict chat templates reject two messages in a row from the same side.
    private static func alternating(_ messages: [ChatMessage]) -> [Turn] {
        messages.reduce(into: []) { turns, message in
            if turns.last?.role == message.role {
                turns[turns.count - 1].content += "\n\n" + message.content
            } else {
                turns.append(Turn(role: message.role, content: message.content))
            }
        }
    }

    /// The system prompt goes inside the first user message: some templates have no system role.
    private static func openAIMessages(_ turns: [Turn], system: String, image: Data?) -> [OpenAIBody.Message] {
        let wrapped = "[System Instructions / Context]\n\(system)\n\n[End System]"
        let imageIndex = image == nil ? nil : turns.lastIndex { $0.role == .user }
        var messages = turns.enumerated().map { index, turn in
            let prefix = index == 0 && turn.role == .user ? wrapped + "\n\n" : ""
            guard index == imageIndex, let image else {
                return OpenAIBody.Message(role: turn.role.rawValue, content: .text(prefix + turn.content))
            }
            let url = "data:\(mimeType(of: image));base64,\(image.base64EncodedString())"
            var parts = [OpenAIBody.Part.image(url), .text(turn.content)]
            if !prefix.isEmpty { parts.insert(.text(prefix), at: 0) }
            return OpenAIBody.Message(role: turn.role.rawValue, content: .parts(parts))
        }
        if turns.first?.role != .user {
            messages.insert(.init(role: "user", content: .text(wrapped)), at: 0)
        }
        return messages
    }

    private static func geminiContents(_ turns: [Turn], image: Data?) -> [GeminiBody.Content] {
        let imageIndex = image == nil ? nil : turns.lastIndex { $0.role == .user }
        return turns.enumerated().map { index, turn in
            var parts = [GeminiBody.Part(text: turn.content)]
            if index == imageIndex, let image {
                parts.insert(.init(inlineData: .init(mimeType: mimeType(of: image), data: image.base64EncodedString())), at: 0)
            }
            return .init(parts: parts, role: turn.role == .assistant ? "model" : "user")
        }
    }

    private static func mimeType(of image: Data) -> String {
        image.starts(with: [0xFF, 0xD8, 0xFF]) ? "image/jpeg" : "image/png"
    }
}

private struct OpenAIBody: Encodable {
    struct Message: Encodable {
        var role: String
        var content: Content
    }

    enum Content: Encodable {
        case text(String)
        case parts([Part])

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .text(let text): try container.encode(text)
            case .parts(let parts): try container.encode(parts)
            }
        }
    }

    struct Part: Encodable {
        struct ImageURL: Encodable { var url: String }
        var type: String
        var text: String?
        var image_url: ImageURL?
        static func text(_ text: String) -> Part { .init(type: "text", text: text) }
        static func image(_ url: String) -> Part { .init(type: "image_url", image_url: .init(url: url)) }
    }

    var model: String
    var messages: [Message]
    var stream = true
    var temperature = ChatTarget.temperature
    var max_tokens = ChatTarget.maxTokens
}

private struct GeminiBody: Encodable {
    struct Blob: Encodable { var mimeType, data: String }
    struct Part: Encodable {
        var text: String?
        var inlineData: Blob?
    }
    struct Content: Encodable {
        var parts: [Part]
        var role: String
    }
    struct Config: Encodable {
        var temperature: Double?
        var maxOutputTokens: Int
    }

    var contents: [Content]
    var systemInstruction: Content?
    var generationConfig: Config
}
