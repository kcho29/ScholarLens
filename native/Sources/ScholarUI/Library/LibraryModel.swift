import Foundation
import Observation
import ScholarCore

/// What the library screen, the sidebar and the menus share: scope, search, sort, selection,
/// dialogs and imports. The library itself lives in `AppModel`.
@MainActor @Observable
public final class LibraryModel {
    enum Phase { case loading, ready, failed }

    enum Dialog {
        /// The documents are moved into the project once it exists.
        case newProject(moving: [String])
        case renameProject(Project)
        case renameDocument(Document)
        case deleteProject(Project)
        case deleteDocuments([Document])
        case importReport(ImportReport)
        case removeMissing([Document], Project, warning: String)
        case damagedRecords([String])
        case locateFolder(Project, reason: String)
    }

    enum Picker: Equatable { case files(projectID: String?), folder, linkedFolder(projectID: String) }
    enum ReaderTab { case documents, contents, pages }
    struct Progress: Equatable {
        var done = 0
        var total = 0
        var label: String { "Adding \(min(done + 1, total)) of \(total)" }
    }

    @ObservationIgnored let app: AppModel
    @ObservationIgnored private let defaults: UserDefaults

    // MARK: State

    private(set) var phase = Phase.loading
    private var smartScope = LibraryScope.all
    var query = ""
    var selection: Set<String> = []
    private(set) var rows: [LibraryRow] = []
    /// Begun but not finished, within the scope, the last one opened first.
    private(set) var unfinished: [LibraryRow] = []
    private var sort = [KeyPathComparator(\LibraryRow.date, order: .reverse)]
    private var recentSort = [KeyPathComparator(\LibraryRow.lastActivity, order: .reverse)]

    private(set) var dialog: Dialog?
    @ObservationIgnored private var waitingDialogs: [Dialog] = []
    /// The text field of whichever dialog has one.
    var draftName = ""
    var picker: Picker? {
        didSet { if let picker { lastPicker = picker } }
    }
    /// SwiftUI clears `picker` before it hands over the chosen files.
    @ObservationIgnored private var lastPicker = Picker.folder
    /// The link sheet, and the project it adds to.
    var linkDestination: LinkDestination?

    var isSearchFocused = false
    /// The main window has the keyboard, not Settings, a sheet or a file dialog.
    var isWindowActive = false
    var showsRail = true
    /// Kept between launches.
    var railWidth = RailWidth.standard { didSet { defaults.set(Double(railWidth), forKey: Key.railWidth) } }
    var readerTab = ReaderTab.documents
    /// Set to open the Quick Look panel.
    var previewURL: URL?
    private(set) var previewURLs: [URL] = []

    // Imports; see LibraryModel+Import.
    var progress: Progress?
    var rescanning: Set<String> = []
    private(set) var notice: String?
    @ObservationIgnored var isImportCancelled = false
    @ObservationIgnored var lastImport: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    @ObservationIgnored private var facts: [String: FileFacts] = [:]
    @ObservationIgnored private var factsTask: Task<Void, Never>?
    @ObservationIgnored private var countTask: Task<Void, Never>?
    @ObservationIgnored private var lastQuery = ""
    private var lastOpened: [String: Date] = [:]
    @ObservationIgnored private var lastRefresh = ContinuousClock.now
    @ObservationIgnored private var filesWaitingForLoad: [URL] = []
    @ObservationIgnored private var isStarting = false

    struct LinkDestination: Identifiable {
        let id = UUID()
        var projectID: String?
        var text = ""
    }

    private enum Key {
        static let appearance = "library.appearance"
        static let railWidth = "library.railWidth"
        static let scope = "library.scope", openDocument = "library.openDocument", lastOpened = "library.lastOpened"
    }

    public init(app: AppModel, defaults: UserDefaults = .standard) {
        self.app = app
        self.defaults = defaults
        if let width = defaults.object(forKey: Key.railWidth) as? Double { railWidth = width }
        lastOpened = defaults.dictionary(forKey: Key.lastOpened) as? [String: Date] ?? [:]
    }

    // MARK: Launch and quit

    func start() async {
        guard !isStarting, phase != .ready else { return }
        isStarting = true
        defer { isStarting = false }
        phase = .loading
        if !app.isLoaded { await app.load() }
        guard app.isLoaded else {
            phase = .failed
            return
        }
        phase = .ready
        if !app.damagedRecords.isEmpty { present(.damagedRecords(app.damagedRecords)) }
        restoreSession()
        refreshRows()
        let files = filesWaitingForLoad
        filesWaitingForLoad = []
        if !files.isEmpty { await openFiles(files) }
    }

