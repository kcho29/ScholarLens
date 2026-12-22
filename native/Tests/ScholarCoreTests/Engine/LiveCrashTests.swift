import Foundation
import Testing
@testable import ScholarCore

private let live = ProcessInfo.processInfo.environment

/// MAC-06 and PROV-16 with a real model, only when asked:
/// `SCHOLARLENS_HOME=$(mktemp -d) SCHOLARLENS_LIVE_MODEL=/path/to/model.gguf swift test --filter LiveCrashTests`
@Suite(.enabled(if: live["SCHOLARLENS_LIVE_MODEL"] != nil && live["SCHOLARLENS_HOME"] != nil))
struct LiveCrashTests {
    @Test func theNextQuestionStartsACrashedEngineAgain() async throws {
        let engine = LlamaEngine(), chat = LiveChatService(engine: engine, secrets: InMemoryStore())
        try await engine.install()
        var settings = AppSettings()
        settings.builtInModelPath = live["SCHOLARLENS_LIVE_MODEL"]
        func ask(_ question: String = "Reply with the word ZEBRAFISH and nothing else.", onText: () throws -> Void = {}) async throws -> String {
            var answer = ""
            let request = ChatRequest(messages: [ChatMessage(role: .user, content: question)], context: "")
            for try await delta in chat.stream(request, settings: settings) {
                if answer.isEmpty { try onText() }
                answer += delta
            }
            return answer
        }
        #expect(try await ask().contains("ZEBRAFISH"))

        await #expect(throws: ChatError.builtInStopped) {
            _ = try await ask("Write 500 words about zebrafish.") {
                let kill = Process()
                kill.executableURL = URL(filePath: "/usr/bin/pkill")
                kill.arguments = ["-KILL", "-P", "\(getpid())", "llama-server"]
                try kill.run()
                kill.waitUntilExit()
                #expect(kill.terminationStatus == 0)
            }
        }
        #expect(try await ask().contains("ZEBRAFISH"))
        await engine.stop()

        let root = FileLibraryStore.defaultRoot(environment: live)
        let logs = try FileManager.default.subpathsOfDirectory(atPath: root.path).filter { $0.hasSuffix(".log") }
        for log in logs {
            #expect(try !String(contentsOf: root.appending(path: log), encoding: .utf8).contains("ZEBRAFISH"), "\(log) holds a question or an answer")
        }
        #expect(!logs.isEmpty)
    }
}
