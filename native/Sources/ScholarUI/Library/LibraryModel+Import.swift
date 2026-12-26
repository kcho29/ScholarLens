import Foundation
import ScholarCore

extension LibraryModel {
    /// One file on its way in.
    private struct Job {
        var url: URL
        var projectID: String?
        /// Set when the file belongs to the folder the project mirrors.
        var scanned: ScannedFile?
        /// The project's folder revision when it was scanned.
        var revision = 0
    }

    private struct FileProblem: LocalizedError {
        var errorDescription: String?
        init(_ description: String) { errorDescription = description }
    }

    // MARK: Files

    /// Files or folders dropped or picked. A folder becomes a project, unless it is dropped on one:
    /// then its files are added there.
    func add(_ urls: [URL], to projectID: String?) async {
        let clearing = app.clearings
        let folders = urls.filter { Self.isFolder($0) }
        var files = urls.filter { !folders.contains($0) }
        for folder in folders {
            if projectID == nil {
                await openFolder(folder, since: clearing)
            } else {
                do { files += try await Self.scan(folder).map(\.url) } catch { app.errorMessage = error.localizedDescription }
            }
        }
        guard !files.isEmpty else { return }
        await finish(importing: files.map { Job(url: $0, projectID: projectID) }, since: clearing)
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
        await finish(importing: duplicates.map { Job(url: $0.url, projectID: $0.projectID) }, skipsDuplicates: false, since: app.clearings)
    }

    /// Opens files in the reader, adding the ones that are new.
    func openFiles(_ urls: [URL]) async {
        let clearing = app.clearings
        let folders = urls.filter { Self.isFolder($0) }
        for folder in folders { await openFolder(folder, since: clearing) }
        let files = urls.filter { !folders.contains($0) }
        guard !files.isEmpty else { return }
        var existing: String?
        var report = await importFiles(files.map { Job(url: $0, projectID: nil) }, since: clearing) { existing = existing ?? $0 }
        // Opening a document that is already here is not worth a warning.
        report.duplicates = []
        if report.needsAttention { present(report) }
        if let id = report.addedIDs.first ?? existing { open(id) }
    }

    private func finish(importing jobs: [Job], skipsDuplicates: Bool = true, since clearing: Int) async {
        let reading = app.reader?.document.id
        let report = await importFiles(jobs, skipsDuplicates: skipsDuplicates, since: clearing)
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
    /// `clearing` is `AppModel.clearings` when the import was asked for.
    private func importFiles(
        _ jobs: [Job], skipsDuplicates: Bool = true, since clearing: Int, onDuplicate: ((String) -> Void)? = nil
    ) async -> ImportReport {
        progress = Progress(done: progress?.done ?? 0, total: (progress?.total ?? 0) + jobs.count)
        var report = ImportReport()
        let previous = lastImport
        let task = Task {
            await previous?.value
            report = await self.run(jobs, skipsDuplicates: skipsDuplicates, since: clearing, onDuplicate: onDuplicate)
        }
        lastImport = task
        await task.value
        if let current = progress, current.done >= current.total {
            progress = nil
            isImportCancelled = false
        }
        refreshRows()
        // Nothing it could tell about is left.
        return app.clearings == clearing ? report : ImportReport()
    }

    private func run(_ jobs: [Job], skipsDuplicates: Bool, since clearing: Int, onDuplicate: ((String) -> Void)?) async -> ImportReport {
        var report = ImportReport()
        if skipsDuplicates { await factsLoaded() }
        var idsBySize: [Int64: [String]] = [:]
        for document in app.documents {
            if let bytes = bytes(of: document.id) { idsBySize[bytes, default: []].append(document.id) }
        }

        for job in jobs {
            defer { progress?.done += 1 }
            if isImportCancelled {
                report.wasCancelled = true
                continue
            }
            if app.clearings != clearing || !isWanted(job) { continue }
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
                guard app.clearings == clearing else { continue }
                try await save(document, data: data)
                // The folder was changed or unlinked while the file was being written.
                if !isWanted(job), let saved = self.document(document.id) { detach([saved]) }
                idsBySize[Int64(data.count), default: []].append(document.id)
                report.addedIDs.append(document.id)
            } catch {
                report.failures.append(.init(name: name, reason: error.localizedDescription))
            }
        }
        return report
    }

    /// Files of a folder go with its project, for as long as the project mirrors that folder.
    private func isWanted(_ job: Job) -> Bool {
        guard job.scanned != nil else { return true }
        return project(job.projectID)?.folderPath != nil && job.projectID.map { folderRevisions[$0, default: 0] } == job.revision
    }

