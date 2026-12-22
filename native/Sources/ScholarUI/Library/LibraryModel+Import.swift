import Foundation
import ScholarCore

extension LibraryModel {
    /// One file on its way in.
    private struct Job {
        var url: URL
        var projectID: String?
        /// Set when the file belongs to the folder the project mirrors.
        var scanned: ScannedFile?
    }

    private struct FileProblem: LocalizedError {
        var errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    // MARK: Files

    /// Files or folders dropped or picked. A folder becomes a project, unless it is dropped on one:
    /// then its files are added there.
    func add(_ urls: [URL], to projectID: String?) async {
        let folders = urls.filter { Self.isFolder($0) }
        var files = urls.filter { !folders.contains($0) }
        for folder in folders {
            if projectID == nil {
                await openFolder(folder)
            } else {
                do { files += try await Self.scan(folder).map(\.url) } catch { app.errorMessage = error.localizedDescription }
            }
        }
        guard !files.isEmpty else { return }
        await finish(importing: files.map { Job(url: $0, projectID: projectID) })
    }

    /// Something dropped: files, folders or a link from a browser.
    func drop(_ urls: [URL], on projectID: String?) -> Bool {
        guard phase == .ready, !urls.isEmpty else { return false }
        let files = urls.filter(\.isFileURL)
        if !files.isEmpty {
            Task { await add(files, to: projectID) }
        } else if let link = urls.first {
            linkDestination = LinkDestination(projectID: projectID, text: link.absoluteString)
        }
        return true
    }

    func addDuplicates(_ duplicates: [ImportReport.Duplicate]) async {
        await finish(importing: duplicates.map { Job(url: $0.url, projectID: $0.projectID) }, skipsDuplicates: false)
    }

    /// Opens files in the reader, adding the ones that are new.
    func openFiles(_ urls: [URL]) async {
        let folders = urls.filter { Self.isFolder($0) }
        for folder in folders { await openFolder(folder) }
        let files = urls.filter { !folders.contains($0) }
        guard !files.isEmpty else { return }
        var existing: String?
        var report = await importFiles(files.map { Job(url: $0, projectID: nil) }) { existing = existing ?? $0 }
        // Opening a document that is already here is not worth a warning.
        report.duplicates = []
        if report.needsAttention { present(report) }
        if let id = report.addedIDs.first ?? existing { open(id) }
    }

    private func finish(importing jobs: [Job], skipsDuplicates: Bool = true) async {
        let reading = app.reader?.document.id
        let report = await importFiles(jobs, skipsDuplicates: skipsDuplicates)
        if report.needsAttention { present(report) } else { announce(added: report.addedIDs.count) }
        select(report.addedIDs)
        // While reading, a new document opens, as in the web app. Not if the reader has moved on meanwhile.
        if let reading, app.reader?.document.id == reading, let last = report.addedIDs.last { open(last) }
    }

    private func present(_ report: ImportReport) {
        if case .importReport(let shown) = dialog {
            present(.importReport(report.merging(ImportReport(addedIDs: shown.addedIDs))))
        } else {
            present(.importReport(report))
        }
    }

    private func announce(added count: Int) {
        if count > 0 { showNotice("Added \(count) \(count == 1 ? "document" : "documents")") }
    }

    private func select(_ ids: [String]) {
        guard app.reader == nil else { return }
        let added = Set(ids).intersection(rows.map(\.id))
        if !added.isEmpty { selection = added }
    }

    func cancelImport() { isImportCancelled = true }

    /// Imports run one after another. A second one started meanwhile waits and shares the progress.
    private func importFiles(
        _ jobs: [Job], skipsDuplicates: Bool = true, onDuplicate: ((String) -> Void)? = nil
    ) async -> ImportReport {
        progress = Progress(done: progress?.done ?? 0, total: (progress?.total ?? 0) + jobs.count)
        var report = ImportReport()
        let previous = lastImport
        let task = Task {
            await previous?.value
            report = await self.run(jobs, skipsDuplicates: skipsDuplicates, onDuplicate: onDuplicate)
        }
        lastImport = task
        await task.value
        if let current = progress, current.done >= current.total {
            progress = nil
            isImportCancelled = false
        }
        refreshRows()
        return report
    }

