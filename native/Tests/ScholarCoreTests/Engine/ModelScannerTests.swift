import Foundation
import Testing
@testable import ScholarCore

@Suite struct ModelScannerTests {
    @Test func listsOnlyModelsThatCanChat() async throws {
        let fixture = try EngineFixture(), folder = fixture.folder
        try folder.write(GGUFWriter.chat().data, to: "lmstudio/a/Chat-GGUF/Chat-Q4.gguf")
        let projector = try folder.write(GGUFWriter.projector().data, to: "lmstudio/a/Chat-GGUF/mmproj-Chat-F16.gguf")
        try folder.write(GGUFWriter.chat("nomic-bert", extra: [("nomic-bert.pooling_type", .int(1))]).data, to: "lmstudio/a/Embed/embed.gguf")
        try folder.write(GGUFWriter.chat("diffusion", extra: [("diffusion.attention.causal", .bool(false))]).data, to: "lmstudio/a/Diffusion/d.gguf")
        try folder.write(GGUFWriter(fields: [("general.architecture", .string("llama"))]).data, to: "lmstudio/a/Base/base.gguf")
        var draft = GGUFWriter.chat()
        draft.tensors = [("blk.32.nextn.weight", 0)]
        try folder.write(draft.data, to: "lmstudio/a/Draft/mtp.gguf")
        try folder.write(Data("not a model".utf8), to: "lmstudio/a/Junk/junk.gguf")
        try folder.write(GGUFWriter.chat().data.prefix(300), to: "lmstudio/a/Junk/cut.gguf")
        try folder.write(GGUFWriter.chat().data, to: "home/Models/x/Ours.gguf")

        let models = await fixture.engine.installedModels()
        #expect(models.map(\.name) == ["Chat-Q4", "Ours"])
        #expect(models.map(\.source) == [.lmStudio, .scholarLens])
        #expect(models.map(\.projectorPath) == [projector.path, nil])
    }

    @Test func splitModelsAreOneEntryAndIncompleteOnesAreHidden() async throws {
        let fixture = try EngineFixture(), folder = fixture.folder
        var first = GGUFWriter.chat()
        first.tensors = []
        try folder.write(first.data, to: "lmstudio/a/Big/Big-Q4-00001-of-00002.gguf")
        try folder.write(Data(count: 1000), to: "lmstudio/a/Big/Big-Q4-00002-of-00002.gguf")
        try folder.write(first.data, to: "lmstudio/a/Half/Half-00001-of-00002.gguf")
        let models = await fixture.engine.installedModels()
        #expect(models.map(\.name) == ["Big-Q4"])
        #expect(models.first?.bytes == Int64(first.data.count + 1000))
        #expect(models.first?.path.hasSuffix("00001-of-00002.gguf") == true)
    }

    @Test func pairsProjectorsByWidthThenNameThenPrecision() async throws {
        let fixture = try EngineFixture(), folder = fixture.folder
        try folder.write(GGUFWriter.chat(width: 100).data, to: "lmstudio/all/small.gguf")
        try folder.write(GGUFWriter.chat(width: 200).data, to: "lmstudio/all/large.gguf")
        try folder.write(GGUFWriter.chat(width: 300).data, to: "lmstudio/all/text.gguf")
        try folder.write(GGUFWriter.projector(width: 100).data, to: "lmstudio/all/mmproj-F32.gguf")
        try folder.write(GGUFWriter.projector(width: 100).data, to: "lmstudio/all/mmproj-BF16.gguf")
        try folder.write(GGUFWriter.projector(width: 200).data, to: "lmstudio/all/mmproj-other-F16.gguf")
        try folder.write(GGUFWriter.projector(width: 200).data, to: "lmstudio/all/mmproj-large-Q8.gguf")
        try folder.write(GGUFWriter.projector(width: 300, vision: false).data, to: "lmstudio/all/mmproj-audio.gguf")
        let names = await fixture.engine.installedModels().map { $0.projectorPath.map { URL(filePath: $0).lastPathComponent } }
        #expect(names == ["mmproj-large-Q8.gguf", "mmproj-BF16.gguf", nil])
    }

