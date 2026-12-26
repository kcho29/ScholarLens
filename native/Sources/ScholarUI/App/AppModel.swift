import Foundation
import Observation
import ScholarCore

/// The library and everything saved with it. Views change state only through these methods,
/// which update memory first and then persist in order.
///
/// Edits save whole lists, so memory must always hold everything the store does. Anything else that adds to the
/// library while it is open goes through `merge`, never straight to the store.
@MainActor @Observable
public final class AppModel {
    public private(set) var projects: [Project] = []
    public private(set) var documents: [Document] = [] {
        // The one place the search index learns about changes. It compares, so repeated calls cost little.
        didSet { updateIndex() }
    }
    public private(set) var annotations: [String: [Annotation]] = [:]
    public private(set) var chats: [ChatKey: [ChatMessage]] = [:]
    public private(set) var tutorSessions: [String: TutorSession] = [:]
    public private(set) var readingPositions: [String: Int] = [:]
    public private(set) var settings = AppSettings()
    public private(set) var isLoaded = false
    /// Files the last load could not read and set aside.
    public private(set) var damagedRecords: [String] = []

    /// nil means every document.
    public var selectedProjectID: String?
    /// The open document. nil shows the library.
    public private(set) var reader: ReaderSession? {
        didSet { if let oldValue { railTab = oldValue.railTab } }
    }
    /// The chosen tab carries over from one document to the next.
    @ObservationIgnored private var railTab = RailTab.marginalia
    /// Shown as an alert by the root view.
    public var errorMessage: String?
    /// Goes up when the library is cleared. An import that began under an earlier count must add nothing more.
    @ObservationIgnored public internal(set) var clearings = 0

    /// Drafts and answers in progress. They outlive the views that show them.
    @ObservationIgnored public let conversations = Conversations()
    @ObservationIgnored let paneActions = PaneActions()
    @ObservationIgnored public let services: AppServices
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var writeCount = 0
    /// What the last attempt could not save. Memory has it, and it is tried again with the next change and at the end.
    @ObservationIgnored private var unsaved: Set<Record> = []
    /// Goes up when a document's file has been replaced.
    private(set) var fileRevisions: [String: Int] = [:]
    @ObservationIgnored private(set) lazy var settingsEditor = SettingsEditor(app: self)
    @ObservationIgnored private(set) lazy var quickOpen = QuickOpenModel(app: self)
    @ObservationIgnored private(set) lazy var modelManager = ModelManager(app: self)
    @ObservationIgnored private(set) lazy var marginalia = MarginaliaThreads(app: self)

    public init(services: AppServices) { self.services = services }

    /// Reads the library from the store. Starts over when something changed meanwhile, because what was read is then
    /// out of date, and even showing it briefly would let the next edit save it.
    public func load() async {
        do {
            var saved: LibrarySnapshot
            var seen: Int
            repeat {
                // Counted before waiting, so that a write queued during the wait counts as a change.
                seen = writeCount
                await flush()
                saved = try await services.store.load()
            } while writeCount != seen
            for record in unsaved { keep(record, in: &saved) }
            projects = saved.projects
            documents = saved.documents
            annotations = saved.annotations
            chats = saved.chats
            tutorSessions = saved.tutorSessions
            readingPositions = saved.readingPositions
            settings = saved.settings
            settings.geminiModel = GeminiModel.current(settings.geminiModel)
            damagedRecords = saved.damagedRecords
            isLoaded = true
        } catch {
            // Leave isLoaded false: writing now could replace a library we failed to read.
            errorMessage = "Your library could not be opened. \(error.localizedDescription)"
        }
    }

