import Foundation

/// Runs llama.cpp's `llama-server` so chat works without another app.
/// Flags: https://github.com/ggml-org/llama.cpp/blob/b13598/tools/server/README.md
public actor LlamaEngine: ModelEngine {
    struct Configuration: Sendable {
        var home = EngineHome.standard()
        var build = EngineBuild.pinned
        var catalog = CatalogEntry.standard
        var lmStudioFolders = LMStudio.modelFolders()
        var memory = MemoryBudget.current
        var downloader = Downloader()
        /// Unloads the model after this long without a request.
        var idleTimeout: Duration = .seconds(600)
        var idleCheckInterval: Duration = .seconds(20)
        var startTimeout: Duration = .seconds(180)
        /// How long switching models waits for a reply that is still being written.
        var switchTimeout: Duration = .seconds(60)
        /// Free space to leave after downloading a model.
        var diskReserve: Int64 = 2 << 30
    }

    private struct Server {
        let id = UUID()
        let child: ChildProcess
        let modelPath: String
        let port: Int
        let key: String
        var baseURL: URL { URL(string: "http://127.0.0.1:\(port)/v1")! }
    }

    private struct Start {
        let modelPath: String
        let task: Task<URL, any Error>
    }

    private nonisolated let configuration: Configuration
    private nonisolated let installer: EngineInstaller
    private nonisolated let scanner: ModelScanner
    private nonisolated let ledger: ProcessLedger
    private nonisolated let state: StateBroadcaster<EngineState>
    private nonisolated let session: URLSession
    private nonisolated let recovery: Task<Void, Never>

    private var server: Server?
    private var starting: Start?
    private var stopping: Task<Void, Never>?
    private var installing: Task<Void, any Error>?
    private var installWaiters = 0
    private var downloads: [String: Task<Void, any Error>] = [:]
    private var lastUse = ContinuousClock.now

    public init() { self.init(Configuration()) }

    init(_ configuration: Configuration) {
        self.configuration = configuration
        installer = EngineInstaller(folder: configuration.home.engine, build: configuration.build, downloader: configuration.downloader)
        scanner = ModelScanner(folders: [.init(url: configuration.home.models, source: .scholarLens)]
            + configuration.lmStudioFolders.map { .init(url: $0, source: .lmStudio) })
        let ledger = ProcessLedger(directory: configuration.home.processes)
        self.ledger = ledger
        state = StateBroadcaster(installer.isInstalled ? .stopped : .notInstalled)
        let network = URLSessionConfiguration.ephemeral
        network.connectionProxyDictionary = [:]
        network.timeoutIntervalForRequest = 5
        session = URLSession(configuration: network)
        // A server left by a crash holds gigabytes, so look for one at launch rather than on first use.
        recovery = Task { await ledger.reapOrphans() }
    }

    public nonisolated func states() -> AsyncStream<EngineState> { state.stream() }

    // `async` so that calls on the concrete type do not pick the protocol's default.
    public func apiKey() async -> String? { server?.key }

    // MARK: Installing

    public func install() async throws {
        if installer.isInstalled {
            if state.current == .notInstalled { state.send(.stopped) }
            return
        }
        // Let a cancelled attempt let go of its files first.
        while let previous = installing, previous.isCancelled { _ = await previous.result }
        if installer.isInstalled { return }
        let task = installing ?? Task {
            defer { installing = nil }
            state.send(.installing(progress: 0))
            do {
                let state = state
                try await installer.install { progress in
                    // Whole percentages are enough for a progress bar.
                    state.send(.installing(progress: (progress * 100).rounded(.down) / 100))
                }
                state.send(.stopped)
            } catch {
                state.send(Task.isCancelled ? .notInstalled : .failed(error.localizedDescription))
                throw error
            }
        }
        installing = task
        installWaiters += 1
        defer {
            installWaiters -= 1
            // Nobody wants it any more. What was downloaded is kept.
            if installWaiters == 0 { task.cancel() }
        }
        try await task.valueUnlessCancelled
    }

    // MARK: Running

    public func ensureRunning(modelPath: String) async throws -> URL {
        while true {
            try Task.checkCancellation()
            if let start = starting {
                if start.modelPath == modelPath { return try await start.task.valueUnlessCancelled }
                // The newest choice wins.
                start.task.cancel()
                _ = await start.task.result
                continue
            }
            if let server, server.modelPath == modelPath, server.child.isRunning {
                lastUse = .now
                return server.baseURL
            }
            let task = Task { try await start(modelPath) }
            starting = Start(modelPath: modelPath, task: task)
        }
    }

    public func stop() async {
        while let start = starting {
            start.task.cancel()
            _ = await start.task.result
        }
        if let server { await shutDown(server) }
        await stopping?.value
        switch state.current {
        case .starting, .running, .failed: state.send(installer.isInstalled ? .stopped : .notInstalled)
        case .notInstalled, .installing, .stopped: break
        }
    }

    private func start(_ modelPath: String) async throws -> URL {
        defer { starting = nil }
        do {
            await recovery.value
            // Also when the new model turns out to be missing: nothing would show that the old one still holds memory.
            if let server {
                await waitForReplies(server)
                try Task.checkCancellation()
                await shutDown(server)
            }
            guard FileManager.default.isReadableFile(atPath: modelPath) else {
                throw EngineError("The model file could not be found. Choose a model in Settings.")
            }
            await stopping?.value
            try await install()
            state.send(.starting)
            let server = try await launch(modelPath)
            self.server = server
            lastUse = .now
            state.send(.running(baseURL: server.baseURL, modelPath: modelPath))
            watch(server)
            return server.baseURL
        } catch {
            if Task.isCancelled || error is CancellationError {
                if state.current == .starting { state.send(.stopped) }
                throw EngineError("Loading the model was stopped.")
            }
            state.send(.failed(error.localizedDescription))
            throw error
        }
    }

    /// Returns a server that has loaded its model, or throws with nothing left running.
    private func launch(_ modelPath: String) async throws -> Server {
        let scanner = scanner, memory = configuration.memory
        var (projector, context) = await Task.detached {
            let projector = scanner.projector(for: modelPath)
            let weights = ModelScanner.parts(of: modelPath)
            let header = scanner.header(URL(filePath: modelPath))
            // The first part of a split model may hold only settings, so count tensors in all of them.
            let lazy = weights.reduce(0) { $0 + (scanner.header($1)?.lazyBytes ?? 0) }
            let context = header.map {
                memory.contextSize(
                    for: $0,
                    weightBytes: weights.reduce(0) { $0 + ModelScanner.bytes($1) } - lazy,
                    projectorBytes: projector.map { ModelScanner.bytes(URL(filePath: $0)) } ?? 0
                )
            }
            return (projector, context ?? MemoryBudget.contextRange.lowerBound)
        }.value

        var portAttempts = 0
        while true {
            try Task.checkCancellation()
            let port = try LocalPort.free()
            let key = Self.randomKey()
            let log = configuration.home.engine.appending(path: "server.log")
            let child = try ChildProcess.launch(
                installer.server,
                arguments: Self.arguments(model: modelPath, projector: projector, port: port, context: context, memory: memory),
                environment: Self.environment(key: key),
                log: log
            )
            ledger.record(child.pid)
            do {
                try await waitUntilReady(child, port: port)
                // Nothing suspends between this check and the caller taking ownership.
                try Task.checkCancellation()
                return Server(child: child, modelPath: modelPath, port: port, key: key)
            } catch {
                await child.terminate()
                ledger.clear(child.pid)
                guard error is Exited else { throw error }
                switch ServerLog.diagnose(ServerLog.tail(log)) {
                case .portTaken where portAttempts < 3: portAttempts += 1
                // Text chat still works without the vision file.
                case .projector where projector != nil: projector = nil
                case .other(let message): throw EngineError(message)
                case .portTaken, .projector: throw EngineError("The model could not be started. Try again, or choose a different model.")
                }
            }
        }
    }

    private struct Exited: Error {}

    private func waitUntilReady(_ child: ChildProcess, port: Int) async throws {
        let health = URL(string: "http://127.0.0.1:\(port)/health")!
        let deadline = ContinuousClock.now + configuration.startTimeout
        while ContinuousClock.now < deadline {
            guard child.isRunning else { throw Exited() }
            if let (_, response) = try? await session.data(from: health), (response as? HTTPURLResponse)?.statusCode == 200, child.isRunning { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw EngineError("The model took too long to load. Try again, or choose a smaller model.")
    }

    static func arguments(model: String, projector: String?, port: Int, context: Int, memory: MemoryBudget) -> [String] {
        var arguments = [
            "--model", model,
            "--host", "127.0.0.1",
            "--port", String(port),
            "--ctx-size", String(context),
            // Two conversations can be answered at once and share the context.
            "--parallel", "2", "--kv-unified",
            // The defaults keep up to 8 GB of old prompts, too much for small Macs.
            "--cache-ram", String((memory.physicalBytes / 32) >> 20),
            "--ctx-checkpoints", "8",
            // Replies are capped at 3,584 tokens, which thinking models would spend before answering.
            "--reasoning", "off",
            "--cors-origins", "localhost",
            "--offline", "--no-ui",
        ]
        if let projector { arguments += ["--mmproj", projector] }
        return arguments
    }

    /// The key travels in the environment because arguments are visible to every user of the Mac.
    /// Nothing else is inherited: LLAMA_ARG_* variables would change how the server runs.
    private static func environment(key: String) -> [String: String] {
        ["LLAMA_API_KEY": key, "HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(), "PATH": "/usr/bin:/bin"]
    }

    private static func randomKey() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<4).map { _ in String(format: "%016llx", generator.next() as UInt64) }.joined()
    }

    private func shutDown(_ server: Server) async { await beginShutDown(server)?.value }

    /// Gives up the server at once, so no caller can be handed one that is about to go away.
    private func beginShutDown(_ server: Server) -> Task<Void, Never>? {
        guard self.server?.id == server.id else { return nil }
        self.server = nil
        let ledger = ledger
        let task = Task {
            await server.child.terminate()
            ledger.clear(server.child.pid)
        }
        stopping = task
        return task
    }

    private func watch(_ server: Server) {
        Task { [weak self] in
            await server.child.waitForExit()
            await self?.exited(server)
        }
        let interval = configuration.idleCheckInterval
        Task { [weak self] in
            repeat { try? await Task.sleep(for: interval) } while await self?.stopIfIdle(server) == false
        }
    }

    private func exited(_ server: Server) {
        // Already nil when the exit was asked for.
        guard self.server?.id == server.id else { return }
        self.server = nil
        ledger.clear(server.child.pid)
        let advice = switch ServerLog.diagnose(ServerLog.tail(configuration.home.engine.appending(path: "server.log"))) {
        case .other(let message) where message.contains("memory"): message
        default: "Send your message again to restart it."
        }
        state.send(.failed("The model stopped unexpectedly. \(advice)"))
    }

    /// Returns true once there is nothing left to watch.
    private func stopIfIdle(_ server: Server) async -> Bool {
        guard self.server?.id == server.id else { return true }
        if await isBusy(server) { lastUse = .now }
        // Checked after the last suspension, so a request that arrived meanwhile counts.
        guard self.server?.id == server.id else { return true }
        guard starting == nil, ContinuousClock.now - lastUse >= configuration.idleTimeout else { return false }
        let done = beginShutDown(server)
        state.send(.stopped)
        await done?.value
        return true
    }

    private func waitForReplies(_ server: Server) async {
        let deadline = ContinuousClock.now + configuration.switchTimeout
        while server.child.isRunning, !Task.isCancelled, ContinuousClock.now < deadline, await isBusy(server) {
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Asks the server itself, so nothing has to report when a request ends. No answer counts as busy:
    /// it can be slow to respond while reading a long prompt.
    private func isBusy(_ server: Server) async -> Bool {
        struct Slot: Decodable { let is_processing: Bool }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(server.port)/slots")!)
        request.setValue("Bearer \(server.key)", forHTTPHeaderField: "Authorization")
        guard let (data, _) = try? await session.data(for: request), let slots = try? JSONDecoder().decode([Slot].self, from: data) else { return true }
        return slots.contains(where: \.is_processing)
    }

    // MARK: Models

    public func installedModels() async -> [LocalModel] {
        let scanner = scanner
        return await Task.detached { scanner.models() }.value
    }

    /// Best fit for this Mac first; models that need more memory than it has come last.
    public nonisolated func catalog() -> [DownloadableModel] {
        // A "16 GB" Mac reports exactly 16 GiB.
        let memory = Int(configuration.memory.physicalBytes >> 30)
        let fits = configuration.catalog.filter { $0.memoryGB <= memory }
        let best = fits.map(\.memoryGB).max()
        let first = fits.filter { $0.memoryGB == best }, smaller = fits.filter { $0.memoryGB != best }
        return (first + smaller.reversed() + configuration.catalog.filter { $0.memoryGB > memory }).map(\.downloadable)
    }

    public nonisolated func download(_ model: DownloadableModel) -> AsyncThrowingStream<Double, any Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await self.runDownload(model) { continuation.yield($0) }
                    continuation.yield(1)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func runDownload(_ model: DownloadableModel, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let entry = configuration.catalog.first(where: { $0.id == model.id }) else {
            throw EngineError("This model is no longer offered. Choose a different one.")
        }
        while let previous = downloads[entry.id] {
            guard previous.isCancelled else { throw EngineError("\(entry.name) is already downloading.") }
            _ = await previous.result
        }
        let task = Task {
            defer { downloads[entry.id] = nil }
            try await fetch(entry, progress: progress)
        }
        downloads[entry.id] = task
        try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private nonisolated func fetch(_ entry: CatalogEntry, progress: @escaping @Sendable (Double) -> Void) async throws {
        let folder = configuration.home.models.appending(path: entry.id, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Vision file first: the model shows up in the list only when it is complete.
        let files = [entry.projector, entry.model].compactMap { $0 }.map { ($0, folder.appending(path: $0.url.lastPathComponent)) }
        let present = files.map { file, destination in
            // Files only get their final name after their checksum matched.
            ModelScanner.bytes(destination) == file.bytes ? file.bytes : min(ModelScanner.bytes(Downloader.partialURL(for: destination)), file.bytes)
        }
        let total = entry.bytes
        try configuration.downloader.checkSpace(for: total - present.reduce(0, +), in: folder, reserve: configuration.diskReserve)

        var finished: Int64 = 0
        for (file, destination) in files {
            if ModelScanner.bytes(destination) != file.bytes {
                let before = finished
                // Checking a large file takes a while, so 1 is only reported at the very end.
                try await configuration.downloader.fetch(file, to: destination) { progress(min(Double(before + $0) / Double(total), 0.99)) }
            }
            finished += file.bytes
        }
    }

    public func delete(_ model: LocalModel) async throws {
        let url = URL(filePath: model.path)
        // Resolve the folder but not the file: deleting a link inside our folder removes only the link.
        let folder = url.deletingLastPathComponent().resolvingSymlinksInPath()
        let root = configuration.home.models.resolvingSymlinksInPath()
        guard folder.path == root.path || folder.path.hasPrefix(root.path + "/"), url.pathExtension.lowercased() == "gguf" else {
            throw EngineError("ScholarLens only deletes models it downloaded. Remove this one in the app that added it.")
        }
        while let start = starting, start.modelPath == model.path {
            start.task.cancel()
            _ = await start.task.result
        }
        if let server, server.modelPath == model.path {
            await shutDown(server)
            state.send(.stopped)
        }

        let files = FileManager.default
        let parts = ModelScanner.parts(of: model.path).map { folder.appending(path: $0.lastPathComponent) }
        let projector = scanner.projector(for: url.path).map { folder.appending(path: URL(filePath: $0).lastPathComponent) }
        for part in parts where (try? files.attributesOfItem(atPath: part.path)) != nil { try files.removeItem(at: part) }
        if let projector, ModelScanner(folders: [.init(url: folder, source: .scholarLens)]).models().isEmpty {
            try? files.removeItem(at: projector)
        }
        if folder.path != root.path, (try? files.contentsOfDirectory(atPath: folder.path))?.allSatisfy({ $0 == ".DS_Store" }) == true {
            try? files.removeItem(at: folder)
        }
    }
}