    private nonisolated static func read(_ url: URL) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: url)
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

    static func path(of folder: URL) -> String {
        let path = folder.standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    private nonisolated static func scan(_ folder: URL) async throws -> [ScannedFile] {
        try await Task.detached(priority: .userInitiated) { try FolderScanner.scan(folder) }.value
    }

    func projectMirroring(_ folderPath: String) -> Project? { app.projects.first { $0.folderPath == folderPath } }

    private func importScanned(_ files: [ScannedFile], into projectID: String, since clearing: Int) async -> ImportReport {
        guard !files.isEmpty else { return ImportReport() }
        // Two identical files in a folder are both wanted: skipping one would report it on every rescan.
        let revision = folderRevisions[projectID, default: 0]
        return await importFiles(files.map { Job(url: $0.url, projectID: projectID, scanned: $0, revision: revision) }, skipsDuplicates: false, since: clearing)
    }

    /// Makes a project that mirrors a folder. A folder that is already open is rescanned instead.
    func openFolder(_ folder: URL) async { await openFolder(folder, since: app.clearings) }

    private func openFolder(_ folder: URL, since clearing: Int) async {
        guard app.clearings == clearing else { return }
        let folderPath = Self.path(of: folder)
        if let existing = projectMirroring(folderPath) {
            show(existing)
            await rescan(existing)
            return
        }
        do {
            let files = try await Self.scan(folder)
            // Two drops of one folder can overlap while it is read.
            guard app.clearings == clearing, projectMirroring(folderPath) == nil else { return }
            let project = app.addProject(name: folder.lastPathComponent, folderPath: folderPath)
            show(project)
            let report = await importScanned(files, into: project.id, since: clearing)
            if report.needsAttention { present(.importReport(report)) } else { announce(added: report.addedIDs.count) }
        } catch {
            app.errorMessage = error.localizedDescription
        }
    }

    /// Adds what is new in the folder and asks before removing what is gone from it.
    func rescan(_ project: Project) async {
        guard self.project(project.id)?.folderPath != nil, rescanning.insert(project.id).inserted else { return }
        defer { rescanning.remove(project.id) }
        // Read again when the folder was changed meanwhile.
        while let current = self.project(project.id), let path = current.folderPath {
            let revision = folderRevisions[project.id, default: 0]
            await rescan(current, at: path, revision: revision)
            if folderRevisions[project.id, default: 0] == revision { break }
        }
    }

    private func rescan(_ project: Project, at path: String, revision: Int) async {
        let clearing = app.clearings
        // False once the project or its folder is no longer the one being read.
        func isCurrent() -> Bool {
            app.clearings == clearing && self.project(project.id) != nil && folderRevisions[project.id, default: 0] == revision
        }
        do {
            let files = try await Self.scan(URL(filePath: path, directoryHint: .isDirectory))
            await factsLoaded()
            guard isCurrent() else { return }
            let documents = app.documents(in: project.id)
            let isNew = newlyLinked.contains(project.id)
            // In a new folder a file with the name of a document may be something else, so only the contents count.
            var found = FolderScanner.changes(
                from: files, existing: isNew ? documents.filter { $0.sourceName != nil } : documents,
                dismissed: self.project(project.id)?.dismissedFiles ?? []
            ) { bytes(of: $0.id) }
            if isNew { found.removed += documents.filter { $0.sourceName == nil } }
            var changes = await followRenames(in: found, while: isCurrent)
            guard isCurrent() else { return }
            if isNew { changes.removed.removeAll { $0.sourceName == nil } }
            var report = await importScanned(changes.added, into: project.id, since: clearing)
            guard isCurrent() else { return }
            // Until all of it is in, a file that is missing must not be taken for the document that shares its name.
            if !report.wasCancelled, report.failures.isEmpty { newlyLinked.remove(project.id) }
            forgetDismissed(Set(app.documents(in: project.id).compactMap(\.sourceName)), in: project.id)
            let updated = await update(changes.changed, failures: &report.failures, while: isCurrent)
            guard isCurrent() else { return }
            if report.needsAttention { present(.importReport(report)) }
            // Some may have been deleted or moved while files were being added.
            let removed = stillMissing(changes.removed, from: project)
            if !removed.isEmpty { present(.removeMissing(removed, project, warning: workLost(with: removed))) }
            var news: [String] = []
            if !report.addedIDs.isEmpty { news.append("Added \(report.addedIDs.count)") }
            if updated > 0 { news.append("Updated \(updated)") }
            if !news.isEmpty {
                showNotice(news.joined(separator: ", "))
            } else if removed.isEmpty, !report.needsAttention {
                showNotice(report.wasCancelled ? "Rescan cancelled" : "No changes in the folder")
            }
        } catch {
            guard isCurrent() else { return }
            if case FolderScanError.notFound = error {
                present(.locateFolder(project, reason: error.localizedDescription))
            } else {
                app.errorMessage = error.localizedDescription
            }
        }
    }

    /// Points a project at a folder: another one, or the same one where it is now. In another one the documents are
    /// matched by their contents alone, and none is replaced.
    func link(_ project: Project, to folder: URL, isSameFolder: Bool = false) async {
        guard var current = self.project(project.id) else { return }
        let path = Self.path(of: folder)
        if let owner = projectMirroring(path), owner.id != current.id { return present(.folderInUse(owner)) }
        if path != current.folderPath {
            current.folderPath = path
            if !isSameFolder {
                current.dismissedFiles = nil
                newlyLinked.insert(current.id)
                detach(app.documents(in: current.id))
            }
            app.update(current)
            folderRevisions[current.id, default: 0] += 1
        }
        await rescan(current)
    }

    /// A file renamed on disk looks like one removed and one added. When the contents match, the document follows
    /// its file and keeps its notes.
    private func followRenames(in found: FolderChanges, while isCurrent: () -> Bool) async -> FolderChanges {
        guard !found.added.isEmpty, !found.removed.isEmpty else { return found }
        let store = app.services.store
        let renames = await Task.detached(priority: .userInitiated) {
            var files = found.added
            return found.removed.compactMap { document -> (Document, ScannedFile)? in
                let stored = store.fileURL(for: document).path(percentEncoded: false)
                func isSame(_ file: ScannedFile) -> Bool {
                    file.kind == document.kind && FileManager.default.contentsEqual(atPath: file.url.path(percentEncoded: false), andPath: stored)
                }
                // Of several copies, the one with its own name.
                guard let index = files.firstIndex(where: { $0.name == document.name && isSame($0) }) ?? files.firstIndex(where: isSame) else { return nil }
                return (document, files.remove(at: index))
            }
        }.value
        guard isCurrent() else { return found }
        var changes = found
        for (old, file) in renames {
            guard var document = document(old.id), document.projectID == old.projectID, document.sourceName == old.sourceName else { continue }
            if document.name == document.sourceName { document.name = file.name }
            document.sourceName = file.name
            document.addedAt = file.modifiedAt
            app.update(document)
            changes.added.removeAll { $0.url == file.url }
            changes.removed.removeAll { $0.id == old.id }
        }
        return changes
    }

    /// Reads edited files again. Returns how many really differ: some were only touched.
    private func update(_ changed: [ChangedFile], failures: inout [ImportReport.Failure], while isCurrent: () -> Bool) async -> Int {
        var count = 0
        let store = app.services.store
        for change in changed {
            do {
                let stored = store.fileURL(for: change.document)
                let data = try await Self.read(change.file.url)
                let isSame = await Task.detached { (try? Data(contentsOf: stored)) == data }.value
                // Look it up again: it may have been renamed, moved or deleted meanwhile.
                guard isCurrent(), var document = document(change.document.id), document.projectID == change.document.projectID,
                      document.sourceName == change.document.sourceName else { continue }
                document.addedAt = change.file.modifiedAt
                if isSame {
                    app.update(document)
                } else if data.isEmpty {
                    throw FileProblem("The file is now empty, so the earlier version was kept.")
                } else {
                    try await app.replaceContents(of: document, with: data)
                    setFacts(FileFacts(bytes: Int64(data.count)), for: document.id)
                    count += 1
                }
            } catch {
                failures.append(.init(name: change.file.name, reason: error.localizedDescription))
            }
        }
        return count
    }

    /// Names the documents that carry someone's own work.
    func workLost(with documents: [Document]) -> String {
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
        let clearing = app.clearings
        let resource = try await app.services.importer.fetch(url)
        try Task.checkCancellation()
        await factsLoaded()
        let sameSize = app.documents.filter { bytes(of: $0.id) == Int64(resource.data.count) }.map(\.id)
        let isSameFile = await duplicate(of: resource.data, kind: resource.kind, in: projectID, among: sameSize) != nil
        let isSameArticle = resource.article?.url.map { address in
            app.documents(in: projectID).contains { $0.article?.url == address }
        } ?? false
        try Task.checkCancellation()
        guard app.clearings == clearing else { throw LibraryCleared() }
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