    /// Combines one imported record with the library. Memory changes at once and the store repeats the same step in
    /// its turn, so edits made before are kept and edits made after already include what was imported.
    /// When this throws, memory may be ahead of the store: call `load()`.
    func merge(_ record: ImportedRecord) async throws -> MergeResult {
        guard isLoaded else { throw CocoaError(.fileWriteUnknown) }
        var library = LibrarySnapshot()
        library.projects = projects
        library.documents = documents
        library.annotations = annotations
        library.chats = chats
        library.tutorSessions = tutorSessions
        library.readingPositions = readingPositions
        library.settings = settings
        let result = library.merge(record)
        guard case .added = result else { return result }

        switch record {
        case .document(let document, _): return try await mergeDocument(document, record)
        case .project: projects = library.projects
        case .annotations: annotations = library.annotations
        case .chat: chats = library.chats
        case .tutorSession: tutorSessions = library.tutorSessions
        case .readingPositions: readingPositions = library.readingPositions
        case .settings: settings = library.settings
        }
        _ = try await enqueue { try await $0.merge(record) }.value
        return result
    }

    /// A document appears only once its file is in place, so that it can be opened.
    private func mergeDocument(_ document: Document, _ record: ImportedRecord) async throws -> MergeResult {
        let clearing = clearings
        let result = try await enqueue { try await $0.merge(record) }.value
        if clearings != clearing { throw await undoAdding(document) }
        guard result != .unreadableFile, !documents.contains(where: { $0.id == document.id }) else { return result }
        documents.append(document)
        if let id = document.projectID, !projects.contains(where: { $0.id == id }) {
            // The project was deleted while the file was being copied.
            var unfiled = document
            unfiled.projectID = nil
            update(unfiled)
        }
        return result
    }

    // MARK: Projects

    @discardableResult
    public func addProject(name: String, folderPath: String? = nil) -> Project {
        let project = Project(name: name, folderPath: folderPath)
        projects.append(project)
        persist(.project(project.id)) { try await $0.save(project) }
        return project
    }