    @Test func aModelReachableTwiceIsListedOnce() async throws {
        let fixture = try EngineFixture(), folder = fixture.folder
        let real = try folder.write(GGUFWriter.chat().data, to: "elsewhere/m.gguf")
        try folder.write(Data(), to: "lmstudio/keep")
        for name in ["lmstudio/one.gguf", "lmstudio/two.gguf"] {
            try FileManager.default.createSymbolicLink(at: folder.url.appending(path: name), withDestinationURL: real)
        }
        try FileManager.default.createSymbolicLink(at: folder.url.appending(path: "lmstudio/loop"), withDestinationURL: folder.url.appending(path: "lmstudio"))
        #expect(await fixture.engine.installedModels().map(\.name) == ["one"])
    }

    @Test func deleteOnlyTouchesOurFolder() async throws {
        let fixture = try EngineFixture(), folder = fixture.folder
        let theirs = try folder.write(GGUFWriter.chat().data, to: "lmstudio/a/theirs.gguf")
        let sneaky = folder.url.appending(path: "home/Models/link")
        try folder.write(GGUFWriter.chat().data, to: "home/Models/ours/ours.gguf")
        try folder.write(GGUFWriter.projector().data, to: "home/Models/ours/mmproj.gguf")
        try FileManager.default.createSymbolicLink(at: sneaky, withDestinationURL: theirs.deletingLastPathComponent())
        for path in [theirs.path, sneaky.appending(path: "theirs.gguf").path, folder.url.path + "/home/Models/../../lmstudio/a/theirs.gguf"] {
            // The source label must not be trusted either.
            await #expect(throws: EngineError.self) { try await fixture.engine.delete(.init(path: path, name: "", bytes: 0, source: .scholarLens)) }
        }
        #expect(FileManager.default.fileExists(atPath: theirs.path))

        let ours = try #require(await fixture.engine.installedModels().first { $0.name == "ours" })
        try await fixture.engine.delete(ours)
        #expect(!FileManager.default.fileExists(atPath: folder.url.appending(path: "home/Models/ours").path))
    }

    @Test func findsLMStudioFolders() throws {
        let folder = try TemporaryFolder()
        try folder.write(Data(#"{"downloadsFolder":"/Volumes/Models"}"#.utf8), to: "custom/settings.json")
        try folder.write(Data("\(folder.url.path)/custom\n".utf8), to: ".lmstudio-home-pointer")
        let paths = LMStudio.modelFolders(home: folder.url).map(\.path)
        #expect(paths.prefix(2) == ["/Volumes/Models", folder.url.path + "/custom/models"])
        #expect(paths.contains(folder.url.path + "/.lmstudio/models"))
    }

    @Test func contextShrinksToFitMemory() throws {
        let folder = try TemporaryFolder()
        // Numbers from Qwen3.5 9B: only every fourth layer keeps an attention cache.
        let hybrid = try GGUF(contentsOf: folder.write(GGUFWriter.chat(extra: [
            ("qwen35.block_count", .int(32)), ("qwen35.attention.head_count", .int(16)), ("qwen35.attention.head_count_kv", .int(4)),
            ("qwen35.attention.key_length", .int(256)), ("qwen35.attention.value_length", .int(256)),
            ("qwen35.full_attention_interval", .int(4)), ("qwen35.context_length", .int(262_144)),
        ]).data, to: "a.gguf"))
        #expect(MemoryBudget.cacheCost(of: hybrid) == (32_768, 0))
        func size(_ gigabytes: Int64, _ weights: Int64) -> Int {
            MemoryBudget(physicalBytes: 0, gpuBytes: gigabytes << 30).contextSize(for: hybrid, weightBytes: weights << 30, projectorBytes: 0)
        }
        #expect(size(22, 9) == 32768)
        #expect(size(5, 4) == 8192)
        #expect(size(1, 40) == 8192)
        #expect((8192...32768).contains(size(6, 5)))

        let windowed = try GGUF(contentsOf: folder.write(GGUFWriter.chat("gemma4", extra: [
            ("gemma4.block_count", .int(2)), ("gemma4.attention.head_count", .int(8)), ("gemma4.attention.head_count_kv", .ints([8, 2])),
            ("gemma4.attention.key_length", .int(512)), ("gemma4.attention.value_length", .int(512)),
            ("gemma4.attention.sliding_window", .int(1024)), ("gemma4.attention.sliding_window_pattern", .bools([true, false])),
            ("gemma4.context_length", .int(4096)),
        ]).data, to: "b.gguf"))
        #expect(MemoryBudget.cacheCost(of: windowed) == (4096, 2 * 1024 * 8 * 2560))
        #expect(MemoryBudget(physicalBytes: 0, gpuBytes: 1 << 40).contextSize(for: windowed, weightBytes: 0, projectorBytes: 0) == 4096)
    }
}