    /// Call when quitting normally.
    public func saveSession() {
        guard phase == .ready else { return }
        defaults.set(scope.storageValue, forKey: Key.scope)
        defaults.set(app.reader?.document.id, forKey: Key.openDocument)
        // The reader saves positions a moment late, and quitting does not wait for it.
        if let reader = app.reader, reader.currentPage != app.readingPositions[reader.document.id] ?? 1 {
            app.setReadingPosition(reader.currentPage, for: reader.document.id)
        }
    }

    private func restoreSession() {
        if let scope = defaults.string(forKey: Key.scope).flatMap(LibraryScope.init) { self.scope = scope }
        let openID = defaults.string(forKey: Key.openDocument)
        // Forgotten until the next normal quit, so a document that crashes the app is not reopened forever.
        defaults.removeObject(forKey: Key.openDocument)
        if filesWaitingForLoad.isEmpty, let openID { open(openID) }
    }

    /// Files opened from Finder, possibly before the library has loaded.
    public func openFromFinder(_ urls: [URL]) {
        guard phase == .ready else {
            filesWaitingForLoad += urls
            return
        }
        Task { await openFiles(urls) }
    }

    /// The saved look is only known once the library has loaded, so the last one is used until then.
    var appearance: Appearance {
        app.isLoaded ? app.settings.appearance : defaults.string(forKey: Key.appearance).flatMap(Appearance.init) ?? .system
    }

    func rememberAppearance() {
        if app.isLoaded { defaults.set(app.settings.appearance.rawValue, forKey: Key.appearance) }
    }

    // MARK: Scope and rows

    /// The project part is `AppModel.selectedProjectID`, so other screens can change it too.
    var scope: LibraryScope {
        get {
            if let id = app.selectedProjectID, project(id) != nil { return .project(id) }
            return smartScope
        }
        set {
            guard newValue != scope else { return }
            if case .project(let id) = newValue {
                app.selectedProjectID = id
            } else {
                app.selectedProjectID = nil
                smartScope = newValue
            }
            selection = []
            query = ""
            refreshRows()
        }
    }

    var scopeProject: Project? {
        if case .project(let id) = scope { project(id) } else { nil }
    }

    /// Where new documents go: the project being read or shown.
    var destinationProjectID: String? {
        if let reader = app.reader { return document(reader.document.id).flatMap(projectID) }
        return scopeProject?.id
    }

    var title: String {
        switch scope {
        case .all: "All documents"
        case .recent: "Recents"
        case .unfiled: "Unfiled"
        case .project(let id): project(id)?.name ?? ""
        }
    }

    var sortOrder: [KeyPathComparator<LibraryRow>] {
        get { scope == .recent ? recentSort : sort }
        set {
            if scope == .recent { recentSort = newValue } else { sort = newValue }
            refreshRows()
        }
    }

    func project(_ id: String?) -> Project? {
        guard let id else { return nil }
        return app.projects.first { $0.id == id }
    }

    /// Nil also when the project's own record was damaged and set aside. The document keeps its place in case it returns.
    func projectID(of document: Document) -> String? { project(document.projectID)?.id }

    func document(_ id: String) -> Document? { app.documents.first { $0.id == id } }

    /// Newest first, as in the web app.
    var projects: [Project] { app.projects.sorted { $0.createdAt > $1.createdAt } }

    /// The documents beside the one being read.
    var readerDocuments: [Document] {
        let projectID = destinationProjectID
        return app.documents.filter { self.projectID(of: $0) == projectID }.sorted { $0.addedAt > $1.addedAt }
    }

    /// Last opened or added first.
    var recentDocuments: [Document] {
        let dates = lastOpened
        return app.documents.map { ($0, max($0.addedAt, dates[$0.id] ?? .distantPast)) }
            .sorted { $0.1 > $1.1 }.prefix(10).map(\.0)
    }

    /// The shelf is for coming back to the library, not for looking something up in it.
    var showsShelf: Bool { scope == .all && !unfinished.isEmpty && query.allSatisfy(\.isWhitespace) }

