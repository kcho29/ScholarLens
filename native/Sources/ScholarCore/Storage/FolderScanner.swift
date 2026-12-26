import Foundation

public struct ScannedFile: Sendable, Hashable {
    public var name: String
    public var kind: DocumentKind
    public var url: URL
    public var modifiedAt: Date
    /// nil when the file is there but could not be inspected.
    public var byteCount: Int64?

    /// The document to save for this file, along with the bytes at `url`.
    public func document(projectID: String) -> Document {
        Document(name: name, kind: kind, projectID: projectID, addedAt: modifiedAt, sourceName: name)
    }

    /// Still the file that was dismissed. One that cannot be inspected has not been seen to change.
    func isUnchanged(since file: DismissedFile) -> Bool {
        guard let byteCount else { return true }
        return abs(modifiedAt.timeIntervalSince(file.modifiedAt)) < 0.001 && file.byteCount ?? byteCount == byteCount
    }
}

public struct ChangedFile: Sendable, Hashable {
    public var document: Document
    public var file: ScannedFile
}

public struct FolderChanges: Sendable, Hashable {
    public var added: [ScannedFile]
    public var removed: [Document]
    /// Files saved again since they were read, with the documents made from them.
    public var changed: [ChangedFile]
    public var isEmpty: Bool { added.isEmpty && removed.isEmpty && changed.isEmpty }

    public init(added: [ScannedFile], removed: [Document], changed: [ChangedFile] = []) {
        self.added = added
        self.removed = removed
        self.changed = changed
    }
}

public enum FolderScanError: LocalizedError, Equatable {
    case notFound(String)
    case volumeNotMounted(String)
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let name): "The folder “\(name)” could not be found. If it was moved or renamed, open it again from its new location."
        case .volumeNotMounted(let name): "The disk with the folder “\(name)” is not connected. Connect it and try again."
        case .unreadable(let name): "ScholarLens could not read the folder “\(name)”. Allow access in System Settings > Privacy & Security > Files and Folders, then try again."
        }
    }
}

/// Reads folders and never changes them.
public enum FolderScanner {
    /// Supported files directly inside the folder, in Finder order. Throws rather than report a folder it could not
    /// read as empty.
    public static func scan(_ folder: URL) throws -> [ScannedFile] {
        let name = folder.lastPathComponent
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path(percentEncoded: false), isDirectory: &isDirectory), isDirectory.boolValue else {
            // The disk may be connected even though the folder is gone from it.
            let disk = URL(filePath: "/" + folder.pathComponents.dropFirst().prefix(2).joined(separator: "/"))
            throw isOnMissingVolume(folder, volume: volume(of: disk)) ? FolderScanError.volumeNotMounted(name) : .notFound(name)
        }
        let resolved = folder.resolvingSymlinksInPath()
        guard !isOnMissingVolume(resolved, volume: volume(of: resolved)) else {
            throw FolderScanError.volumeNotMounted(name)
        }
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: resolved, includingPropertiesForKeys: [.contentModificationDateKey], options: .skipsHiddenFiles)
        } catch {
            throw FolderScanError.unreadable(name)
        }
        return urls.compactMap { url in
            guard let kind = DocumentKind(filename: url.lastPathComponent) else { return nil }
            let target = url.resolvingSymlinksInPath()
            // Anything that cannot be inspected still counts as present, so it is never taken for removed.
            let values = try? target.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey])
            guard values?.isDirectory != true else { return nil }
            // A link to nothing resolves to itself, and its own size says nothing about the file.
            let size = values?.isRegularFile == true ? values?.fileSize : nil
            return ScannedFile(name: url.lastPathComponent, kind: kind, url: url, modifiedAt: values?.contentModificationDate ?? .now, byteCount: size.map(Int64.init))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Compares a scan with the documents already in the project. Files are matched by name. Documents that did not
    /// come from the folder are never listed as removed or changed.
    ///
    /// A document carries its file's date, so a different date means the file was saved again. `storedSize` also
    /// catches a file replaced by another with the same date. Dismissed files are not listed until they change.
    public static func changes(
        from files: [ScannedFile], existing documents: [Document], dismissed: [DismissedFile] = [], storedSize: (Document) -> Int64? = { _ in nil }
    ) -> FolderChanges {
        let onDisk = Set(files.map(\.name))
        let known = Set(documents.map { $0.sourceName ?? $0.name })
        let filesByName = Dictionary(files.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        let changed = documents.compactMap { document -> ChangedFile? in
            guard let file = document.sourceName.flatMap({ filesByName[$0] }), let size = file.byteCount else { return nil }
            let isSameDate = abs(file.modifiedAt.timeIntervalSince(document.addedAt)) < 0.001
            let isSameSize = storedSize(document).map { $0 == size } ?? true
            return isSameDate && isSameSize ? nil : ChangedFile(document: document, file: file)
        }
        return FolderChanges(
            added: files.filter { file in
                !known.contains(file.name) && !dismissed.contains { $0.name == file.name && file.isUnchanged(since: $0) }
            },
            removed: documents.filter { document in document.sourceName.map { !onDisk.contains($0) } ?? false },
            changed: changed
        )
    }

    private static func volume(of url: URL) -> URL? { try? url.resourceValues(forKeys: [.volumeURLKey]).volume }

    /// An ejected disk can leave an empty folder in /Volumes, which really belongs to the startup disk.
    static func isOnMissingVolume(_ folder: URL, volume: URL?) -> Bool {
        folder.pathComponents.starts(with: ["/", "Volumes"]) && folder.pathComponents.count > 2
            && (volume == nil || volume?.path(percentEncoded: false) == "/")
    }
}
