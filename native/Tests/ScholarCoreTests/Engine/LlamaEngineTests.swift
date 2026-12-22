import Foundation
import Testing
@testable import ScholarCore

@Suite struct LlamaEngineTests {
    @Test func startsOnLoopbackWithAKeyThatIsNotInTheArguments() async throws {
        let fixture = try EngineFixture()
        let path = try fixture.model()
        let url = try await fixture.engine.ensureRunning(modelPath: path)
        #expect(url.host() == "127.0.0.1" && url.path() == "/v1")
        let launch = try #require(fixture.launches.first)
        let key = try #require(await fixture.engine.apiKey())
        #expect(key.count == 64)
        let engine: any ModelEngine = fixture.engine
        #expect(await engine.apiKey() == key)
        #expect(launch.environment["LLAMA_API_KEY"] == key)
        #expect(!launch.arguments.contains(key))
        #expect(launch.value("--host") == "127.0.0.1")
        #expect(launch.value("--port") == url.port.map(String.init))
        #expect(launch.value("--reasoning") == "off")

        await fixture.engine.stop()
        #expect(!isAlive(launch.pid))
        #expect(await fixture.engine.apiKey() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.url.appending(path: "home/Processes").path).isEmpty)
    }

    @Test func concurrentCallersShareOneServer() async throws {
        let fixture = try EngineFixture()
        let path = try fixture.model("slow 0.3"), engine = fixture.engine
        let urls = try await withThrowingTaskGroup(of: URL.self) { group in
            for _ in 0..<8 { group.addTask { try await engine.ensureRunning(modelPath: path) } }
            return try await group.reduce(into: Set<URL>()) { $0.insert($1) }
        }
        #expect(urls.count == 1 && fixture.launches.count == 1)
        _ = try await engine.ensureRunning(modelPath: path)
        #expect(fixture.launches.count == 1)
        await engine.stop()
    }

    @Test func aDifferentModelReplacesTheServer() async throws {
        let fixture = try EngineFixture()
        _ = try await fixture.engine.ensureRunning(modelPath: fixture.model())
        let key = await fixture.engine.apiKey()
        let second = try fixture.model()
        _ = try await fixture.engine.ensureRunning(modelPath: second)
        #expect(fixture.launches.count == 2)
        #expect(!isAlive(fixture.launches[0].pid) && isAlive(fixture.launches[1].pid))
        #expect(await fixture.engine.apiKey() != key)
        await fixture.engine.stop()
    }

    @Test func switchingWaitsForTheReplyInProgress() async throws {
        let fixture = try EngineFixture()
        _ = try await fixture.engine.ensureRunning(modelPath: fixture.model())
        try fixture.setBusy(true)
        let second = try fixture.model(), engine = fixture.engine
        let change = Task { try await engine.ensureRunning(modelPath: second) }
        try await Task.sleep(for: .milliseconds(500))
        #expect(isAlive(fixture.launches[0].pid) && fixture.launches.count == 1)
        try fixture.setBusy(false)
        _ = try await change.value
        #expect(!isAlive(fixture.launches[0].pid))
        await engine.stop()
    }

    @Test func choosingAnotherModelWhileLoadingAbandonsTheFirst() async throws {
        let fixture = try EngineFixture()
        let engine = fixture.engine, slow = try fixture.model("slow 60")
        let first = Task { try await engine.ensureRunning(modelPath: slow) }
        #expect(await eventually { fixture.launches.count == 1 })
        _ = try await engine.ensureRunning(modelPath: fixture.model())
        await #expect(throws: EngineError.self) { try await first.value }
        #expect(!isAlive(fixture.launches[0].pid))
        await engine.stop()
    }

    @Test func cancellingACallerReturnsAtOnceAndStopEndsLoading() async throws {
        let fixture = try EngineFixture()
        let engine = fixture.engine, slow = try fixture.model("slow 60")
        let caller = Task { try await engine.ensureRunning(modelPath: slow) }
        #expect(await eventually { fixture.launches.count == 1 })
        caller.cancel()
        await #expect(throws: CancellationError.self) { try await caller.value }
        let pid = try #require(fixture.launches.first?.pid)
        #expect(isAlive(pid))
        await engine.stop()
        #expect(!isAlive(pid))
        var states = engine.states().makeAsyncIterator()
        #expect(await states.next() == .stopped)
    }