    /// Anything the rows depend on. The library view watches this.
    struct Inputs: Equatable {
        var documents: [Document]
        var projects: [Project]
        var positions: [String: Int]
        var scope: LibraryScope
        var query: String
    }

    var inputs: Inputs {
        Inputs(documents: app.documents, projects: app.projects, positions: app.readingPositions, scope: scope, query: query)
    }

    /// Called for every change, so a long import does not re-sort the library for each file.
    func inputsChanged() {
        if progress != nil, query == lastQuery, lastRefresh.duration(to: .now) < .milliseconds(400) { return }
        refreshRows()
    }

    func refreshRows() {
        lastRefresh = .now
        lastQuery = query
        let names = Dictionary(app.projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let words = query.split(whereSeparator: \.isWhitespace)
        let documents = switch scope {
        case .all, .recent: app.documents
        case .unfiled: app.documents.filter { projectID(of: $0) == nil }
        case .project(let id): app.documents.filter { $0.projectID == id }
        }
        var result = documents.map { document in
            LibraryRow(
                document: document, projectName: document.projectID.flatMap { names[$0] } ?? "",
                facts: facts[document.id], page: app.readingPositions[document.id], lastOpened: lastOpened[document.id]
            )
        }
        if scope == .recent {
            result = Array(result.sorted { $0.lastActivity > $1.lastActivity }.prefix(30))
        }
        let begun = result.filter { app.readingPositions[$0.id] != nil && $0.progress < 1 }.sorted { $0.lastActivity > $1.lastActivity }.prefix(12)
        if unfinished != Array(begun) { unfinished = Array(begun) }
        if !words.isEmpty { result = result.filter { $0.matches(words) } }
        result.sort(using: sortOrder)
        if result != rows { rows = result }
        let visible = Set(result.map(\.id))
        if !selection.isSubset(of: visible) { selection.formIntersection(visible) }
        loadFacts()
    }

    // MARK: File facts

    func bytes(of id: String) -> Int64? { facts[id]?.bytes }

    func setFacts(_ value: FileFacts, for id: String) { facts[id] = value }

    /// Waits until the size of every document is known.
    func factsLoaded() async {
        loadFacts()
        while let task = factsTask { await task.value }
    }

    /// Sizes first, because imports wait for them. Counting means opening every file, so it follows in small steps.
    private func loadFacts() {
        guard factsTask == nil else { return }
        let store = app.services.store
        let sizes = app.documents.filter { facts[$0.id] == nil }.map { ($0.id, store.fileURL(for: $0)) }
        if !sizes.isEmpty {
            factsTask = Task {
                let read = await Task.detached(priority: .utility) { sizes.map { ($0.0, FileFacts.read($0.1)) } }.value
                for (id, value) in read where facts[id] == nil { facts[id] = value }
                factsTask = nil
                refreshRows()
            }
        }
        guard countTask == nil, app.documents.contains(where: needsCount) else { return }
        countTask = Task {
            await factsTask?.value
            while true {
                let next = app.documents.filter(needsCount).prefix(40).map { ($0.id, $0.kind, store.fileURL(for: $0)) }
                guard !next.isEmpty else { break }
                let counts = await Task.detached(priority: .utility) { next.map { ($0.0, FileFacts.countPages($0.2, $0.1)) } }.value
                for (id, count) in counts {
                    facts[id]?.pageCount = count
                    facts[id]?.countedPages = true
                }
                refreshRows()
            }
            countTask = nil
        }
    }

    private func needsCount(_ document: Document) -> Bool {
        [.pdf, .pptx].contains(document.kind) && facts[document.id].map { !$0.countedPages } == true
    }

    // MARK: Documents

    /// The selection in the order shown.
    var selectedDocuments: [Document] { documents(selection) }

    func documents(_ ids: Set<String>) -> [Document] { rows.filter { ids.contains($0.id) }.map(\.document) }

    func open(_ id: String) {
        guard let document = document(id) else { return }
        app.open(document)
    }

    /// Call whenever a document has been opened, by whatever route.
    func noteOpened(_ id: String) {
        lastOpened[id] = .now
        let existing = Set(app.documents.map(\.id))
        let kept = lastOpened.filter { existing.contains($0.key) }.sorted { $0.value > $1.value }.prefix(200)
        lastOpened = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        defaults.set(lastOpened, forKey: Key.lastOpened)
        refreshRows()
    }

    func move(_ ids: [String], to projectID: String?) {
        guard projectID == nil || project(projectID) != nil else { return }
        for id in ids {
            guard var document = document(id), document.projectID != projectID else { continue }
            document.projectID = projectID
            // It no longer mirrors a file, so a rescan of its new project must not offer to remove it.
            document.sourceName = nil
            app.update(document)
        }
        refreshRows()
    }

    func delete(_ documents: [Document]) {
        for document in documents {
            app.deleteDocument(document.id)
            facts[document.id] = nil
        }
        refreshRows()
    }

    func addPicked(_ urls: [URL]) {
        switch lastPicker {
        case .files(let projectID): Task { await add(urls, to: projectID) }
        case .folder: Task { await add(urls, to: nil) }
        case .linkedFolder(let projectID):
            if let project = project(projectID), let folder = urls.first { Task { await link(project, to: folder) } }
        }
    }

    // MARK: Dialogs

    /// Shown now, or after the dialog already on screen.
    func present(_ next: Dialog) {
        guard dialog == nil else {
            waitingDialogs.append(next)
            return
        }
        switch next {
        case .newProject: draftName = ""
        case .renameProject(let project): draftName = project.name
        case .renameDocument(let document): draftName = document.name
        default: break
        }
        dialog = next
    }

    func dismissDialog() {
        dialog = nil
        guard !waitingDialogs.isEmpty else { return }
        Task {
            // The alert needs a moment to leave before another can appear.
            try? await Task.sleep(for: .milliseconds(350))
            if dialog == nil, !waitingDialogs.isEmpty { present(waitingDialogs.removeFirst()) }
        }
    }

    /// Carries out the main action of a dialog.
    func confirm(_ dialog: Dialog) {
        let name = draftName.trimmingCharacters(in: .whitespacesAndNewlines)
        switch dialog {
        case .newProject(let moving):
            guard !name.isEmpty else { return }
            let project = app.addProject(name: name)
            move(moving, to: project.id)
            if app.reader == nil { scope = .project(project.id) }
        case .renameProject(let project):
            guard !name.isEmpty, var current = self.project(project.id) else { return }
            current.name = name
            app.update(current)
        case .renameDocument(let document):
            guard !name.isEmpty, var current = self.document(document.id) else { return }
            current.name = name
            app.update(current)
        case .deleteProject(let project):
            // Show the documents it leaves behind.
            if scope == .project(project.id) { scope = app.documents(in: project.id).isEmpty ? .all : .unfiled }
            app.deleteProject(project.id)
        case .deleteDocuments(let documents), .removeMissing(let documents, _, _):
            delete(documents)
        case .importReport(let report):
            Task { await addDuplicates(report.duplicates) }
        case .damagedRecords:
            revealDamagedRecords()
        case .locateFolder(let project, _):
            picker = .linkedFolder(projectID: project.id)
        }
        refreshRows()
    }

    func showNotice(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { notice = nil }
        }
    }

