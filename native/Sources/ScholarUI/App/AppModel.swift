import Foundation
import Observation
import ScholarCore

/// The library and everything saved with it. Views change state only through these methods,
/// which update memory first and then persist in order.
@MainActor @Observable
public final class AppModel {
    public private(set) var projects: [Project] = []
    public private(set) var documents: [Document] = []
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

    /// Drafts and answers in progress. They outlive the views that show them.
    @ObservationIgnored public let conversations = Conversations()
    @ObservationIgnored public let services: AppServices
    @ObservationIgnored private var lastWrite: Task<Void, Never>?
    @ObservationIgnored private var writeCount = 0
    @ObservationIgnored private(set) lazy var settingsEditor = SettingsEditor(app: self)
    @ObservationIgnored private(set) lazy var modelManager = ModelManager(app: self)

    public init(services: AppServices) { self.services = services }

    public func load() async {
        do {
            let saved = try await services.store.load()
            projects = saved.projects
            documents = saved.documents
            annotations = saved.annotations
            chats = saved.chats
            tutorSessions = saved.tutorSessions
            readingPositions = saved.readingPositions
            settings = saved.settings
            damagedRecords = saved.damagedRecords
            isLoaded = true
        } catch {
            // Leave isLoaded false: writing now could replace a library we failed to read.
            errorMessage = "Your library could not be opened. \(error.localizedDescription)"
        }
    }

    /// Reads the library again after something else, such as an import, has written to the store.
    /// Repeats when a change was made meanwhile, so what was read never replaces it.
    func reload() async {
        var seen: Int
        repeat {
            await flush()
            seen = writeCount
            await load()
        } while writeCount != seen
    }

    // MARK: Projects

    @discardableResult
    public func addProject(name: String, folderPath: String? = nil) -> Project {
        let project = Project(name: name, folderPath: folderPath)
        projects.append(project)
        persist { try await $0.save(project) }
        return project
    }

    public func update(_ project: Project) {
        guard let index = projects.firstIndex(where: { $0.id == project.id }) else { return }
        projects[index] = project
        persist { try await $0.save(project) }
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
        persist { try await $0.deleteProject(id) }
    }

    // MARK: Documents

    public func documents(in projectID: String?) -> [Document] {
        guard let projectID else { return documents }
        return documents.filter { $0.projectID == projectID }
    }

    /// Like `addDocument`, for callers that report failures themselves.
    public func importDocument(_ document: Document, data: Data) async throws {
        try await services.store.save(document, data: data)
        writeCount += 1
        documents.append(document)
    }

    /// Swaps a document's file for a newer version. Its notes, chats and position are kept.
    public func replaceContents(of document: Document, with data: Data) async throws {
        try await services.store.save(document, data: data)
        writeCount += 1
        guard let index = documents.firstIndex(where: { $0.id == document.id }) else { return }
        documents[index] = document
        if reader?.document.id == document.id {
            reader = nil
            open(document)
        }
    }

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
        persist { try await $0.save(document, data: nil) }
    }

    public func deleteDocument(_ id: String) {
        if reader?.document.id == id { reader = nil }
        documents.removeAll { $0.id == id }
        conversations.discardAll(of: id)
        annotations[id] = nil
        chats[.document(id)] = nil
        tutorSessions[id] = nil
        readingPositions[id] = nil
        persist { try await $0.deleteDocument(id) }
    }

    public func open(_ document: Document) {
        guard reader?.document.id != document.id else { return }
        let session = ReaderSession(document: document, fileURL: services.store.fileURL(for: document), page: readingPositions[document.id] ?? 1)
        session.railTab = reader?.railTab ?? railTab
        reader = session
        let extractor = services.extractor
        Task {
            do { session.finishLoading(try await extractor.extract(document, at: session.fileURL)) }
            catch { session.failLoading(error) }
        }
    }

    public func closeReader() { reader = nil }

    // MARK: Annotations

    public func annotations(for documentID: String) -> [Annotation] { annotations[documentID] ?? [] }

    public func setAnnotations(_ list: [Annotation], for documentID: String) {
        annotations[documentID] = list
        conversations.discardThreads(of: documentID, except: Set(list.map(\.id)))
        persist { try await $0.save(list, for: documentID) }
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
        persist { try await $0.save(messages, for: key) }
    }

    public func setTutorSession(_ session: TutorSession?, for documentID: String) {
        tutorSessions[documentID] = session
        // An answer still on its way must not bring an ended session back.
        if session?.isActive != true { conversations.discard(.tutor(documentID)) }
        persist { try await $0.save(session, for: documentID) }
    }

    public func setReadingPosition(_ page: Int, for documentID: String) {
        guard readingPositions[documentID] != page else { return }
        readingPositions[documentID] = page
        let positions = readingPositions
        persist { try await $0.save(readingPositions: positions) }
    }

    public func updateSettings(_ change: (inout AppSettings) -> Void) {
        var updated = settings
        change(&updated)
        guard updated != settings else { return }
        settings = updated
        persist { [updated] in try await $0.save(updated) }
    }

    /// Waits for queued writes. Call before quitting.
    public func flush() async {
        await settingsEditor.finishSaving()
        await lastWrite?.value
    }

    private func persist(_ write: @escaping @Sendable (any LibraryStore) async throws -> Void) {
        guard isLoaded else { return }
        writeCount += 1
        let store = services.store
        let previous = lastWrite
        lastWrite = Task { [weak self] in
            await previous?.value
            do { try await write(store) }
            catch { self?.errorMessage = "A change could not be saved. \(error.localizedDescription)" }
        }
    }
}
