import CryptoKit
import Foundation

public enum LibraryStoreError: LocalizedError, Equatable {
    case newerSchema(Int)

    public var errorDescription: String? {
        switch self {
        case .newerSchema: "It was saved by a newer version of ScholarLens. Update the app to open it."
        }
    }
}

/// The library as a folder of small JSON files, one per record, with the original documents beside them.
///
///     library.json               schema version
///     settings.json
///     reading-positions.json
///     projects/  documents/      one record each
///     annotations/  chats/  tutor/   one file per owner
///     files/                     original bytes
///     damaged/                   records that could not be read, kept for recovery
public actor FileLibraryStore: LibraryStore {
    static let schemaVersion = 1

    public nonisolated let root: URL
    private var isSchemaChecked = false
    private var setAsideRecords: [String] = []

    public init(root: URL = FileLibraryStore.defaultRoot()) { self.root = root }

    /// `SCHOLARLENS_HOME` when set, otherwise Application Support.
    public static func defaultRoot(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let home = environment["SCHOLARLENS_HOME"], !home.isEmpty {
            return URL(filePath: (home as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory.appending(path: "ScholarLens", directoryHint: .isDirectory)
    }

    // MARK: Loading

    public func load() throws -> LibrarySnapshot {
        setAsideRecords = []
        try checkSchema()

        var snapshot = LibrarySnapshot()
        snapshot.projects = try records(in: .projects, template: RecordTemplate.project) { Self.filename(for: $0.id) }
            .sorted { ($0.createdAt, $0.id) < ($1.createdAt, $1.id) }
        snapshot.documents = try records(in: .documents, template: RecordTemplate.document) { Self.filename(for: $0.id) }
            .sorted { ($0.addedAt, $0.id) < ($1.addedAt, $1.id) }
        snapshot.annotations = try owned(in: .annotations, owner: "", template: RecordTemplate.annotations, name: Self.filename)
        snapshot.chats = try owned(in: .chats, owner: .document(""), template: RecordTemplate.messages, name: Self.filename)
        snapshot.tutorSessions = try owned(in: .tutor, owner: "", template: RecordTemplate.tutorSession, name: Self.filename)
        snapshot.readingPositions = try loadPositions()
        snapshot.settings = try loadSettings()
        snapshot.damagedRecords = setAsideRecords
        return snapshot
    }

    private func loadPositions() throws -> [String: Int] {
        try single(positionsURL) { try JSONDecoder().decode([String: Int].self, from: $0) } ?? [:]
    }

    private func loadSettings() throws -> AppSettings {
        guard let data = try contents(of: settingsURL) else { return AppSettings() }
        if let settings = try? RecordCoding.decode(data, template: AppSettings()) { return settings }
        try setAside(settingsURL)
        let salvaged = RecordCoding.salvageSettings(data)
        try write(RecordCoding.encode(salvaged), to: settingsURL)
        return salvaged
    }

    // MARK: Projects and documents

    public func save(_ project: Project) throws {
        try write(project, to: url(.projects, Self.filename(for: project.id)))
    }

    public func deleteProject(_ id: String) throws {
        try checkSchema()
        try remove(url(.projects, Self.filename(for: id)))
        try remove(url(.chats, Self.filename(for: ChatKey.project(id))))
    }

    public func save(_ document: Document, data: Data?) throws {
        try checkSchema()
        // Bytes first: a crash in between leaves an unused file, never a document without its contents.
        let target = fileURL(for: document)
        if let data {
            try write(data, to: target)
        } else if !exists(target), let previous = storedFiles(for: document.id).first {
            // The kind changed, and the extension with it.
            try FileManager.default.moveItem(at: previous, to: target)
        }
        try write(document, to: url(.documents, Self.filename(for: document.id)))
        for stale in storedFiles(for: document.id) where stale != target { try remove(stale) }
    }

    public func deleteDocument(_ id: String) throws {
        try checkSchema()
        let name = Self.filename(for: id)
        try remove(url(.documents, name))
        for file in storedFiles(for: id) { try remove(file) }
        try remove(url(.annotations, name))
        try remove(url(.chats, Self.filename(for: ChatKey.document(id))))
        try remove(url(.tutor, name))
        if var positions = try contents(of: positionsURL).flatMap({ try? JSONDecoder().decode([String: Int].self, from: $0) }),
           positions.removeValue(forKey: id) != nil {
            try save(readingPositions: positions)
        }
    }

    /// Deletes damaged records that were set aside, except settings, and files that no document owns any more.
    /// Only for clearing the library: until then they are what a person could recover.
    public func removeLeftovers() throws {
        try checkSchema()
        for url in try contents(of: .damaged) where !url.lastPathComponent.hasPrefix("settings-") { try remove(url) }
        for url in try contents(of: .files) where !exists(self.url(.documents, url.deletingPathExtension().lastPathComponent)) { try remove(url) }
    }

    public nonisolated func fileURL(for document: Document) -> URL {
        file(document.id, document.kind.storedExtension)
    }

    // MARK: Everything attached to them

    public func save(_ annotations: [Annotation], for documentID: String) throws {
        let target = url(.annotations, Self.filename(for: documentID))
        if annotations.isEmpty { return try removeChecked(target) }
        try write(Owned(owner: documentID, value: annotations), to: target)
    }

    public func save(_ messages: [ChatMessage], for key: ChatKey) throws {
        let target = url(.chats, Self.filename(for: key))
        if messages.isEmpty { return try removeChecked(target) }
        try write(Owned(owner: key, value: messages), to: target)
    }

    public func save(_ session: TutorSession?, for documentID: String) throws {
        let target = url(.tutor, Self.filename(for: documentID))
        guard let session else { return try removeChecked(target) }
        try write(Owned(owner: documentID, value: session), to: target)
    }

    public func save(readingPositions: [String: Int]) throws { try write(readingPositions, to: positionsURL) }

    public func save(_ settings: AppSettings) throws { try write(settings, to: settingsURL) }

    // MARK: Merging

    /// Runs without suspending, so no other write can land between reading a record and replacing it.
    public func merge(_ record: ImportedRecord) throws -> MergeResult {
        try checkSchema()
        var library = try stored(for: record)
        let result = library.merge(record)
        guard case .added = result else { return result }
        switch record {
        case .project(let project): try save(project)
        case .document(_, let file):
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return .unreadableFile }
            for document in library.documents { try save(document, data: data) }
        case .annotations(_, let id): try save(library.annotations[id] ?? [], for: id)
        case .chat(_, let key): try save(library.chats[key] ?? [], for: key)
        case .tutorSession(_, let id): try save(library.tutorSessions[id], for: id)
        case .readingPositions: try save(readingPositions: library.readingPositions)
        case .settings: try save(library.settings)
        }
        return result
    }

    /// Only the part of the library that merging this record looks at.
    private func stored(for record: ImportedRecord) throws -> LibrarySnapshot {
        var library = LibrarySnapshot()
        func addProject(_ id: String) throws {
            if let project = try self.record(in: .projects, Self.filename(for: id), template: RecordTemplate.project) { library.projects.append(project) }
        }
        func addDocument(_ id: String) throws {
            if let document = try self.record(in: .documents, Self.filename(for: id), template: RecordTemplate.document) { library.documents.append(document) }
        }
        switch record {
        case .project(let project):
            try addProject(project.id)
        case .document(let document, _):
            try addDocument(document.id)
            if let id = document.projectID { try addProject(id) }
        case .annotations(_, let id):
            try addDocument(id)
            library.annotations[id] = try self.record(in: .annotations, Self.filename(for: id), template: Owned(owner: id, value: RecordTemplate.annotations))?.value
        case .chat(_, let key):
            switch key {
            case .project(let id): try addProject(id)
            case .document(let id): try addDocument(id)
            }
            library.chats[key] = try self.record(in: .chats, Self.filename(for: key), template: Owned(owner: key, value: RecordTemplate.messages))?.value
        case .tutorSession(_, let id):
            try addDocument(id)
            library.tutorSessions[id] = try self.record(in: .tutor, Self.filename(for: id), template: Owned(owner: id, value: RecordTemplate.tutorSession))?.value
        case .readingPositions(let positions):
            for id in positions.keys { try addDocument(id) }
            library.readingPositions = try loadPositions()
        case .settings:
            library.settings = try loadSettings()
        }
        return library
    }

    private func record<T: Codable>(in folder: Folder, _ name: String, template: T) throws -> T? {
        try single(url(folder, name)) { try RecordCoding.decode($0, template: template) }
    }

    // MARK: Names

    private enum Folder: String { case projects, documents, annotations, chats, tutor, files, damaged }

    /// Ids can come from imported data, so they never reach the file system as they are. Names stay distinct on a
    /// case-insensitive volume: anything but plain lowercase gets a hash, after a "~" that plain names cannot contain.
    static func filename(for id: String) -> String {
        func isPlain(_ character: Character) -> Bool {
            ("a"..."z").contains(character) || ("0"..."9").contains(character) || character == "-"
        }
        if !id.isEmpty, id.count <= 100, id.allSatisfy(isPlain) { return id }
        let hash = SHA256.hash(data: Data(id.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return id.lowercased().filter(isPlain).prefix(40) + "~" + hash
    }

    private static func filename(for key: ChatKey) -> String {
        switch key {
        case .project(let id): "project-" + filename(for: id)
        case .document(let id): "document-" + filename(for: id)
        }
    }

    private nonisolated func url(_ folder: Folder, _ name: String) -> URL {
        root.appending(path: "\(folder.rawValue)/\(name).json", directoryHint: .notDirectory)
    }

    private nonisolated func file(_ id: String, _ fileExtension: String) -> URL {
        root.appending(path: "\(Folder.files.rawValue)/\(Self.filename(for: id)).\(fileExtension)", directoryHint: .notDirectory)
    }

    private var settingsURL: URL { root.appending(path: "settings.json", directoryHint: .notDirectory) }
    private var positionsURL: URL { root.appending(path: "reading-positions.json", directoryHint: .notDirectory) }

    private func storedFiles(for id: String) -> [URL] {
        Set(DocumentKind.allCases.map(\.storedExtension)).map { file(id, $0) }.filter(exists)
    }

    // MARK: Files

    private struct Manifest: Codable { var schemaVersion: Int }

    /// Refuses to touch a library written by a later version, whose records this one could damage.
    private func checkSchema() throws {
        guard !isSchemaChecked else { return }
        let manifestURL = root.appending(path: "library.json", directoryHint: .notDirectory)
        if let manifest = try single(manifestURL, decode: { try JSONDecoder().decode(Manifest.self, from: $0) }) {
            guard manifest.schemaVersion <= Self.schemaVersion else { throw LibraryStoreError.newerSchema(manifest.schemaVersion) }
        } else {
            try write(RecordCoding.encode(Manifest(schemaVersion: Self.schemaVersion)), to: manifestURL)
        }
        isSchemaChecked = true
    }

    private func write(_ value: some Encodable, to url: URL) throws {
        try checkSchema()
        try write(RecordCoding.encode(value), to: url)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func removeChecked(_ url: URL) throws {
        try checkSchema()
        try remove(url)
    }

    private func remove(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) }
        catch CocoaError.fileNoSuchFile {}
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }

    /// nil when there is no such file. Any other failure throws: it may be temporary, so it does not mean damage.
    private func contents(of url: URL) throws -> Data? {
        do { return try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
    }

    private func contents(of folder: Folder) throws -> [URL] {
        let directory = root.appending(path: folder.rawValue, directoryHint: .isDirectory)
        guard exists(directory) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
    }

    private func single<T>(_ url: URL, decode: (Data) throws -> T) throws -> T? {
        guard let data = try contents(of: url) else { return nil }
        if let value = try? decode(data) { return value }
        try setAside(url)
        return nil
    }

    /// `name` recomputes a record's filename, which catches copies left by other software.
    private func records<T: Codable>(in folder: Folder, template: T, name: (T) -> String) throws -> [T] {
        try contents(of: folder)
            .filter { $0.pathExtension == "json" && !$0.hasDirectoryPath }
            .compactMap { url in
                try single(url) { data in
                    let record = try RecordCoding.decode(data, template: template)
                    guard name(record) == url.deletingPathExtension().lastPathComponent else { throw CocoaError(.fileReadCorruptFile) }
                    return record
                }
            }
    }

    private func owned<Owner: Hashable & Codable & Sendable, Value: Codable & Sendable>(in folder: Folder, owner: Owner, template: Value, name: (Owner) -> String) throws -> [Owner: Value] {
        let list = try records(in: folder, template: Owned(owner: owner, value: template)) { name($0.owner) }
        return Dictionary(list.map { ($0.owner, $0.value) }, uniquingKeysWith: { first, _ in first })
    }

    /// If this fails the load fails too, because the next save would overwrite the damaged record.
    private func setAside(_ url: URL) throws {
        let parent = url.deletingLastPathComponent().lastPathComponent
        let prefix = Folder(rawValue: parent).map { $0.rawValue + "-" } ?? ""
        let stem = url.deletingPathExtension().lastPathComponent
        let name = "\(prefix)\(stem)-\(UUID().uuidString.prefix(8))"
        let target = self.url(.damaged, name)
        try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: url, to: target)
        setAsideRecords.append(target.lastPathComponent)
    }
}

extension DocumentKind {
    var storedExtension: String {
        switch self {
        case .pdf: "pdf"
        case .text: "txt"
        case .markdown: "md"
        case .html, .web: "html"
        case .pptx: "pptx"
        }
    }
}