    @Test func idleStopsTheServerButNeverDuringARequest() async throws {
        let fixture = try EngineFixture { $0.idleTimeout = .milliseconds(400) }
        let path = try fixture.model()
        _ = try await fixture.engine.ensureRunning(modelPath: path)
        try fixture.setBusy(true)
        let pid = fixture.launches[0].pid
        try await Task.sleep(for: .seconds(1.2))
        #expect(isAlive(pid))
        try fixture.setBusy(false)
        #expect(await eventually { !isAlive(pid) })
        var states = fixture.engine.states().makeAsyncIterator()
        #expect(await states.next() == .stopped)
        // And it comes back on demand.
        _ = try await fixture.engine.ensureRunning(modelPath: path)
        #expect(fixture.launches.count == 2)
        await fixture.engine.stop()
    }

    @Test func aCrashIsReportedAndTheNextRequestRestarts() async throws {
        let fixture = try EngineFixture()
        let path = try fixture.model()
        let url = try await fixture.engine.ensureRunning(modelPath: path)
        var request = URLRequest(url: url.deletingLastPathComponent().appending(path: "die"))
        request.setValue("Bearer \(try #require(await fixture.engine.apiKey()))", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: request)
        for await state in fixture.engine.states() {
            guard case .failed(let message) = state else { continue }
            #expect(message.contains("stopped unexpectedly") && message.contains("memory"))
            break
        }
        _ = try await fixture.engine.ensureRunning(modelPath: path)
        #expect(fixture.launches.count == 2)
        await fixture.engine.stop()
    }

    @Test func failuresAreExplainedAndLeaveNothingRunning() async throws {
        let fixture = try EngineFixture()
        for (log, expected) in [
            ("0.1 E llama_model_load: error loading model: unknown model architecture: 'zz'", "does not support"),
            ("0.1 E ggml_metal: error: failed to allocate buffer, size = 9000.00 MiB", "not enough free memory"),
            ("0.1 E llama_model_load: error loading model: tensor 'x' data is not within the file bounds, model is corrupted or incomplete", "damaged"),
            ("0.1 E srv  load_model: something new", "something new"),
        ] {
            let path = try fixture.model("fail " + log)
            let error = await #expect(throws: EngineError.self) { try await fixture.engine.ensureRunning(modelPath: path) }
            #expect(error?.message.contains(expected) == true, "\(error?.message ?? "")")
        }
        #expect(fixture.launches.allSatisfy { !isAlive($0.pid) })
        await #expect(throws: EngineError.self) { try await fixture.engine.ensureRunning(modelPath: "/nowhere/x.gguf") }
    }

    @Test func aMissingModelLeavesNoOtherRunning() async throws {
        let fixture = try EngineFixture()
        let first = try fixture.model()
        _ = try await fixture.engine.ensureRunning(modelPath: first)
        await #expect(throws: EngineError.self) { try await fixture.engine.ensureRunning(modelPath: "/nowhere/x.gguf") }
        #expect(!isAlive(fixture.launches[0].pid))
        _ = try await fixture.engine.ensureRunning(modelPath: first)
        #expect(fixture.launches.count == 2)
        await fixture.engine.stop()
    }

    @Test func aTakenPortIsRetriedOnlyAFewTimes() async throws {
        let fixture = try EngineFixture()
        let path = try fixture.model("fail 0.1 E srv start: couldn't bind HTTP server socket, hostname: 127.0.0.1")
        await #expect(throws: EngineError.self) { try await fixture.engine.ensureRunning(modelPath: path) }
        #expect(fixture.launches.count == 4)
        #expect(Set(fixture.launches.compactMap { $0.value("--port") }).count > 1)
    }

