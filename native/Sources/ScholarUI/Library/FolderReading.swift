import Foundation
import ScholarCore

/// Lists the supported files directly inside a folder. The one place the library asks the disk
/// what a folder holds, so a different scanner can be supplied to `LibraryModel`.
public typealias FolderReader = @Sendable (URL) async throws -> [URL]

public enum FolderReading {
    /// Subfolders are not searched, as in the web app. Throws when the folder is missing or unreadable,
    /// so that is never mistaken for an empty folder.
    public static let topLevel: FolderReader = { folder in
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default
                .contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                .filter { DocumentKind(filename: $0.lastPathComponent) != nil && !isFolder($0) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }.value
    }

    /// Follows symbolic links.
    static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }
}

/// What changed between a project and the folder it mirrors.
struct FolderChanges: Equatable {
    var added: [URL]
    var missing: [Document]

    /// Files and documents pair up by name, as in the web app.
    init(files: [URL], documents: [Document]) {
        let onDisk = Set(files.map(\.lastPathComponent))
        let known = Set(documents.map(\.name))
        added = files.filter { !known.contains($0.lastPathComponent) }
        missing = documents.filter { !onDisk.contains($0.name) }
    }

    /// Pairs up the leftovers whose contents match, so renaming a document or its file
    /// does not look like one removal and one addition.
    func matchingRenames(fileURL: (Document) -> URL) -> FolderChanges {
        var result = self
        for document in missing {
            let stored = fileURL(document).path
            guard let index = result.added.firstIndex(where: {
                DocumentKind(filename: $0.lastPathComponent) == document.kind
                    && FileManager.default.contentsEqual(atPath: $0.path, andPath: stored)
            }) else { continue }
            result.added.remove(at: index)
            result.missing.removeAll { $0.id == document.id }
        }
        return result
    }
}
