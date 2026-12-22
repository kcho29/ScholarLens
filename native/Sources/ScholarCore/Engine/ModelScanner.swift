import Foundation
import Synchronization

/// Finds chat models on disk without changing anything.
struct ModelScanner: Sendable {
    struct Folder: Sendable, Hashable {
        var url: URL
        var source: LocalModel.Source
    }

    let folders: [Folder]
    private let headers = HeaderCache()

    init(folders: [Folder]) { self.folders = folders }

    func models() -> [LocalModel] {
        var seen: Set<String> = []
        var found: [LocalModel] = []
        for folder in folders {
            Self.visit(folder.url) { directory, files in
                for model in models(in: files, source: folder.source) where seen.insert(Self.resolved(model.path)).inserted {
                    found.append(model)
                }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The vision file that belongs to a model, if there is one beside it.
    func projector(for path: String) -> String? {
        let files = Self.contents(of: URL(filePath: path).deletingLastPathComponent()).files
        return models(in: files, source: .other).first { $0.path == path }?.projectorPath
    }

    func header(_ url: URL) -> GGUF? { headers[url] }

    /// Every file of a model: all parts of a split one, or just the file.
    static func parts(of path: String) -> [URL] {
        let url = URL(filePath: path)
        guard let split = Split(url) else { return [url] }
        return split.siblings
    }

    static func bytes(_ url: URL) -> Int64 {
        let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    private func models(in files: [URL], source: LocalModel.Source) -> [LocalModel] {
        let gguf = files.filter { $0.pathExtension.lowercased() == "gguf" }
        guard !gguf.isEmpty else { return [] }
        let paths = Set(gguf.map(\.path))
        var projectors: [(url: URL, header: GGUF)] = []
        var chat: [(url: URL, name: String, bytes: Int64, header: GGUF)] = []
        for url in gguf {
            let split = Split(url)
            if let split, split.index != 1 || !split.siblings.allSatisfy({ paths.contains($0.path) }) { continue }
            guard let header = headers[url] else { continue }
            if header.isVisionProjector {
                projectors.append((url, header))
            } else if header.canChat {
                let parts = split?.siblings ?? [url]
                chat.append((url, split?.name ?? url.deletingPathExtension().lastPathComponent, parts.reduce(0) { $0 + Self.bytes($1) }, header))
            }
        }
        return chat.map { model in
            let match = projectors.filter { Self.fits($0.header, model.header) }.max { a, b in
                let (left, right) = (Self.rank(a.url, for: model.name), Self.rank(b.url, for: model.name))
                return left == right ? a.url.path > b.url.path : left < right
            }
            return LocalModel(path: model.url.path, name: model.name, bytes: model.bytes, projectorPath: match?.url.path, source: source)
        }
    }

    /// llama-server refuses a projector whose output width differs from the model's.
    private static func fits(_ projector: GGUF, _ model: GGUF) -> Bool {
        guard let output = projector.number("clip.vision.projection_dim"), let input = model.hyperparameter("embedding_length") else { return true }
        return output == input
    }

    /// Closest name first, then the smallest file that keeps full quality.
    private static func rank(_ projector: URL, for model: String) -> (Int, Int) {
        let name = projector.deletingPathExtension().lastPathComponent.lowercased()
        let bare = name.replacing("mmproj", with: "").trimmingCharacters(in: .init(charactersIn: "-_."))
        let precision = name.contains("f16") ? 2 : name.contains("f32") ? 0 : 1
        return (bare.commonPrefix(with: model.lowercased()).count, precision)
    }

    private static func resolved(_ path: String) -> String { URL(filePath: path).resolvingSymlinksInPath().path }

    private static func visit(_ root: URL, depth: Int = 0, _ body: (URL, [URL]) -> Void) {
        let contents = contents(of: root)
        body(root, contents.files)
        // Publisher/repository/quantisation is as deep as real layouts go. The limit also ends symlink loops.
        guard depth < 4 else { return }
        for folder in contents.folders { visit(folder, depth: depth + 1, body) }
    }

    private static func contents(of directory: URL) -> (files: [URL], folders: [URL]) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        var files: [URL] = [], folders: [URL] = []
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = URL(filePath: directory.path).appending(path: name)
            var isDirectory: ObjCBool = false
            // Follows symlinks.
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { continue }
            if isDirectory.boolValue { folders.append(url) } else { files.append(url) }
        }
        return (files, folders)
    }

    /// A name like `Model-00001-of-00003.gguf`.
    private struct Split {
        let name: String
        let index: Int
        let siblings: [URL]

        init?(_ url: URL) {
            guard let match = url.lastPathComponent.wholeMatch(of: /(.+)-(\d{5})-of-(\d{5})(\.gguf)/.ignoresCase()),
                  let index = Int(match.2), let count = Int(match.3), (1...999).contains(count) else { return nil }
            name = String(match.1)
            self.index = index
            let folder = url.deletingLastPathComponent()
            siblings = (1...count).map { folder.appending(path: "\(match.1)-\(String(format: "%05d", $0))-of-\(match.3)\(match.4)") }
        }
    }
}

/// Headers include the vocabulary, so reading one takes a moment. Keep them until the file changes.
private final class HeaderCache: Sendable {
    private struct Key: Hashable {
        var path: String
        var size: Int?
        var modified: Date?
    }

    private let storage = Mutex<[Key: GGUF?]>([:])

    subscript(url: URL) -> GGUF? {
        let values = try? url.resolvingSymlinksInPath().resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let key = Key(path: url.path, size: values?.fileSize, modified: values?.contentModificationDate)
        if let cached = storage.withLock({ $0[key] }) { return cached }
        let header = try? GGUF(contentsOf: url)
        storage.withLock { $0[key] = .some(header) }
        return header
    }
}

enum LMStudio {
    /// Every place LM Studio may keep models for this user.
    static func modelFolders(home: URL = .homeDirectory) -> [URL] {
        var roots = [home.appending(path: ".lmstudio"), home.appending(path: ".cache/lm-studio")]
        if let pointer = try? String(contentsOf: home.appending(path: ".lmstudio-home-pointer"), encoding: .utf8) {
            let path = pointer.trimmingCharacters(in: .whitespacesAndNewlines)
            if path.hasPrefix("/") { roots.insert(URL(filePath: path), at: 0) }
        }
        var folders: [URL] = []
        for root in roots {
            struct Settings: Decodable { var downloadsFolder: String? }
            if let data = try? Data(contentsOf: root.appending(path: "settings.json")),
               let folder = try? JSONDecoder().decode(Settings.self, from: data).downloadsFolder, folder.hasPrefix("/") {
                folders.append(URL(filePath: folder))
            }
            folders.append(root.appending(path: "models"))
        }
        var seen: Set<String> = []
        return folders.filter { seen.insert($0.resolvingSymlinksInPath().path).inserted }
    }
}
