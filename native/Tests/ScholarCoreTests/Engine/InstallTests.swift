import Foundation
import Testing
@testable import ScholarCore

@Suite struct InstallTests {
    /// A release archive laid out like llama.cpp's.
    private func archive(_ folder: Sandbox, script: String = FakeServer.script, link: String? = nil) throws -> Data {
        try folder.write(Data(script.utf8), to: "src/llama-b7/llama-server", executable: true)
        if let link { try FileManager.default.createSymbolicLink(atPath: folder.url.appending(path: "src/llama-b7/libx.dylib").path, withDestinationPath: link) }
        let tar = Process()
        tar.executableURL = URL(filePath: "/usr/bin/tar")
        tar.arguments = ["-czf", folder.url.appending(path: "a.tgz").path, "-C", folder.url.appending(path: "src").path, "llama-b7"]
        try tar.run()
        tar.waitUntilExit()
        return try Data(contentsOf: folder.url.appending(path: "a.tgz"))
    }

    private func engine(_ folder: Sandbox, _ file: RemoteFile, freeSpace: Int64? = nil) -> LlamaEngine {
        LlamaEngine(.init(
            home: .init(root: folder.url.appending(path: "home")), build: .init(version: "b7", archive: file), catalog: [], lmStudioFolders: [],
            downloader: .init(freeSpace: { _ in freeSpace }, retryDelay: .milliseconds(1))
        ))
    }

    @Test func installsVerifiedBuildAndRunsIt() async throws {
        let folder = try Sandbox()
        let server = try await FileServer(["a.tgz": archive(folder, link: "llama-server")])
        let engine = engine(folder, server.file("a.tgz"))
        try folder.write(Data(), to: "home/Engine/b3/llama-server")
        var states = engine.states().makeAsyncIterator()
        #expect(await states.next() == .notInstalled)

        // Asking for a model installs the engine first.
        let model = try folder.write(Data("ok".utf8), to: "m.gguf")
        _ = try await engine.ensureRunning(modelPath: model.path)
        #expect(await states.next() == .installing(progress: 0))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.appending(path: "home/Engine").path).sorted() == ["b7", "server.log"])
        await engine.stop()
        try await engine.install()
        #expect(server.behaviour.withLock { $0.ranges.count } == 1)
    }

    @Test func refusesATamperedArchive() async throws {
        let folder = try Sandbox()
        let server = try await FileServer(["a.tgz": archive(folder)])
        let engine = engine(folder, server.file("a.tgz", sha256: String(repeating: "0", count: 64)))
        let error = await #expect(throws: EngineError.self) { try await engine.install() }
        #expect(error?.message.contains("checksum") == true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.appending(path: "home/Engine").path).isEmpty)
        var states = engine.states().makeAsyncIterator()
        if case .failed = await states.next() {} else { Issue.record("Expected a failed state") }
    }

    @Test(arguments: ["/etc/hosts", "../../../outside"]) func refusesLinksThatLeaveTheFolder(link: String) async throws {
        let folder = try Sandbox()
        let server = try await FileServer(["a.tgz": archive(folder, link: link)])
        await #expect(throws: EngineError.self) { try await self.engine(folder, server.file("a.tgz")).install() }
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "home/Engine/b7").path))
    }

    @Test func refusesABuildThatDoesNotRun() async throws {
        let folder = try Sandbox()
        let server = try await FileServer(["a.tgz": archive(folder, script: "#!/bin/sh\necho wrong library; exit 1\n")])
        let error = await #expect(throws: EngineError.self) { try await self.engine(folder, server.file("a.tgz")).install() }
        #expect(error?.message.contains("wrong library") == true)
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "home/Engine/b7").path))
    }

    @Test func cancellingStopsTheInstallAndTheNextOneResumes() async throws {
        let folder = try Sandbox()
        let server = try await FileServer(["a.tgz": archive(folder, script: FakeServer.script + "\n# " + (0..<30_000).map { _ in String(UInt8.random(in: 0...255)) }.joined())])
        server.behaviour.withLock { $0.chunkDelay = .milliseconds(20) }
        let engine = engine(folder, server.file("a.tgz"))
        let partial = folder.url.appending(path: "home/Engine/b7.tar.gz.partial")
        let first = Task { try await engine.install() }, second = Task { try await engine.install() }
        #expect(await eventually { ModelScanner.bytes(partial) > 2000 })
        // One of two callers leaving changes nothing.
        first.cancel()
        _ = await first.result
        let before = ModelScanner.bytes(partial)
        #expect(await eventually { ModelScanner.bytes(partial) > before })
        second.cancel()
        await #expect(throws: CancellationError.self) { try await second.value }
        server.behaviour.withLock { $0.chunkDelay = nil }
        try await engine.install()
        #expect(server.behaviour.withLock { $0.ranges }.last.flatMap { $0 } != nil)
        var states = engine.states().makeAsyncIterator()
        #expect(await states.next() == .stopped)
    }

    @Test func needsDiskSpace() async throws {
        let folder = try Sandbox()
        let server = try await FileServer(["a.tgz": archive(folder)])
        let error = await #expect(throws: EngineError.self) { try await self.engine(folder, server.file("a.tgz"), freeSpace: 10).install() }
        #expect(error?.message.contains("disk space") == true)
        #expect(server.behaviour.withLock { $0.ranges.isEmpty })
    }

    @Test func thePinnedBuildIsWellFormed() {
        let build = EngineBuild.pinned
        #expect(build.archive.url.absoluteString.hasPrefix("https://github.com/ggml-org/llama.cpp/releases/download/\(build.version)/"))
        #expect(build.archive.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil)
    }
}
