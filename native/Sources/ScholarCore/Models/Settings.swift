import Foundation

public enum ModelProvider: String, Codable, Sendable, CaseIterable {
    /// llama-server, run by the app.
    case builtIn
    /// LM Studio, Ollama, vLLM or any other OpenAI-compatible server.
    case endpoint
    case gemini
}

public enum Appearance: String, Codable, Sendable, CaseIterable { case system, light, dark }

public struct TunnelSettings: Codable, Sendable, Hashable {
    public var isEnabled = false
    public var host = ""
    public var user = ""
    public var port = 22
    public var keyPath = "~/.ssh/id_ed25519"
    public var remotePort = 8000
    public var localPort = 8000
    public init() {}
}

/// Which Gemini model to ask for.
public enum GeminiModel {
    /// Google turned these off on 1 December 2026 and answers with the ones they map to.
    private static let retired = ["gemini-2.5-flash": "gemini-3.5-flash-lite", "gemini-2.5-pro": "gemini-3.8-flash"]

    public static func current(_ model: String) -> String { retired[model] ?? model }
}

/// Persisted preferences. The Gemini key is deliberately absent: it lives in the Keychain.
public struct AppSettings: Codable, Sendable, Hashable {
    public var provider: ModelProvider = .builtIn
    /// Path of the GGUF file the built-in engine loads.
    public var builtInModelPath: String?
    public var endpoint = "http://127.0.0.1:1234/v1"
    public var endpointModel = "local-model"
    public var geminiModel = "gemini-3.5-flash-lite"
    public var spoilerGuardInProjectChat = true
    public var appearance: Appearance = .system
    public var tunnel = TunnelSettings()
    public init() {}
}
