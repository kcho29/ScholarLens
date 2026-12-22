import Foundation

/// A file to download, with everything needed to check it.
struct RemoteFile: Sendable, Hashable {
    var url: URL
    var bytes: Int64
    var sha256: String
}

/// A model offered for download.
struct CatalogEntry: Sendable, Hashable {
    var id: String
    var name: String
    var summary: String
    /// Physical memory the model is meant for.
    var memoryGB: Int
    var model: RemoteFile
    var projector: RemoteFile?

    var bytes: Int64 { model.bytes + (projector?.bytes ?? 0) }
    var downloadable: DownloadableModel {
        .init(id: id, name: name, summary: summary, url: model.url, projectorURL: projector?.url, bytes: bytes)
    }

    /// Sizes and checksums come from Hugging Face's file records on 22 December 2026. Links name an exact revision,
    /// so the files cannot change. All are Apache 2.0, need no account and can read images.
    static let standard: [CatalogEntry] = [
        lmStudio(
            id: "qwen3.5-4b", name: "Qwen3.5 4B", summary: "Small and quick. For Macs with 8 GB of memory.", memoryGB: 8,
            repository: "Qwen3.5-4B-GGUF", revision: "f9f88ac3e234be915e23811a6d28ea287bdb927e",
            model: ("Qwen3.5-4B-Q4_K_M.gguf", 2_707_513_696, "25082a7dd3776cc3c741c6347d3bd04523f05796607b3fbc32fa3a25dfa1418c"),
            projector: ("mmproj-Qwen3.5-4B-BF16.gguf", 675_568_768, "ae08d9d7eceb8f2d0672d61b5e6aa78b611f2942b55ed71d21414980cc454b91")
        ),
        lmStudio(
            id: "qwen3.5-9b", name: "Qwen3.5 9B", summary: "A good balance of speed and quality. For Macs with 16 GB of memory.", memoryGB: 16,
            repository: "Qwen3.5-9B-GGUF", revision: "1379f25c6b505a3fc737bd7818cb09389cf807c1",
            model: ("Qwen3.5-9B-Q4_K_M.gguf", 5_627_044_256, "cd76ec205963b3b33350093e6904d9de16c4e666fd104e1f632d25c7f15f2a13"),
            projector: ("mmproj-Qwen3.5-9B-BF16.gguf", 921_704_480, "330d17547bfdbcd0e7a0cb3f4b06b4ceeac0aaa1e449122d9d66ef957aeb74b3")
        ),
        lmStudio(
            id: "gemma-4-12b", name: "Gemma 4 12B", summary: "Larger and slower than Qwen3.5 9B. For Macs with 16 GB of memory.", memoryGB: 16,
            repository: "gemma-4-12B-it-QAT-GGUF", revision: "aaec3dd9d1012557147a627142759994d1fd8d37",
            model: ("gemma-4-12B-it-QAT-Q4_0.gguf", 6_975_879_008, "f568ac5de71c8fcac5d5794494388ad94db9e18b4368ca897e21b30d2448eeec"),
            projector: ("mmproj-gemma-4-12B-it-QAT-BF16.gguf", 175_115_328, "d027f45ce5522f0e4dd2f777049c9a0cd3abbfddf7f4efe5ade22610d9b9ab54")
        ),
        lmStudio(
            id: "gemma-4-26b-a4b", name: "Gemma 4 26B A4B", summary: "A large model that answers quickly. For Macs with 32 GB of memory.", memoryGB: 32,
            repository: "gemma-4-26B-A4B-it-QAT-GGUF", revision: "0100791afcfc646ad7243c5443d53870e63f0976",
            model: ("gemma-4-26B-A4B-it-QAT-Q4_0.gguf", 14_439_363_264, "a586dac572e606b1f2ad0011f7465aa1dffdb0f6516c5b5809fab35857865389"),
            projector: ("mmproj-gemma-4-26B-A4B-it-QAT-BF16.gguf", 1_194_827_840, "06429fa96309e7cf25d627f09f10eee06bd74858f723e06ad09fb66d101597fd")
        ),
        lmStudio(
            id: "qwen3.8-27b", name: "Qwen3.8 27B", summary: "Newer, and slower to answer. For Macs with 32 GB of memory.", memoryGB: 32,
            repository: "Qwen3.8-27B-GGUF", revision: "5a7da681f60570ab5b439a587e912d2e5eddb582",
            model: ("Qwen3.8-27B-Q4_K_M.gguf", 16_810_714_336, "e00082f779fa385cee8c68a3ec8833a75778cc87272240b942f74e0b8243e520"),
            projector: ("mmproj-Qwen3.8-27B-BF16.gguf", 931_145_856, "97ba9d70e7407f08c880def231fd360a312c76d0053387733f10dcf6affd75a1")
        ),
    ]

    private typealias File = (name: String, bytes: Int64, sha256: String)

    private static func lmStudio(id: String, name: String, summary: String, memoryGB: Int, repository: String, revision: String, model: File, projector: File) -> CatalogEntry {
        let base = URL(string: "https://huggingface.co/lmstudio-community/\(repository)/resolve/\(revision)/")!
        func remote(_ file: File) -> RemoteFile { .init(url: base.appending(path: file.name), bytes: file.bytes, sha256: file.sha256) }
        return .init(id: id, name: name, summary: summary, memoryGB: memoryGB, model: remote(model), projector: remote(projector))
    }
}
