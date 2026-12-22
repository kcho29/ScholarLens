import Foundation

/// A folder of its own for one test, removed afterwards.
final class TemporaryFolder: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString, directoryHint: .isDirectory)

    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }

    @discardableResult
    func write(_ text: String, to path: String) throws -> URL {
        let target = url.appending(path: path)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: target)
        return target
    }

    /// Every regular file below the folder, as relative paths.
    func files() -> [String] {
        FileManager.default.subpaths(atPath: url.path(percentEncoded: false))?.filter {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: url.appending(path: $0).path(percentEncoded: false), isDirectory: &isDirectory)
            return !isDirectory.boolValue
        }.sorted() ?? []
    }
}
