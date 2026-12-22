import Foundation

public struct ChatRequest: Sendable {
    public enum Guidance: Sendable, Hashable {
        /// No position awareness.
        case open
        /// Spoiler Guard: stay within what the reader has seen.
        case guarded(page: Int, of: Int)
        /// Spoiler Guard, but general knowledge is allowed for the definition.
        case definition(page: Int, of: Int)
    }

    public var messages: [ChatMessage]
    public var context: String
    public var guidance: Guidance
    /// PNG or JPEG, attached to the last user message.
    public var image: Data?

    public init(messages: [ChatMessage], context: String = "", guidance: Guidance = .open, image: Data? = nil) {
        self.messages = messages
        self.context = context
        self.guidance = guidance
        self.image = image
    }
}

public struct TutorReply: Sendable, Hashable {
    public enum Status: String, Sendable {
        case `continue` = "CONTINUE", chunkMastered = "CHUNK_MASTERED", diagnosticComplete = "DIAGNOSTIC_COMPLETE"
    }

    public var content: String
    public var evaluationState: String
    public var status: Status
    /// The whole reply, tags included. Keep it in `ChatMessage.raw`; never show it.
    public var raw: String
    /// The model stopped at its length limit.
    public var isCutOff: Bool
    public init(content: String, evaluationState: String, status: Status, raw: String = "", isCutOff: Bool = false) {
        self.content = content
        self.evaluationState = evaluationState
        self.status = status
        self.raw = raw
        self.isCutOff = isCutOff
    }
}

/// One step of an answer as it arrives.
public enum ChatEvent: Sendable, Hashable {
    case text(String)
    /// The whole answer so far, for sources that report it that way, such as the tutor.
    case replace(String)
    /// The model stopped at its length limit, so the answer is incomplete.
    case cutOff
}

public protocol ChatService: Sendable {
    /// Like `stream`, and also reports an answer that was cut off.
    func events(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<ChatEvent, Error>
    /// Yields text deltas. Cancelling the consuming task stops the request.
    func stream(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<String, Error>
    /// `onPartial` receives the visible reply so far, never the hidden evaluation.
    func tutorTurn(_ session: TutorSession, settings: AppSettings, onPartial: @escaping @Sendable (String) -> Void) async throws -> TutorReply
    /// Throws with a message worth showing when the provider is unreachable.
    func testConnection(_ settings: AppSettings) async throws
}

extension ChatService {
    public func events(_ request: ChatRequest, settings: AppSettings) -> AsyncThrowingStream<ChatEvent, Error> {
        let deltas = stream(request, settings: settings)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await delta in deltas { continuation.yield(.text(delta)) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

public enum EngineState: Sendable, Hashable {
    case notInstalled
    case installing(progress: Double)
    case stopped
    case starting
    case running(baseURL: URL, modelPath: String)
    case failed(String)
}

public struct LocalModel: Identifiable, Sendable, Hashable {
    public enum Source: Sendable, Hashable { case scholarLens, lmStudio, other }
    public var id: String { path }
    public var path: String
    public var name: String
    public var bytes: Int64
    /// Companion vision file; nil means the model cannot read images.
    public var projectorPath: String?
    public var source: Source
    public init(path: String, name: String, bytes: Int64, projectorPath: String? = nil, source: Source) {
        self.path = path
        self.name = name
        self.bytes = bytes
        self.projectorPath = projectorPath
        self.source = source
    }
}

public struct DownloadableModel: Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var summary: String
    public var url: URL
    public var projectorURL: URL?
    public var bytes: Int64
    public init(id: String, name: String, summary: String, url: URL, projectorURL: URL? = nil, bytes: Int64) {
        self.id = id
        self.name = name
        self.summary = summary
        self.url = url
        self.projectorURL = projectorURL
        self.bytes = bytes
    }
}

public protocol ModelEngine: Sendable {
    /// Emits the current state immediately, then every change.
    func states() -> AsyncStream<EngineState>
    func install() async throws
    /// Starts the server if needed and returns its OpenAI-compatible base URL (ending in /v1).
    func ensureRunning(modelPath: String) async throws -> URL
    /// Bearer token the running server requires, or nil if it needs none. Changes when the server restarts,
    /// so ask after each `ensureRunning`.
    func apiKey() async -> String?
    func stop() async
    func installedModels() async -> [LocalModel]
    func catalog() -> [DownloadableModel]
    /// Yields progress from 0 to 1. Cancelling keeps the partial file so it can resume.
    func download(_ model: DownloadableModel) -> AsyncThrowingStream<Double, Error>
    /// Only removes models ScholarLens downloaded.
    func delete(_ model: LocalModel) async throws
}

extension ModelEngine {
    public func apiKey() async -> String? { nil }
}

public enum TunnelState: Sendable, Hashable {
    case disconnected, connecting, connected(localPort: Int), failed(String)
}

public protocol TunnelService: Sendable {
    func states() -> AsyncStream<TunnelState>
    func connect(_ settings: TunnelSettings) async throws
    func disconnect() async
}