    @Test func loadingGivesUpAfterTheTimeout() async throws {
        let fixture = try EngineFixture { $0.startTimeout = .seconds(1) }
        let path = try fixture.model("slow 60")
        await #expect(throws: EngineError.self) { try await fixture.engine.ensureRunning(modelPath: path) }
        #expect(fixture.launches.allSatisfy { !isAlive($0.pid) })
    }

    @Test func passesTheVisionFile() async throws {
        let fixture = try EngineFixture()
        // The fake server reads its orders from the model file, so a real header means "ok".
        let model = try fixture.folder.write(GGUFWriter.chat().data, to: "models/v/a.gguf")
        let projector = try fixture.folder.write(GGUFWriter.projector().data, to: "models/v/mmproj-a.gguf")
        let script = FakeServer.script.replacing("open(value(\"--model\")).read()", with: "\"ok\"")
        try fixture.folder.write(Data(script.utf8), to: "home/Engine/b1/llama-server", executable: true)
        _ = try await fixture.engine.ensureRunning(modelPath: model.path)
        #expect(fixture.launches.first?.value("--mmproj") == projector.path)
        await fixture.engine.stop()

        // A vision file that does not load must not take text chat down with it.
        try fixture.folder.write(Data(FakeServer.script.replacing("open(value(\"--model\")).read()", with: "\"vision\"").utf8), to: "home/Engine/b1/llama-server", executable: true)
        _ = try await fixture.engine.ensureRunning(modelPath: model.path)
        #expect(fixture.launches.suffix(2).map { $0.value("--mmproj") } == [projector.path, nil])
        await fixture.engine.stop()
    }

    @Test func aLaunchCleansUpOnlyOrphansThatAreOurs() async throws {
        let folder = try Sandbox()
        let ledger = ProcessLedger(directory: folder.url)
        func orphan() throws -> pid_t {
            // The shell exits at once, so launchd adopts the sleep.
            let shell = Process(), pipe = Pipe()
            shell.executableURL = URL(filePath: "/bin/sh")
            shell.arguments = ["-c", "sleep 120 >/dev/null 2>&1 & echo $!"]
            shell.standardOutput = pipe
            try shell.run()
            shell.waitUntilExit()
            return try #require(pid_t(String(decoding: pipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        let ours = try orphan(), reused = try orphan()
        let child = try ChildProcess.launch(URL(filePath: "/bin/sleep"), arguments: ["120"], environment: [:], log: folder.url.appending(path: "log"))
        ledger.record(ours)
        ledger.record(child.pid)
        // Same pid, different start time: someone else's process.
        var entry = try #require(ProcessLedger.running(reused)?.entry)
        entry.startSeconds -= 5
        try JSONEncoder().encode(entry).write(to: folder.url.appending(path: "\(reused).json"))
        try Data("junk".utf8).write(to: folder.url.appending(path: "1.json"))

        await ledger.reapOrphans()
        #expect(!isAlive(ours) && isAlive(reused) && isAlive(child.pid))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path).filter { $0.hasSuffix("json") } == ["\(child.pid).json"])
        kill(reused, SIGKILL)
        await child.terminate()
    }

    @Test func terminateInsistsWhenAProcessIgnoresIt() async throws {
        let folder = try Sandbox()
        let log = folder.url.appending(path: "log")
        let child = try ChildProcess.launch(URL(filePath: "/bin/sh"), arguments: ["-c", "trap '' TERM; echo ready; while :; do sleep 0.1; done"], environment: ["PATH": "/bin"], log: log)
        #expect(await eventually { ServerLog.tail(log).contains("ready") })
        await child.terminate(grace: 0.2)
        #expect(!isAlive(child.pid))
    }

    @Test func dataFolderFollowsTheEnvironment() {
        #expect(EngineHome.standard(["SCHOLARLENS_HOME": "/tmp/x"]).models.path == "/tmp/x/Models")
        #expect(EngineHome.standard([:]).root.path.hasSuffix("Application Support/ScholarLens"))
    }
}