    private func run(_ jobs: [Job], skipsDuplicates: Bool, onDuplicate: ((String) -> Void)?) async -> ImportReport {
        var report = ImportReport()
        if skipsDuplicates { await factsLoaded() }
        var idsBySize: [Int64: [String]] = [:]
        for document in app.documents {
            if let bytes = bytes(of: document.id) { idsBySize[bytes, default: []].append(document.id) }
        }

        for job in jobs {
            defer { progress?.done += 1 }
            if isImportCancelled { continue }
            let name = job.url.lastPathComponent
            guard let kind = DocumentKind(filename: name) else {
                report.unsupported.append(name)
                continue
            }
            do {
                let data = try await Self.read(job.url)
                let projectID = project(job.projectID)?.id
                if skipsDuplicates, let match = await duplicate(of: data, kind: kind, in: projectID, among: idsBySize[Int64(data.count)] ?? []) {
                    report.duplicates.append(.init(url: job.url, projectID: projectID))
                    onDuplicate?(match)
                    continue
                }
                var document = Document(name: name, kind: kind, projectID: projectID)
                if let scanned = job.scanned, let projectID { document = scanned.document(projectID: projectID) }
                document.name = uniqueName(name, in: projectID)
                try await save(document, data: data)
                idsBySize[Int64(data.count), default: []].append(document.id)
                report.addedIDs.append(document.id)
            } catch {
                report.failures.append(.init(name: name, reason: error.localizedDescription))
            }
        }
        return report
    }