    public func update(_ project: Project) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index] = project
        persist(.project(project.id)) { try await $0.save(project) }
    }

    /// Documents in the project are kept and become unfiled.
    public func deleteProject(_ id: String) {
        projects.removeAll { $0.id == id }
        conversations.discard(.project(id))
        chats[.project(id)] = nil
        if selectedProjectID == id { selectedProjectID = nil }
        for document in documents where document.projectID == id {
            var unfiled = document
            unfiled.projectID = nil
            update(unfiled)
        }
        persist(.project(id)) { try await $0.deleteProject(id) }
    }

    // MARK: Documents

    public func documents(in projectID: String?) -> [Document] {
        guard let projectID else { return documents }
        return documents.filter { $0.projectID == projectID }
    }

    /// Like `addDocument`, for callers that report failures themselves.
    public func importDocument(_ document: Document, data: Data) async throws {
        let clearing = clearings
        try await services.store.save(document, data: data)
        if clearings != clearing { throw await undoAdding(document) }
        // A load may have picked it up already, or may be about to finish without it.
        writeCount += 1
        if !documents.contains(where: { $0.id == document.id }) { documents.append(document) }
    }

    /// The library was cleared while this document's file was being written, too early for the clearing to know of it.
    private func undoAdding(_ document: Document) async -> LibraryCleared {
        _ = await enqueue { try await $0.deleteDocument(document.id) }.result
        return LibraryCleared()
    }

    /// Swaps a document's file for a newer version. Its notes, chats and position are kept.
    public func replaceContents(of document: Document, with data: Data) async throws {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        let old = documents[index]
        documents[index] = document
        do {
            // In the queue, so that renaming or deleting the document meanwhile has the last word.
            try await enqueue { try await $0.save(document, data: data) }.value
        } catch {
            if let index = documents.firstIndex(of: document) { documents[index] = old }
            throw error
        }
        fileRevisions[document.id, default: 0] += 1
        // The index may have looked before the new file was in place.
        updateIndex()
        if reader?.document.id == document.id {
            reader = nil
            open(documents.first { $0.id == document.id } ?? document)
        }
    }

    private func updateIndex() { services.index?.follow(documents, in: services.store, using: services.extractor) }

    @discardableResult
    public func addDocument(_ document: Document, data: Data) async -> Bool {
        do {
            try await importDocument(document, data: data)
            return true
        } catch {
            errorMessage = "“\(document.name)” could not be added. \(error.localizedDescription)"
            return false
        }
    }

    public func update(_ document: Document) {
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        documents[index] = document
        persist(.document(document.id)) { try await $0.save(document, data: nil) }
    }

    public func deleteDocument(_ id: String) {
        if reader?.document.id == id { reader = nil }
        documents.removeAll { $0.id == id }
        conversations.discardAll(of: id)
        annotations[id] = nil
        chats[.document(id)] = nil
        tutorSessions[id] = nil
        readingPositions[id] = nil
        persist(.document(id)) { try await $0.deleteDocument(id) }
    }

    public func open(_ document: Document) {
        guard reader?.document.id != document.id else { return }
        let session = ReaderSession(document: document, fileURL: services.store.fileURL(for: document), page: readingPositions[document.id] ?? 1)
        session.railTab = reader?.railTab ?? railTab
        session.hasSavedNotes = !annotations(for: document.id).isEmpty
        reader = session
        let extractor = services.extractor
        Task {
            do { session.finishLoading(try await extractor.extract(document, at: session.fileURL)) }
            catch { session.failLoading(error) }
        }
        Task { await modelManager.warmUp() }
    }

    public func closeReader() { reader = nil }

    // MARK: Annotations

    public func annotations(for documentID: String) -> [Annotation] { annotations[documentID] ?? [] }

    public func setAnnotations(_ list: [Annotation], for documentID: String) {
        annotations[documentID] = list
        conversations.discardThreads(of: documentID, except: Set(list.map(\.id)))
        persist(.annotations(documentID)) { try await $0.save(list, for: documentID) }
    }

    public func addAnnotation(_ annotation: Annotation, to documentID: String) {
        setAnnotations(annotations(for: documentID) + [annotation], for: documentID)
    }

    public func updateAnnotation(_ id: String, in documentID: String, _ change: (inout Annotation) -> Void) {
        var list = annotations(for: documentID)
        guard let index = list.firstIndex(where: { $0.id == id }) else { return }
        change(&list[index])
        setAnnotations(list, for: documentID)
    }

    public func deleteAnnotation(_ id: String, from documentID: String) {
        setAnnotations(annotations(for: documentID).filter { $0.id != id }, for: documentID)
    }

    // MARK: Chats, tutor, position, settings

    public func setChat(_ messages: [ChatMessage], for key: ChatKey) {
        chats[key] = messages
        persist(.chat(key)) { try await $0.save(messages, for: key) }
    }

    public func setTutorSession(_ session: TutorSession?, for documentID: String) {
        tutorSessions[documentID] = session
        // An answer still on its way must not bring an ended session back.
        if session?.isActive != true { conversations.discard(.tutor(documentID)) }
        persist(.tutor(documentID)) { try await $0.save(session, for: documentID) }
    }

    public func setReadingPosition(_ page: Int, for documentID: String) {
        guard readingPositions[documentID] != page else { return }
        readingPositions[documentID] = page
        let positions = readingPositions
        persist(.positions) { try await $0.save(readingPositions: positions) }
    }

    public func updateSettings(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        guard updated != settings else { return }
        settings = updated
        persist(.settings) { [updated] in try await $0.save(updated) }
    }

    /// Waits for queued writes, and tries again what could not be saved. Call before quitting. False when something is
    /// still only in memory.
    @discardableResult
    public func flush() async -> Bool {
        reader?.saveOpenWork?()
        marginalia.endNoteEdit(saving: true)
        await settingsEditor.finishSaving()
        // A change made while waiting is queued behind the write that was last until then.
        var seen: Int
        repeat {
            seen = writeCount
            await lastWrite?.value
        } while writeCount != seen
        if !unsaved.isEmpty { await saveAgain().value }
        return unsaved.isEmpty
    }

    private func persist(_ record: Record, _ write: @escaping @Sendable (any LibraryStore) async throws -> Void) {
        guard isLoaded else { return }
        enqueue { [weak self] store in
            do {
                try await write(store)
                await self?.didSave(record)
            } catch {
                await self?.couldNotSave(record, error)
            }
        }
    }

    // MARK: Changes that could not be saved

    /// Something with a file of its own in the store.
    private enum Record: Hashable, Sendable {
        case project(String), document(String), annotations(String), chat(ChatKey), tutor(String), positions, settings
    }

    private func forget(_ record: Record) { unsaved.remove(record) }

    private func didSave(_ record: Record) {
        unsaved.remove(record)
        if !unsaved.isEmpty { saveAgain() }
    }

    private func couldNotSave(_ record: Record, _ error: any Error) {
        unsaved.insert(record)
        errorMessage = "A change could not be saved. ScholarLens will try again with your next change and when you quit. \(error.localizedDescription)"
    }

    /// Writes each as it is now, which may be newer than what failed.
    @discardableResult
    private func saveAgain() -> Task<Void, Never> {
        let task = enqueue { [weak self] store in
            for record in await self?.unsaved ?? [] {
                guard let write = await self?.write(record) else { return }
                // One that keeps failing must not hold up the others.
                do { try await write(store) } catch { continue }
                await self?.forget(record)
            }
        }
        return Task { _ = await task.result }
    }

    private func write(_ record: Record) -> @Sendable (any LibraryStore) async throws -> Void {
        func exists(_ id: String) -> Bool { documents.contains { $0.id == id } }
        switch record {
        case .project(let id):
            guard let project = projects.first(where: { $0.id == id }) else { return { try await $0.deleteProject(id) } }
            return { try await $0.save(project) }
        case .document(let id):
            guard let document = documents.first(where: { $0.id == id }) else { return { try await $0.deleteDocument(id) } }
            return { try await $0.save(document, data: nil) }
        // What belonged to a deleted document or project went with it.
        case .annotations(let id):
            guard exists(id) else { return { _ in } }
            return { [list = annotations(for: id)] in try await $0.save(list, for: id) }
        case .chat(let key):
            let isWanted = switch key {
            case .document(let id): exists(id)
            case .project(let id): key == .wholeLibrary || projects.contains { $0.id == id }
            }
            guard isWanted else { return { _ in } }
            return { [messages = chats[key] ?? []] in try await $0.save(messages, for: key) }
        case .tutor(let id):
            guard exists(id) else { return { _ in } }
            return { [session = tutorSessions[id]] in try await $0.save(session, for: id) }
        case .positions: return { [readingPositions] in try await $0.save(readingPositions: readingPositions) }
        case .settings: return { [settings] in try await $0.save(settings) }
        }
    }

    /// Reading the library again must not drop what the store does not have yet.
    private func keep(_ record: Record, in saved: inout LibrarySnapshot) {
        switch record {
        case .project(let id):
            let mine = projects.first { $0.id == id }
            if let index = saved.projects.firstIndex(where: { $0.id == id }) { saved.projects.remove(at: index) }
            if let mine { saved.projects.append(mine) }
        case .document(let id):
            let mine = documents.first { $0.id == id }
            if let index = saved.documents.firstIndex(where: { $0.id == id }) { saved.documents.remove(at: index) }
            if let mine { saved.documents.append(mine) }
        case .annotations(let id): saved.annotations[id] = annotations[id]
        case .chat(let key): saved.chats[key] = chats[key]
        case .tutor(let id): saved.tutorSessions[id] = tutorSessions[id]
        case .positions: saved.readingPositions = readingPositions
        case .settings: saved.settings = settings
        }
    }

    /// Runs after every earlier write, and before every later one.
    @discardableResult
    private func enqueue<Value: Sendable>(_ write: @escaping @Sendable (any LibraryStore) async throws -> Value) -> Task<Value, any Error> {
        writeCount += 1
        let store = services.store
        let previous = lastWrite
        let task = Task {
            await previous?.value
            return try await write(store)
        }
        lastWrite = Task { _ = await task.result }
        return task
    }
}

/// Ends an import that was still running when the library was cleared.
struct LibraryCleared: LocalizedError {
    var errorDescription: String? { "The import stopped because the library was cleared." }
}
