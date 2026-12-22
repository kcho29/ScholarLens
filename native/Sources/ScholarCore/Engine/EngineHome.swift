import Foundation

/// Where the engine, its models and its bookkeeping live.
struct EngineHome: Sendable {
    let root: URL

    var engine: URL { root.appending(path: "Engine", directoryHint: .isDirectory) }
    var models: URL { root.appending(path: "Models", directoryHint: .isDirectory) }
    /// One record per child process, so a later launch can clean up after a crash.
    var processes: URL { root.appending(path: "Processes", directoryHint: .isDirectory) }

    static func standard(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> EngineHome {
        .init(root: FileLibraryStore.defaultRoot(environment: environment))
    }
}

/// A failure with a message written for the reader.
struct EngineError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
