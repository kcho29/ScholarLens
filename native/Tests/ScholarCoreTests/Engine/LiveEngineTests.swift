import AppKit
import Testing
@testable import ScholarCore

private let live = ProcessInfo.processInfo.environment

/// Uses the network and a real model, so it only runs when asked:
/// SCHOLARLENS_HOME=$(mktemp -d) SCHOLARLENS_LIVE_MODEL=/path/to/model.gguf swift test --filter LiveEngineTests
/// Pass `download` as the model to fetch a 0.7 GB one through the app's own downloader.
@Suite(.enabled(if: live["SCHOLARLENS_LIVE_MODEL"] != nil && live["SCHOLARLENS_HOME"] != nil))
struct LiveEngineTests {
    @Test func installsTheRealEngineAndStreamsAnAnswer() async throws {
        var model = try #require(live["SCHOLARLENS_LIVE_MODEL"])
        var configuration = LlamaEngine.Configuration()
        configuration.catalog = [small]
        let engine = LlamaEngine(configuration)
        let clock = ContinuousClock()
        let install = try await clock.measure { try await engine.install() }
        if model == "download" {
            let download = try await clock.measure { for try await _ in engine.download(engine.catalog()[0]) {} }
            print("LIVE download \(download)")
            model = try #require(await engine.installedModels().first { $0.source == .scholarLens }).path
        }
        let loading = clock.now
        let base = try await engine.ensureRunning(modelPath: model), load = clock.now - loading
        let key = try #require(await engine.apiKey())
        print("LIVE install \(install), load \(load)")
        let found = await engine.installedModels()
        print("LIVE models:", found.map { "\($0.name) \($0.bytes) vision:\($0.projectorPath != nil)" })

        let page = String(repeating: "The mitochondrion turns nutrients into energy the cell can use. ", count: 250)
        for (label, content) in [("short", "In two sentences, what is a mitochondrion?"), ("long", page + "\nSummarise this in one paragraph."), ("long again", page + "\nWhat is the main topic? Answer in a paragraph.")] {
            try await ask(content, label: label, base: base, key: key)
        }

        if found.first(where: { $0.path == model })?.projectorPath != nil {
            let image = try #require(NSImage(size: .init(width: 256, height: 256), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }.tiffRepresentation)
            let png = try #require(NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:]))
            let content: [[String: Any]] = [
                ["type": "text", "text": "What colour is this image? One word."],
                ["type": "image_url", "image_url": ["url": "data:image/png;base64," + png.base64EncodedString()]],
            ]
            let answer = try await ask(content, label: "image", base: base, key: key)
            #expect(answer.lowercased().contains("red"))
        }

        // The way the app asks.
        var settings = AppSettings()
        settings.provider = .builtIn
        settings.builtInModelPath = model
        let chat = LiveChatService(engine: engine, secrets: InMemoryStore())
        var reply = ""
        for try await piece in chat.stream(.init(messages: [.init(role: .user, content: "Say hello.")]), settings: settings) { reply += piece }
        print("LIVE chat service: \(reply)")
        #expect(!reply.isEmpty)

        var request = URLRequest(url: base.appending(path: "models"))
        request.setValue("Bearer wrong", forHTTPHeaderField: "Authorization")
        let (_, refused) = try await URLSession.shared.data(for: request)
        #expect((refused as? HTTPURLResponse)?.statusCode == 401)
        let lsof = Process(), pipe = Pipe()
        lsof.executableURL = URL(filePath: "/usr/sbin/lsof")
        lsof.arguments = ["-nP", "-iTCP:\(try #require(base.port))", "-sTCP:LISTEN", "-Fn"]
        lsof.standardOutput = pipe
        try lsof.run()
        let listeners = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).split(separator: "\n").filter { $0.hasPrefix("n") }
        #expect(listeners == ["n127.0.0.1:\(try #require(base.port))"])

        await engine.stop()
        #expect(!LocalPort.isListening(try #require(base.port)))
        #expect(try FileManager.default.contentsOfDirectory(atPath: EngineHome.standard().processes.path).isEmpty)
    }

    @discardableResult
    private func ask(_ content: Any, label: String, base: URL, key: String) async throws -> String {
        var request = URLRequest(url: base.appending(path: "chat/completions"), timeoutInterval: 300)
        request.httpMethod = "POST"
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "messages": [["role": "user", "content": content]], "stream": true, "max_tokens": 200, "stream_options": ["include_usage": true],
        ])
        let clock = ContinuousClock(), start = clock.now
        var first: Duration?, text = "", timings: Any?
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)
        for try await line in bytes.lines where line.hasPrefix("data: {") {
            guard let event = try JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any] else { continue }
            if let value = event["timings"] { timings = value }
            let delta = (event["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any]
            if let piece = delta?["content"] as? String, !piece.isEmpty {
                first = first ?? clock.now - start
                text += piece
            }
        }
        #expect(!text.isEmpty)
        print("LIVE \(label): first token \(first.map { "\($0)" } ?? "none"), total \(clock.now - start)\n  timings \(timings ?? "none")\n  \(text.prefix(200))")
        return text
    }

    private var small: CatalogEntry {
        let base = URL(string: "https://huggingface.co/lmstudio-community/Qwen3.5-0.8B-GGUF/resolve/26bab2c9369648924251c0ebb3dae012f5147707/")!
        return .init(
            id: "qwen3.5-0.8b", name: "Qwen3.5 0.8B", summary: "", memoryGB: 8,
            model: .init(url: base.appending(path: "Qwen3.5-0.8B-Q4_K_M.gguf"), bytes: 527_502_816, sha256: "f5b14da98939b60bbe1019a964eba656407e1e0b64f1fe3003ff6d650e93bfec"),
            projector: .init(url: base.appending(path: "mmproj-Qwen3.5-0.8B-BF16.gguf"), bytes: 207_345_952, sha256: "6fdd1b4bdc3d2ae8bd15d783e23260dd07dcf83f45604a21dabfd6efad8f8bc5")
        )
    }
}
