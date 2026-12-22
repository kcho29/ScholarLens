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

/// Persisted preferences. The Gemini key is deliberately absent: it lives in the Keychain.
public struct AppSettings: Codable, Sendable, Hashable {
    public var provider: ModelProvider = .builtIn
    /// Path of the GGUF file the built-in engine loads.
    public var builtInModelPath: String?
    public var endpoint = "http://127.0.0.1:1234/v1"
    public var endpointModel = "local-model"
    public var geminiModel = "gemini-2.5-flash"
    public var spoilerGuardInProjectChat = true
    public var appearance: Appearance = .system
    public var tunnel = TunnelSettings()
    public init() {}
}
