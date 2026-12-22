import CryptoKit
import Foundation
import Synchronization
import Testing
@testable import ScholarCore

@Suite struct DownloadTests {
    private let body = Data((0..<200_000).map { UInt8(truncatingIfNeeded: $0 &* 31 >> 3) })
    private let vision = Data(repeating: 7, count: 5_000)

    private struct Setup {
        let folder: Sandbox, server: FileServer, engine: LlamaEngine
        var model: DownloadableModel { engine.catalog()[0] }
        var directory: URL { folder.url.appending(path: "home/Models/tiny") }
        func bytes(_ name: String) -> Int64 { ModelScanner.bytes(directory.appending(path: name)) }
    }

    private func setUp(freeSpace: Int64? = nil, checksum: String? = nil) async throws -> Setup {
        let folder = try Sandbox()
        let server = try await FileServer(["tiny.gguf": body, "mmproj-tiny.gguf": vision])
        let entry = CatalogEntry(id: "tiny", name: "Tiny", summary: "", memoryGB: 1, model: server.file("tiny.gguf", sha256: checksum), projector: server.file("mmproj-tiny.gguf"))
        let engine = LlamaEngine(.init(
            home: .init(root: folder.url.appending(path: "home")), catalog: [entry], lmStudioFolders: [],
            memory: .init(physicalBytes: 8 << 30, gpuBytes: 5 << 30),
            downloader: .init(freeSpace: { _ in freeSpace }, retryDelay: .milliseconds(1))
        ))
        return .init(folder: folder, server: server, engine: engine)
    }

    private func finish(_ stream: AsyncThrowingStream<Double, any Error>) async throws -> [Double] {
        try await stream.reduce(into: []) { $0.append($1) }
    }

