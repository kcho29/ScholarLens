import Foundation

/// Everything that can go wrong with a model, worded for the person reading the paper.
public enum ChatError: LocalizedError, Sendable, Hashable {
    case noBuiltInModel
    case builtInStopped
    case invalidEndpoint(String)
    case unreachable(String)
    case insecureEndpoint(String)
    case notAModelServer(String)
    case modelNotFound(String)
    case modelLoading
    case missingGeminiKey
    case invalidGeminiKey
    case permissionDenied
    case endpointNeedsKey(String)
    case rateLimited
    case contextTooLong
    case imagesUnsupported
    case outputLimitReached
    case emptyAnswer
    case blocked
    case geminiUnreachable
    case offline
    case timedOut
    case connectionLost
    case server(status: Int?, message: String)

    public var errorDescription: String? {
        switch self {
        case .noBuiltInModel:
            "No built-in model is chosen. Pick or download one in Settings."
        case .builtInStopped:
            "The built-in model stopped responding. Try again. If it keeps happening, choose a smaller model in Settings."
        case .invalidEndpoint(let address):
            address.isEmpty
                ? "No server address is set. Enter one in Settings, such as http://127.0.0.1:1234/v1."
                : "“\(address)” is not a valid server address. Enter one in Settings, such as http://127.0.0.1:1234/v1."
        case .unreachable(let address):
            "Can’t connect to \(address). Make sure LM Studio, Ollama or your server is running, and that the address in Settings is right."
        case .insecureEndpoint(let address):
            "The connection to \(address) is not encrypted, so the password or key in the address was not sent. Use an https address, or reach the server through the SSH tunnel in Settings."
        case .notAModelServer(let address):
            "\(address) answered, but not like a model server. Check the address in Settings. It usually ends in /v1."
        case .modelNotFound(let model):
            "The model “\(model)” is not available. Check the model name in Settings, and that the model is downloaded or loaded on the server."
        case .modelLoading:
            "The model is still loading. Wait a moment and try again."
        case .missingGeminiKey:
            "Gemini needs an API key. Add one in Settings."
        case .invalidGeminiKey:
            "Gemini did not accept the API key. Check it in Settings."
        case .permissionDenied:
            "This Gemini API key does not have permission to use the model. Check the key’s access in Google AI Studio."
        case .endpointNeedsKey(let address):
            "\(address) refused the request because it requires a sign-in or API key. Turn that off on the server, or use a different one."
        case .rateLimited:
            "The rate limit was reached. Wait a moment and try again."
        case .contextTooLong:
            "The document and conversation are too long for this model. Clear the chat, select fewer sections, or use a model with a larger context."
        case .imagesUnsupported:
            "This model can’t read images. Choose a vision model in Settings."
        case .outputLimitReached:
            "The model used its whole output limit before writing an answer, probably on reasoning. Ask something narrower, or choose a model that reasons less."
        case .emptyAnswer:
            "The model returned an empty answer. Try again, or choose another model in Settings."
        case .blocked:
            "The service’s safety filters blocked this answer. Rephrase the question or choose a different passage."
        case .geminiUnreachable:
            "Can’t reach Gemini. Check your internet connection and try again."
        case .offline:
            "You’re offline. Connect to the internet and try again."
        case .timedOut:
            "The model took too long to respond. Try again, or choose a smaller model."
        case .connectionLost:
            "The connection closed before the answer finished. Check that the server is still running and try again."
        case .server(let status, let message):
            switch (status, message.isEmpty) {
            case (let status?, true): "The model server reported an error (\(status)). Try again in a moment."
            case (let status?, false): "The model server reported an error (\(status)): \(message)"
            case (nil, true): "The model server reported an error. Try again in a moment."
            case (nil, false): "The model server reported an error: \(message)"
            }
        }
    }
}

/// An error body, from either API, reduced to what classification needs.
struct ServerFailure {
    var status: Int?
    var message = ""
    var codes = ""

    /// Nil when the object does not describe an error.
    init?(_ object: [String: Any], status: Int? = nil) {
        guard let error = object["error"], !(error is NSNull) else { return nil }
        self.status = status
        if let error = error as? [String: Any] {
            message = error["message"] as? String ?? ""
            self.status = status ?? error["code"] as? Int
            let reasons = (error["details"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
            codes = ([error["code"] as? String, error["type"] as? String, error["status"] as? String].compactMap { $0 } + reasons)
                .joined(separator: " ")
        } else {
            message = error as? String ?? ""
        }
    }

    init(body: Data, status: Int) {
        // Google wraps errors in an array on some routes.
        let json = try? JSONSerialization.jsonObject(with: body)
        if let object = json as? [String: Any] ?? (json as? [[String: Any]])?.first {
            if let failure = ServerFailure(object, status: status) {
                self = failure
                return
            }
            message = object["message"] as? String ?? object["detail"] as? String ?? ""
        } else {
            let text = String(decoding: body, as: UTF8.self)
            message = text.range(of: "<html|<!doctype", options: [.regularExpression, .caseInsensitive]) == nil ? text : ""
        }
        self.status = status
    }

    func error(for target: ChatTarget) -> ChatError {
        let text = (message + " " + codes).lowercased()
        func mentions(_ phrases: String...) -> Bool { phrases.contains { text.contains($0) } }

        if mentions("context length", "context_length", "context size", "context_size", "context window", "maximum context", "n_ctx", "n_keep", "exceeds the maximum number of tokens", "prompt is too long") {
            return .contextTooLong
        }
        if mentions("mmproj", "image input", "does not support image", "not support images", "not a multimodal", "vision add-on") {
            return .imagesUnsupported
        }
        if case .gemini(let model) = target.provider {
            if mentions("api_key_invalid", "api key not valid", "api key expired", "reported as leaked") || status == 401 { return .invalidGeminiKey }
            if status == 403 || mentions("permission_denied") { return .permissionDenied }
            if status == 404 { return .modelNotFound(model) }
        } else {
            if status == 401 || status == 403 { return target.provider == .builtIn ? .builtInStopped : .endpointNeedsKey(target.name) }
            if mentions("loading model") { return .modelLoading }
            if mentions("model"), mentions("not found", "does not exist", "not loaded", "no models loaded", "not_found", "invalid model", "failed to load") {
                return .modelNotFound(target.model)
            }
            if status == 404 || status == 405 || mentions("unexpected endpoint") { return .notAModelServer(target.name) }
        }
        if status == 429 || mentions("resource_exhausted", "rate limit") { return .rateLimited }
        return .server(status: status, message: target.redact(String(message.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))))
    }
}