    // MARK: Quick Look

    /// Quick Look decides how to draw a file by its extension, which stored files may lack,
    /// so it is given named copies. On APFS a copy is a clone and costs almost nothing.
    func quickLook(_ documents: [Document]) {
        guard !documents.isEmpty else { return }
        let store = app.services.store
        let items = documents.prefix(50).map { ($0, store.fileURL(for: $0)) }
        Task {
            do {
                let urls = try await Task.detached(priority: .userInitiated) {
                    try items.map { try Self.previewCopy(of: $0.0, at: $0.1) }
                }.value
                previewURLs = urls
                previewURL = urls.first
            } catch {
                app.errorMessage = "The preview could not be opened. \(error.localizedDescription)"
            }
        }
    }

    nonisolated static let previewFolder = FileManager.default.temporaryDirectory.appending(path: "ScholarLens-QuickLook")

    nonisolated static func previewCopy(of document: Document, at stored: URL) throws -> URL {
        let files = FileManager.default
        let folder = previewFolder.appending(path: document.id)
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appending(path: DocumentNaming.fileName(for: document))
        if document.kind == .web {
            // Saved articles are fragments with no declared encoding.
            try (Data("<!DOCTYPE html><meta charset=\"utf-8\">".utf8) + Data(contentsOf: stored)).write(to: copy)
        } else {
            try files.copyItem(at: stored, to: copy)
        }
        return copy
    }

    public nonisolated static func removePreviews() {
        try? FileManager.default.removeItem(at: previewFolder)
    }
}
