import Foundation
import Synchronization
@testable import ScholarCore

struct FakeSecrets: SecretStore {
    var key: String?
    func geminiKey() -> String? { key }
    func setGeminiKey(_ key: String?) throws {}
}

/// Hands out a new address and key on each call, like a server that restarted.
final class FakeEngine: ModelEngine {
    private let servers: Mutex<[(URL, String?)]>
    private let key = Mutex<String?>(nil)
    let paths = Mutex<[String]>([])

    init(_ servers: [(URL, String?)]) { self.servers = Mutex(servers) }

    func ensureRunning(modelPath: String) async throws -> URL {
        paths.withLock { $0.append(modelPath) }
        let (url, key) = try servers.withLock { servers in
            guard !servers.isEmpty else { throw NotImplemented("Engine") }
            return servers.removeFirst()
        }
        self.key.withLock { $0 = key }
        return url
    }
    func apiKey() async -> String? { key.withLock { $0 } }

    func states() -> AsyncStream<EngineState> { .init { $0.finish() } }
    func install() async throws {}
    func stop() async {}
    func installedModels() async -> [LocalModel] { [] }
    func catalog() -> [DownloadableModel] { [] }
    func download(_ model: DownloadableModel) -> AsyncThrowingStream<Double, Error> { .init { $0.finish() } }
    func delete(_ model: LocalModel) async throws {}
}

extension LiveChatService {
    static func test(engine: any ModelEngine = StubEngine(), key: String? = nil, gemini: URL? = nil) -> LiveChatService {
        LiveChatService(engine: engine, secrets: FakeSecrets(key: key), configuration: .ephemeral, geminiBaseURL: gemini ?? URL(string: "http://127.0.0.1:1")!)
    }

    func answer(_ settings: AppSettings) async throws -> String {
        try await stream(.init(messages: [.init(role: .user, content: "Hi")]), settings: settings).reduce(into: "") { $0 += $1 }
    }
}

extension AppSettings {
    static func endpoint(_ url: URL, model: String = "m") -> AppSettings {
        var settings = AppSettings()
        settings.provider = .endpoint
        settings.endpoint = url.absoluteString
        settings.endpointModel = model
        return settings
    }
    static var gemini: AppSettings {
        var settings = AppSettings()
        settings.provider = .gemini
        return settings
    }
    static var builtIn: AppSettings {
        var settings = AppSettings()
        settings.builtInModelPath = "/models/tiny.gguf"
        return settings
    }
}

/// One OpenAI-style event.
func delta(_ text: String, finish: String? = nil, field: String = "content") -> String {
    let object: [String: Any] = ["choices": [["delta": [field: text], "finish_reason": finish ?? NSNull()] as [String: Any]]]
    return "data: " + String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self) + "\n\n"
}

func error(from body: () async throws -> some Any) async -> (any Error)? {
    do { _ = try await body(); return nil } catch { return error }
}
