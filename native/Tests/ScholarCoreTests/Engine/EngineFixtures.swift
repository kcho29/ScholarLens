import CryptoKit
import Foundation
import Network
import Synchronization
@testable import ScholarCore

/// A folder that disappears with the test.
final class TemporaryFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "ScholarLensTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ data: Data, to path: String, executable: Bool = false) throws -> URL {
        let file = url.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path) }
        return file
    }
}

/// Stands in for llama-server. The model file's text says how to behave.
enum FakeServer {
    static let script = #"""
    #!/usr/bin/python3 -I
    import http.server, json, os, sys, threading, time
    here = os.path.dirname(os.path.abspath(__file__))
    if "--version" in sys.argv: print("version: fake"); sys.exit(0)
    value = lambda name: sys.argv[sys.argv.index(name) + 1]
    order = open(value("--model")).read().split(" ", 1)
    with open(os.path.join(here, "launches.jsonl"), "a") as f:
        f.write(json.dumps({"arguments": sys.argv[1:], "environment": dict(os.environ), "pid": os.getpid()}) + "\n")
    if order[0] == "fail": print(order[1]); sys.exit(1)
    if order[0] == "vision" and "--mmproj" in sys.argv: print("0.1 E srv load_model: failed to load multimodal model, 'x'"); sys.exit(1)
    ready = time.time() + (float(order[1]) if order[0] == "slow" else 0)
    class Handler(http.server.BaseHTTPRequestHandler):
        def log_message(self, *a): pass
        def reply(self, code, body):
            data = json.dumps(body).encode()
            self.send_response(code); self.send_header("Content-Length", str(len(data))); self.end_headers(); self.wfile.write(data)
        def do_GET(self):
            if self.path == "/health": return self.reply(200 if time.time() >= ready else 503, {})
            if self.headers.get("Authorization") != "Bearer " + os.environ["LLAMA_API_KEY"]: return self.reply(401, {})
            if self.path == "/slots": return self.reply(200, [{"is_processing": os.path.exists(os.path.join(here, "busy"))}])
            if self.path == "/die": print("0.1 E ggml: insufficient memory", flush=True); os._exit(1)
    http.server.ThreadingHTTPServer((value("--host"), int(value("--port"))), Handler).serve_forever()
    """#

    struct Launch: Decodable {
        var arguments: [String]
        var environment: [String: String]
        var pid: pid_t
        func value(_ flag: String) -> String? { arguments.firstIndex(of: flag).map { arguments[$0 + 1] } }
    }
}

/// An engine wired to the fake server inside a temporary home.
struct EngineFixture {
    let folder: TemporaryFolder
    let engine: LlamaEngine
    let build = EngineBuild(version: "b1", archive: .init(url: URL(string: "http://127.0.0.1:1/")!, bytes: 1, sha256: ""))
    var binaries: URL { folder.url.appending(path: "home/Engine/b1") }

    init(_ change: (inout LlamaEngine.Configuration) -> Void = { _ in }) throws {
        folder = try TemporaryFolder()
        try folder.write(Data(FakeServer.script.utf8), to: "home/Engine/b1/llama-server", executable: true)
        var configuration = LlamaEngine.Configuration(
            home: .init(root: folder.url.appending(path: "home")), build: build, catalog: [],
            lmStudioFolders: [folder.url.appending(path: "lmstudio")],
            memory: .init(physicalBytes: 16 << 30, gpuBytes: 11 << 30)
        )
        configuration.idleCheckInterval = .milliseconds(50)
        change(&configuration)
        engine = LlamaEngine(configuration)
    }

    func model(_ behaviour: String = "ok", name: String = UUID().uuidString) throws -> String {
        try folder.write(Data(behaviour.utf8), to: "models/\(name).gguf").path
    }

    var launches: [FakeServer.Launch] {
        let lines = (try? String(contentsOf: binaries.appending(path: "launches.jsonl"), encoding: .utf8)) ?? ""
        return lines.split(separator: "\n").compactMap { try? JSONDecoder().decode(FakeServer.Launch.self, from: Data($0.utf8)) }
    }

    func setBusy(_ busy: Bool) throws {
        let flag = binaries.appending(path: "busy")
        if busy { try Data().write(to: flag) } else { try FileManager.default.removeItem(at: flag) }
    }
}

func isAlive(_ pid: pid_t) -> Bool { ProcessLedger.running(pid) != nil }

/// Waits for something another process does.
func eventually(_ timeout: Duration = .seconds(10), _ condition: () async throws -> Bool) async rethrows -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if try await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return false
}

func sha256(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

/// Serves files from memory with byte ranges, and can misbehave.
final class FileServer: Sendable {
    struct Behaviour {
        var files: [String: Data] = [:]
        /// Drops each of the next connections after this many body bytes.
        var cuts: [Int] = []
        var statuses: [Int] = []
        var ignoresRanges = false
        var chunkDelay: Duration?
        var ranges: [String?] = []
    }

    let behaviour: Mutex<Behaviour>
    private let listener: NWListener
    let port: UInt16

    init(_ files: [String: Data]) async throws {
        behaviour = Mutex(Behaviour(files: files))
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        let accepted = AsyncStream<NWConnection>.makeStream()
        let ready = AsyncStream<Void>.makeStream()
        listener.newConnectionHandler = { accepted.continuation.yield($0) }
        listener.stateUpdateHandler = { if case .ready = $0 { ready.continuation.yield() } }
        listener.start(queue: .global())
        for await _ in ready.stream { break }
        port = listener.port?.rawValue ?? 0
        Task { [weak self] in
            for await connection in accepted.stream {
                Task { await self?.serve(connection) }
            }
        }
    }

    deinit { listener.cancel() }

    func file(_ name: String, sha256 checksum: String? = nil) -> RemoteFile {
        let data = behaviour.withLock { $0.files[name] } ?? Data()
        return .init(url: URL(string: "http://127.0.0.1:\(port)/\(name)")!, bytes: Int64(data.count), sha256: checksum ?? sha256(data))
    }

    private func serve(_ connection: NWConnection) async {
        connection.start(queue: .global())
        var head = ""
        while !head.contains("\r\n\r\n") {
            guard let data = await receive(connection) else { return connection.cancel() }
            head += String(decoding: data, as: UTF8.self)
        }
        let name = head.split(separator: " ")[1].dropFirst()
        let range = head.firstMatch(of: /(?i)range: bytes=(\d+)-/).map { String($0.1) }
        let (response, body, delay) = behaviour.withLock { state -> (String, Data, Duration?) in
            state.ranges.append(range)
            if !state.statuses.isEmpty { return ("HTTP/1.1 \(state.statuses.removeFirst()) X\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", Data(), nil) }
            guard let file = state.files[String(name)] else { return ("HTTP/1.1 404 X\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", Data(), nil) }
            let start = state.ignoresRanges ? 0 : range.flatMap { Int($0) } ?? 0
            var body = file.dropFirst(start)
            let status = start > 0 ? "206 Partial Content\r\nContent-Range: bytes \(start)-\(file.count - 1)/\(file.count)" : "200 OK"
            let head = "HTTP/1.1 \(status)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            if !state.cuts.isEmpty { body = body.prefix(state.cuts.removeFirst()) }
            return (head, Data(body), state.chunkDelay)
        }
        await send(Data(response.utf8), connection)
        var rest = body[...]
        while !rest.isEmpty {
            let chunk = rest.prefix(delay == nil ? rest.count : 1024)
            guard await send(Data(chunk), connection) else { break }
            rest = rest.dropFirst(chunk.count)
            if let delay { try? await Task.sleep(for: delay) }
        }
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in continuation.resume(returning: data) }
        }
    }

    @discardableResult
    private func send(_ data: Data, _ connection: NWConnection) async -> Bool {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { continuation.resume(returning: $0 == nil) })
        }
    }
}

/// Writes just enough GGUF for the header reader.
struct GGUFWriter {
    enum Field { case int(UInt32), bool(Bool), string(String), ints([UInt32]), bools([Bool]), strings(Int) }
    var fields: [(String, Field)]
    var tensors: [(name: String, offset: UInt64)] = [("blk.0.attn.weight", 0)]
    var payload = 64

    static func chat(_ architecture: String = "qwen35", width: UInt32 = 4096, extra: [(String, Field)] = []) -> GGUFWriter {
        .init(fields: [
            ("general.architecture", .string(architecture)), ("general.type", .string("model")),
            ("\(architecture).embedding_length", .int(width)),
            ("tokenizer.ggml.tokens", .strings(5000)), ("tokenizer.chat_template", .string("{{ messages }}")),
        ] + extra)
    }

    static func projector(width: UInt32 = 4096, vision: Bool = true) -> GGUFWriter {
        .init(fields: [
            ("general.architecture", .string("clip")), ("general.type", .string("mmproj")),
            ("clip.has_vision_encoder", .bool(vision)), ("clip.vision.projection_dim", .int(width)),
        ])
    }

    var data: Data {
        var out = Data("GGUF".utf8)
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) } }
        func put(_ text: String) { put(UInt64(text.utf8.count)); out.append(contentsOf: text.utf8) }
        put(UInt32(3)); put(UInt64(tensors.count)); put(UInt64(fields.count))
        for (key, field) in fields {
            put(key)
            switch field {
            case .int(let value): put(UInt32(4)); put(value)
            case .bool(let value): put(UInt32(7)); put(UInt8(value ? 1 : 0))
            case .string(let value): put(UInt32(8)); put(value)
            case .ints(let values): put(UInt32(9)); put(UInt32(4)); put(UInt64(values.count)); values.forEach { put($0) }
            case .bools(let values): put(UInt32(9)); put(UInt32(7)); put(UInt64(values.count)); values.forEach { put(UInt8($0 ? 1 : 0)) }
            case .strings(let count): put(UInt32(9)); put(UInt32(8)); put(UInt64(count)); (0..<count).forEach { put("token\($0)") }
            }
        }
        for tensor in tensors { put(tensor.name); put(UInt32(1)); put(UInt64(8)); put(UInt32(0)); put(tensor.offset) }
        out.append(Data(count: payload))
        return out
    }
}