    private nonisolated static func read(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: url)
            guard !data.isEmpty else { throw FileProblem("The file is empty.") }
            return data
        }.value
    }

    /// The same bytes, in the same project. With no project, anywhere in the library.
    private func duplicate(of data: Data, kind: DocumentKind, in projectID: String?, among ids: [String]) async -> String? {
        let store = app.services.store
        let candidates = ids.compactMap { document($0) }
            .filter { $0.kind == kind && (projectID == nil || $0.projectID == projectID) }
            .map { ($0.id, store.fileURL(for: $0)) }
        guard !candidates.isEmpty else { return nil }
        return await Task.detached(priority: .userInitiated) {
            candidates.first { (try? Data(contentsOf: $0.1)) == data }?.0
        }.value
    }

    private func uniqueName(_ name: String, in projectID: String?) -> String {
        DocumentNaming.unique(name, among: Set(app.documents(in: projectID).map(\.name)))
    }

    private func save(_ document: Document, data: Data) async throws {
        try await app.importDocument(document, data: data)
        setFacts(FileFacts(bytes: Int64(data.count)), for: document.id)
        // The project may have been deleted while the file was being written.
        if let projectID = document.projectID, project(projectID) == nil { move([document.id], to: nil) }
    }

    // MARK: Folders

    /// Follows symbolic links.
    private static func isFolder(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path(percentEncoded: false), isDirectory: &isDirectory) && isDirectory.boolValue
    }

    private nonisolated static func scan(_ folder: URL) async throws -> [ScannedFile] {
        try await Task.detached(priority: .userInitiated) { try FolderScanner.scan(folder) }.value
    }

    private func importScanned(_ files: [ScannedFile], into projectID: String) async -> ImportReport {
        guard !files.isEmpty else { return ImportReport() }
        // Two identical files in a folder are both wanted: skipping one would report it on every rescan.
        return await importFiles(files.map { Job(url: $0.url, projectID: projectID, scanned: $0) }, skipsDuplicates: false)
    }

    /// Makes a project that mirrors a folder. A folder that is already open is rescanned instead.
    func openFolder(_ folder: URL) async {
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        let folderPath = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        if let existing = app.projects.first(where: { $0.folderPath == folderPath }) {
            app.closeReader()
            scope = .project(existing.id)
            await rescan(existing)
            return
        }
        do {
            let files = try await Self.scan(folder)
            // Two drops of one folder can overlap while it is read.
            guard !app.projects.contains(where: { $0.folderPath == folderPath }) else { return }
            let project = app.addProject(name: folder.lastPathComponent, folderPath: folderPath)
            app.closeReader()
            scope = .project(project.id)
            let report = await importScanned(files, into: project.id)
            if report.needsAttention { present(.importReport(report)) } else { announce(added: report.addedIDs.count) }
        } catch {
            app.errorMessage = error.localizedDescription
        }
    }

    /// Adds what is new in the folder and asks before removing what is gone from it.
    func rescan(_ project: Project) async {
        guard let path = project.folderPath, rescanning.insert(project.id).inserted else { return }
        defer { rescanning.remove(project.id) }
        do {
            let files = try await Self.scan(URL(filePath: path, directoryHint: .isDirectory))
            let changes = FolderScanner.changes(from: files, existing: app.documents(in: project.id))
            let report = await importScanned(changes.added, into: project.id)
            if report.needsAttention { present(.importReport(report)) }
            // Some may have been deleted or moved while files were being added.
            let removed = changes.removed.compactMap { document($0.id) }.filter { $0.projectID == project.id }
            if !removed.isEmpty { present(.removeMissing(removed, project, warning: workLost(with: removed))) }
            if !report.addedIDs.isEmpty {
                announce(added: report.addedIDs.count)
            } else if removed.isEmpty, !report.needsAttention {
                showNotice("No changes in the folder")
            }
        } catch {
            app.errorMessage = error.localizedDescription
        }
    }

    /// Names the documents that carry someone's own work.
    private func workLost(with documents: [Document]) -> String {
        let names = documents.filter {
            !app.annotations(for: $0.id).isEmpty || app.chats[.document($0.id)]?.isEmpty == false || app.tutorSessions[$0.id] != nil
        }.map(\.name)
        guard !names.isEmpty else { return "None of them have notes or chats." }
        return "These have notes or chats, which would be deleted too: \(ImportReport.list(names, limit: 10))."
    }

    // MARK: Links

    enum LinkOutcome {
        case added
        /// Nothing saved yet. Call `save` with the resource to add it regardless.
        case duplicate(ImportedResource)
    }

    func importLink(_ text: String, to projectID: String?) async throws -> LinkOutcome {
        guard let url = LinkParser.url(from: text) else {
            throw FileProblem("Enter a web address, such as https://arxiv.org/abs/1706.03762.")
        }
        let resource = try await app.services.importer.fetch(url)
        try Task.checkCancellation()
        await factsLoaded()
        let sameSize = app.documents.filter { bytes(of: $0.id) == Int64(resource.data.count) }.map(\.id)
        let isSameFile = await duplicate(of: resource.data, kind: resource.kind, in: projectID, among: sameSize) != nil
        let isSameArticle = resource.article?.url.map { address in
            app.documents(in: projectID).contains { $0.article?.url == address }
        } ?? false
        try Task.checkCancellation()
        if isSameFile || isSameArticle { return .duplicate(resource) }
        try await save(resource, to: projectID)
        return .added
    }

    func save(_ resource: ImportedResource, to projectID: String?) async throws {
        let reading = app.reader?.document.id
        let projectID = project(projectID)?.id
        let name = resource.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let document = Document(
            name: uniqueName(name.isEmpty ? "Untitled" : name, in: projectID),
            kind: resource.kind, projectID: projectID, article: resource.article
        )
        try await save(document, data: resource.data)
        refreshRows()
        select([document.id])
        if let reading, app.reader?.document.id == reading { open(document.id) }
    }
}