    @Test func downloadsModelAndVisionFile() async throws {
        let setup = try await setUp()
        #expect(setup.model.bytes == 205_000)
        let progress = try await finish(setup.engine.download(setup.model))
        #expect(progress.last == 1 && progress == progress.sorted())
        #expect(try Data(contentsOf: setup.directory.appending(path: "tiny.gguf")) == body)
        #expect(try Data(contentsOf: setup.directory.appending(path: "mmproj-tiny.gguf")) == vision)
        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.directory.path).count == 2)
        // A finished model is not fetched again.
        _ = try await finish(setup.engine.download(setup.model))
        #expect(setup.server.behaviour.withLock { $0.ranges.count } == 2)
    }

    @Test func survivesDroppedConnectionsAndServerErrors() async throws {
        let setup = try await setUp()
        setup.server.behaviour.withLock { $0.cuts = [5_000, 50_000, 60_000]; $0.statuses = [503]; $0.chunkDelay = .milliseconds(1) }
        _ = try await finish(setup.engine.download(setup.model))
        #expect(try Data(contentsOf: setup.directory.appending(path: "tiny.gguf")) == body)
        // How much of a broken connection's last data arrives varies, but some of it is always kept.
        #expect(try #require(setup.server.behaviour.withLock { $0.ranges }.last.flatMap { $0 }.flatMap { Int($0) }) > 50_000)
    }

    @Test(arguments: [true, false]) func waitsForTheNetworkOnceSomethingArrived(started: Bool) async throws {
        let folder = try Sandbox(), whole = Data("whole".utf8), calls = Mutex(0)
        let downloader = Downloader(retryDelay: .microseconds(1)) { _, partial, _, _ in
            let call = calls.withLock { $0 += 1; return $0 }
            if call == 1, started { try Data("wh".utf8).write(to: partial); throw URLError(.networkConnectionLost) }
            if call < 30 { throw URLError(.notConnectedToInternet) }
            try whole.write(to: partial)
        }
        let file = RemoteFile(url: URL(string: "https://example.org/x")!, bytes: 5, sha256: SHA256.hash(data: whole).map { String(format: "%02x", $0) }.joined())
        let destination = folder.url.appending(path: "x")
        var isDone = false
        do { try await downloader.fetch(file, to: destination) { _ in }; isDone = true } catch {}
        #expect(isDone == started)
        #expect(calls.withLock { $0 } == (started ? 30 : 4))
    }

    @Test func cancellingKeepsThePartialFileAndTheNextTryResumes() async throws {
        let setup = try await setUp()
        setup.server.behaviour.withLock { $0.chunkDelay = .milliseconds(10) }
        let task = Task { try await self.finish(setup.engine.download(setup.model)) }
        #expect(await eventually { setup.bytes("tiny.gguf.partial") > 20_000 })
        task.cancel()
        _ = await task.result
        setup.server.behaviour.withLock { $0.chunkDelay = nil }
        // Starting again straight away waits for the cancelled attempt to let go.
        _ = try await finish(setup.engine.download(setup.model))
        let resumed = setup.server.behaviour.withLock { $0.ranges }.last.flatMap { $0 }.flatMap { Int($0) } ?? 0
        #expect(resumed > 20_000)
        #expect(try Data(contentsOf: setup.directory.appending(path: "tiny.gguf")) == body)
    }

    @Test func startsOverWhenTheServerCannotResume() async throws {
        let setup = try await setUp()
        setup.server.behaviour.withLock { $0.ignoresRanges = true }
        try setup.folder.write(Data(repeating: 1, count: 1000), to: "home/Models/tiny/tiny.gguf.partial")
        _ = try await finish(setup.engine.download(setup.model))
        #expect(try Data(contentsOf: setup.directory.appending(path: "tiny.gguf")) == body)
    }

    @Test func discardsAFileWithTheWrongChecksum() async throws {
        let setup = try await setUp(checksum: String(repeating: "0", count: 64))
        await #expect(throws: EngineError.self) { try await self.finish(setup.engine.download(setup.model)) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: setup.directory.path) == ["mmproj-tiny.gguf"])
    }

    @Test func checksDiskSpaceFirst() async throws {
        let setup = try await setUp(freeSpace: 1 << 20)
        let error = await #expect(throws: EngineError.self) { try await self.finish(setup.engine.download(setup.model)) }
        #expect(error?.message.contains("disk space") == true)
        #expect(setup.server.behaviour.withLock { $0.ranges.isEmpty })
    }

    @Test func refusesASecondDownloadOfTheSameModelAndGivesUpOnMissingFiles() async throws {
        let setup = try await setUp()
        setup.server.behaviour.withLock { $0.chunkDelay = .milliseconds(10) }
        let first = Task { try await self.finish(setup.engine.download(setup.model)) }
        #expect(await eventually { setup.bytes("tiny.gguf.partial") > 0 })
        await #expect(throws: EngineError.self) { try await self.finish(setup.engine.download(setup.model)) }
        first.cancel()
        _ = await first.result
        setup.server.behaviour.withLock { $0.files = [:] }
        let error = await #expect(throws: EngineError.self) { try await self.finish(setup.engine.download(setup.model)) }
        #expect(error?.message.contains("404") == true)
    }

    @Test func catalogIsPinnedAndOrderedForThisMac() throws {
        for entry in CatalogEntry.standard {
            for file in [entry.model, try #require(entry.projector)] {
                #expect(file.url.absoluteString.wholeMatch(of: /https:\/\/huggingface\.co\/[\w-]+\/[\w.-]+\/resolve\/[0-9a-f]{40}\/[\w.-]+\.gguf/) != nil)
                #expect(file.sha256.wholeMatch(of: /[0-9a-f]{64}/) != nil)
            }
            #expect(entry.bytes < Int64(entry.memoryGB) << 30 * 2 / 3)
        }
        func order(_ gigabytes: Int64) -> [String] {
            LlamaEngine(.init(home: .init(root: URL(filePath: "/nonexistent")), lmStudioFolders: [], memory: .init(physicalBytes: gigabytes << 30, gpuBytes: 0))).catalog().map(\.id)
        }
        #expect(order(8).first == "qwen3.5-4b")
        #expect(order(16).first == "qwen3.5-9b")
        #expect(order(64).first == "gemma-4-26b-a4b")
        #expect(order(8).count == CatalogEntry.standard.count)
    }
}
