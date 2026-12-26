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
        /// Pick existing documents from the library to move into this project.
        case addToProject(Project)
        case renameProject(Project)
        case renameDocument(Document)
        case deleteProject(Project)
        case deleteDocuments([Document])
        case importReport(ImportReport)
        case removeMissing([Document], Project, warning: String)
        case damagedRecords([String])
        case locateFolder(Project, reason: String)
        /// The folder that was picked is mirrored by this project.
        case folderInUse(Project)
    }

    enum Picker: Equatable {
        case files(projectID: String?), folder, linkedFolder(projectID: String)
        /// The linked folder itself, where it is now.
        case movedFolder(projectID: String)
    }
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
    var kindFilter = DocumentFilter.all
    var selection: Set<String> = []
    private(set) var rows: [LibraryRow] = []
    /// Counts per format group in the current scope, before `kindFilter` is applied.
    private(set) var kindCounts: [DocumentFilter: Int] = [:]
    /// Begun but not finished, within the scope, the last one opened first.
    private(set) var unfinished: [LibraryRow] = []
    private var sort = [KeyPathComparator(\LibraryRow.date, order: .reverse)]
    private var recentSort = [KeyPathComparator(\LibraryRow.lastActivity, order: .reverse)]

    private(set) var dialog: Dialog?
    @ObservationIgnored private var waitingDialogs: [Dialog] = []
    /// The text field of whichever dialog has one.
    var draftName = ""
    /// Documents checked inside the New Project or Add to Project sheet.
    var draftSelection: Set<String> = []
    /// Optional folder selected inside the New Project sheet.
    var draftFolder: URL?
    /// The project that already mirrors the folder just picked in that sheet.
    var draftFolderOwner: Project?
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
    /// A narrow reader shows one side at a time. Resizing never changes the choices to restore in a wider window.
    var isCompactReader = false
    private var sidebarRequested = true
    private var railRequested: Bool?
    private var sidebarHasPriority = false

    private var wantsRail: Bool {
        guard let reader = app.reader else { return false }
        if reader.isFullScreen { return reader.fullScreenRail }
        // A new paper gets the space of an empty notebook. Choosing a tool always takes precedence.
        return railRequested ?? (reader.railTab != .marginalia || reader.hasSavedNotes || reader.activeAnnotationID != nil)
    }

    var showsSidebar: Bool {
        get {
            guard let reader = app.reader else { return sidebarRequested }
            return !reader.isFullScreen && sidebarRequested && (!isCompactReader || sidebarHasPriority || !wantsRail)
        }
        set {
            sidebarRequested = newValue
            if newValue, app.reader != nil { sidebarHasPriority = true }
        }
    }

    var showsRail: Bool {
        get { wantsRail && (!isCompactReader || !showsSidebar) }
        set {
            if let reader = app.reader, reader.isFullScreen {
                reader.fullScreenRail = newValue
            } else {
                railRequested = newValue
                if newValue { sidebarHasPriority = false }
            }
        }
    }
    /// Kept between launches.
    var sidebarWidth = SidebarWidth.standard { didSet { defaults.set(Double(sidebarWidth), forKey: Key.sidebarWidth) } }
    enum Layout: String { case covers, list }
    /// Kept between launches.
    var layout = Layout.covers { didSet { defaults.set(layout.rawValue, forKey: Key.layout) } }
    /// Groups covers by project when viewing All documents. Kept between launches.
    var groupByProject = false { didSet { defaults.set(groupByProject, forKey: Key.groupByProject) } }
    /// Kept between launches.
    var railWidth = RailWidth.standard { didSet { defaults.set(Double(railWidth), forKey: Key.railWidth) } }
    var readerTab = ReaderTab.contents
    /// Set to open the Quick Look panel.
    var previewURL: URL?
    private(set) var previewURLs: [URL] = []

    // Imports; see LibraryModel+Import.
    var progress: Progress?
    var rescanning: Set<String> = []
    /// Goes up when a project's folder is changed or unlinked, so that a rescan under way can tell.
    @ObservationIgnored var folderRevisions: [String: Int] = [:]
    /// Projects whose documents have yet to be matched with the files of a new folder.
    @ObservationIgnored var newlyLinked: Set<String> = []
    private(set) var notice: String?
    /// The change the notice is about, so an accidental drag, bulk move or unlinking can be reversed in one click.
    private(set) var undoMove: MoveUndo?
    @ObservationIgnored private var nextNotice: String?
    /// The main window's, for the Edit menu.
    @ObservationIgnored var undoManager: @MainActor () -> UndoManager? = { nil }
    @ObservationIgnored var isImportCancelled = false
    @ObservationIgnored var lastImport: Task<Void, Never>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    /// Where documents were before they were moved, or before their folder was unlinked.
    final class MoveUndo: Sendable {
        struct Place {
            var projectID: String?
            var sourceName: String?
            var folderPath: String?
        }

        let previous: [String: Place]
        /// Where they went.
        let target: String?
        /// The project with its folder, when that is what was taken away.
        let unlinked: Project?

        init(previous: [String: Place], target: String?, unlinked: Project? = nil) {
            self.previous = previous
            self.target = target
            self.unlinked = unlinked
        }
    }

    struct ProjectSection: Identifiable, Equatable {
        var project: Project?
        var rows: [LibraryRow]
        var id: String { project?.id ?? "__unfiled__" }
        var title: String { project?.name ?? "Unfiled" }
    }

    struct ProjectSummary: Equatable {
        var total: Int
        var read: Int
        var inProgress: Int

        var fraction: Double? {
            guard total > 0 else { return nil }
            return Double(read) / Double(total)
        }

        var label: String {
            var parts = ["\(total) \(total == 1 ? "document" : "documents")"]
            if read > 0 { parts.append("\(read) read") }
            if inProgress > 0 { parts.append("\(inProgress) in progress") }
            return parts.joined(separator: " · ")
        }
    }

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
        static let railWidth = "library.railWidth", sidebarWidth = "library.sidebarWidth", layout = "library.layout"
        static let groupByProject = "library.groupByProject"
        static let scope = "library.scope", openDocument = "library.openDocument", lastOpened = "library.lastOpened"
    }

    public init(app: AppModel, defaults: UserDefaults = .standard) {
        self.app = app
        self.defaults = defaults
        if let width = defaults.object(forKey: Key.railWidth) as? Double { railWidth = width }
        if let width = defaults.object(forKey: Key.sidebarWidth) as? Double { sidebarWidth = SidebarWidth.fitting(width) }
        if let layout = defaults.string(forKey: Key.layout).flatMap(Layout.init) { self.layout = layout }
        groupByProject = defaults.bool(forKey: Key.groupByProject)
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
            kindFilter = .all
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

    /// Recent unfinished reading, latest read first even when the sidebar is visible.
    var shelf: [LibraryRow] { unfinished }

    /// The shelf is for coming back to the library, not for looking something up in it.
    var showsShelf: Bool { scope == .all && !shelf.isEmpty && query.allSatisfy(\.isWhitespace) && kindFilter == .all }

    /// Format chips shown whenever the current scope holds more than one kind of document (or a filter is active).
    var availableKindFilters: [(filter: DocumentFilter, count: Int)] {
        let nonAll = DocumentFilter.allCases.dropFirst().compactMap { filter -> (DocumentFilter, Int)? in
            let count = kindCounts[filter] ?? 0
            return count > 0 || kindFilter == filter ? (filter, count) : nil
        }
        guard nonAll.count > 1 || kindFilter != .all else { return [] }
        return [(.all, kindCounts[.all] ?? 0)] + nonAll
    }

    /// True when "All documents" can be organized into project sections.
    var showsProjectSections: Bool { scope == .all && groupByProject && !projects.isEmpty }

    /// Rows grouped by project (newest project first), followed by any unfiled documents.
    var projectSections: [ProjectSection] {
        let grouped = Dictionary(grouping: rows) { projectID(of: $0.document) }
        var sections: [ProjectSection] = projects.compactMap { project in
            guard let items = grouped[project.id], !items.isEmpty else { return nil }
            return ProjectSection(project: project, rows: items)
        }
        if let unfiled = grouped[nil], !unfiled.isEmpty {
            sections.append(ProjectSection(project: nil, rows: unfiled))
        }
        return sections
    }

    /// Documents outside a given project, sorted with unfiled papers first for quick filing.
    func documentsOutside(_ projectID: String?) -> [Document] {
        app.documents
            .filter { self.projectID(of: $0) != projectID }
            .sorted { a, b in
                let aUnfiled = self.projectID(of: a) == nil
                let bUnfiled = self.projectID(of: b) == nil
                if aUnfiled != bUnfiled { return aUnfiled }
                return a.addedAt > b.addedAt
            }
    }

    /// Reading summary for the current project's documents.
    func summary(for project: Project) -> ProjectSummary {
        let items = rows.filter { $0.document.projectID == project.id }
        var read = 0
        var inProgress = 0
        for row in items {
            let saved = app.readingPositions[row.id]
            if row.document.kind.isPaginated, let saved {
                if let count = row.pageCount, saved >= count {
                    read += 1
                } else {
                    inProgress += 1
                }
            } else if saved != nil {
                inProgress += 1
            }
        }
        return ProjectSummary(total: items.count, read: read, inProgress: inProgress)
    }

    /// Anything the rows depend on. The library view watches this.
    struct Inputs: Equatable {
        var documents: [Document]
        var projects: [Project]
        var positions: [String: Int]
        var scope: LibraryScope
        var query: String
        var kindFilter: DocumentFilter
    }

    var inputs: Inputs {
        Inputs(documents: app.documents, projects: app.projects, positions: app.readingPositions, scope: scope, query: query, kindFilter: kindFilter)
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
        let articleOffsets = defaults.dictionary(forKey: "reader.articlePositions") as? [String: Int]
        let begun = result.filter { row in
            if [.pdf, .pptx].contains(row.document.kind) {
                return app.readingPositions[row.id] != nil && row.progress < 1
            }
            return app.readingPositions[row.id] != nil || (articleOffsets?[row.id] ?? 0) > 0
        }
        .sorted { $0.lastActivity > $1.lastActivity }
        .prefix(12)
        if unfinished != Array(begun) { unfinished = Array(begun) }
        var counts: [DocumentFilter: Int] = [.all: result.count]
        for filter in DocumentFilter.allCases where filter != .all {
            let count = result.count { filter.matches($0.document.kind) }
            if count > 0 { counts[filter] = count }
        }
        if kindCounts != counts { kindCounts = counts }
        if kindFilter != .all { result = result.filter { kindFilter.matches($0.document.kind) } }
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

    func documents(_ ids: Set<String>) -> [Document] { visibleRows.filter { ids.contains($0.id) }.map(\.document) }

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

    func move(_ ids: [String], to projectID: String?, announce: Bool = false) {
        guard projectID == nil || project(projectID) != nil else { return }
        let moving = ids.compactMap(document).filter { $0.projectID != projectID }
        guard !moving.isEmpty else { return refreshRows() }
        let undo = MoveUndo(previous: places(of: moving), target: projectID)
        dismissFiles(of: moving)
        for var document in moving {
            document.projectID = projectID
            // It no longer mirrors a file, so a rescan of its new project must not offer to remove it.
            document.sourceName = nil
            app.update(document)
        }
        refreshRows()
        guard announce else { return }
        let count = "\(moving.count) \(moving.count == 1 ? "document" : "documents")"
        showNotice(project(projectID).map { "Moved \(count) to “\($0.name)”" } ?? "Removed \(count) from project", undo: undo)
    }

    private func places(of documents: [Document]) -> [String: MoveUndo.Place] {
        let places = documents.map { ($0.id, MoveUndo.Place(projectID: $0.projectID, sourceName: $0.sourceName, folderPath: project($0.projectID)?.folderPath)) }
        return Dictionary(places, uniquingKeysWith: { first, _ in first })
    }

    /// Remembers the files of documents about to leave a linked project, or the next rescan would bring them back.
    private func dismissFiles(of documents: [Document]) {
        for (projectID, leaving) in Dictionary(grouping: documents.filter { $0.sourceName != nil }, by: \.projectID) {
            guard var project = project(projectID), project.folderPath != nil else { continue }
            let names = Set(leaving.compactMap(\.sourceName))
            project.dismissedFiles = (project.dismissedFiles ?? []).filter { !names.contains($0.name) }
                + leaving.map { DismissedFile(name: $0.sourceName ?? $0.name, modifiedAt: $0.addedAt, byteCount: bytes(of: $0.id)) }
            app.update(project)
        }
    }

    /// Call when these files have documents in the project again.
    func forgetDismissed(_ names: Set<String>, in projectID: String) {
        guard var project = project(projectID), let files = project.dismissedFiles, files.contains(where: { names.contains($0.name) }) else { return }
        project.dismissedFiles = files.filter { !names.contains($0.name) }
        app.update(project)
    }

    func undoLastMove() {
        guard let step = undoMove else { return }
        undoManager()?.removeAllActions(withTarget: step)
        undo(step)
    }

    /// Puts back what has not been changed again since.
    private func undo(_ step: MoveUndo) {
        if undoMove === step { clearNotice() }
        if let unlinked = step.unlinked {
            guard var project = project(unlinked.id), project.folderPath == nil, let path = unlinked.folderPath, projectMirroring(path) == nil else { return }
            project.folderPath = path
            project.dismissedFiles = unlinked.dismissedFiles
            app.update(project)
            folderRevisions[project.id, default: 0] += 1
        }
        var restored: [String: Set<String>] = [:]
        for (id, place) in step.previous {
            guard var document = document(id), document.projectID == step.target else { continue }
            let home = project(place.projectID)
            document.projectID = home?.id
            document.sourceName = nil
            // The name of a file in another folder, or of one that was read again meanwhile, would tie it to the wrong one.
            if let home, let name = place.sourceName, home.folderPath != nil, home.folderPath == place.folderPath,
               !app.documents(in: home.id).contains(where: { $0.id != id && $0.sourceName == name }) {
                document.sourceName = name
                restored[home.id, default: []].insert(name)
            }
            app.update(document)
        }
        for (projectID, names) in restored { forgetDismissed(names, in: projectID) }
        refreshRows()
        if let manager = undoManager(), manager.isUndoing {
            manager.registerUndo(withTarget: step) { [weak self] _ in
                if let unlinked = step.unlinked { self?.unlinkFolder(of: unlinked) } else { self?.move(Array(step.previous.keys), to: step.target, announce: true) }
            }
        }
    }

    func unlinkFolder(of project: Project) {
        guard let linked = self.project(project.id), linked.folderPath != nil else { return }
        let documents = app.documents(in: linked.id).filter { $0.sourceName != nil }
        let undo = MoveUndo(previous: places(of: documents), target: linked.id, unlinked: linked)
        var current = linked
        current.folderPath = nil
        current.dismissedFiles = nil
        app.update(current)
        folderRevisions[current.id, default: 0] += 1
        detach(documents)
        refreshRows()
        showNotice("Folder unlinked from “\(current.name)”", undo: undo)
    }

    /// The documents stay but stop following their files.
    func detach(_ documents: [Document]) {
        for var document in documents where document.sourceName != nil {
            document.sourceName = nil
            app.update(document)
        }
    }

    func delete(_ documents: [Document]) {
        dismissFiles(of: documents.compactMap { document($0.id) })
        remove(documents)
    }

    private func remove(_ documents: [Document]) {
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
        case .movedFolder(let projectID):
            if let project = project(projectID), let folder = urls.first { Task { await link(project, to: folder, isSameFolder: true) } }
        }
    }

    /// The folder for a project about to be made.
    func chooseDraftFolder(_ folder: URL) {
        draftFolderOwner = projectMirroring(Self.path(of: folder))
        guard draftFolderOwner == nil else { return }
        draftFolder = folder
        if draftName.allSatisfy(\.isWhitespace) { draftName = folder.lastPathComponent }
    }

    func show(_ project: Project) {
        app.closeReader()
        scope = .project(project.id)
    }

    // MARK: Dialogs

    /// Shown now, or after the dialog already on screen.
    func present(_ next: Dialog) {
        guard dialog == nil else {
            waitingDialogs.append(next)
            return
        }
        var next = next
        if case .removeMissing(let documents, let project, _) = next {
            // Some may have been moved or deleted while it waited.
            let missing = stillMissing(documents, from: project)
            guard !missing.isEmpty else {
                if !waitingDialogs.isEmpty { present(waitingDialogs.removeFirst()) }
                return
            }
            next = .removeMissing(missing, project, warning: workLost(with: missing))
        }
        switch next {
        case .newProject(let moving):
            draftName = ""
            draftSelection = Set(moving)
            draftFolder = nil
            draftFolderOwner = nil
        case .addToProject:
            draftSelection = []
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
        case .newProject:
            guard !name.isEmpty else { return }
            let project = app.addProject(name: name)
            // The sheet starts with the documents it was opened for, and they can be unchecked.
            let chosen = Array(draftSelection)
            let folder = draftFolder
            draftSelection = []
            draftFolder = nil
            move(chosen, to: project.id, announce: true)
            if app.reader == nil { scope = .project(project.id) }
            if let folder { Task { await link(project, to: folder) } }
        case .addToProject(let project):
            let chosen = Array(draftSelection)
            draftSelection = []
            move(chosen, to: project.id, announce: true)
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
        case .deleteDocuments(let documents):
            delete(documents)
        case .removeMissing(let documents, let project, _):
            // Not dismissed: a file that returns to the folder is wanted again.
            remove(stillMissing(documents, from: project))
        case .importReport(let report):
            Task { await addDuplicates(report.duplicates) }
        case .damagedRecords:
            revealDamagedRecords()
        case .locateFolder(let project, _):
            picker = .movedFolder(projectID: project.id)
        case .folderInUse(let project):
            show(project)
        }
        refreshRows()
    }

    /// Those that still belong to a file of this project's folder.
    func stillMissing(_ documents: [Document], from project: Project) -> [Document] {
        guard self.project(project.id)?.folderPath == project.folderPath else { return [] }
        return documents.compactMap { listed in
            guard let document = document(listed.id), document.projectID == project.id, document.sourceName != nil, document.sourceName == listed.sourceName else { return nil }
            return document
        }
    }

    /// A notice waits for one that can still be undone.
    func showNotice(_ text: String, undo: MoveUndo? = nil) {
        if undo == nil, undoMove != nil {
            nextNotice = text
            return
        }
        notice = text
        undoMove = undo
        nextNotice = nil
        if let undo, let manager = undoManager() {
            manager.registerUndo(withTarget: undo) { [weak self] _ in self?.undo(undo) }
            manager.setActionName(undo.unlinked == nil ? "Move" : "Unlink Folder")
        }
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { clearNotice() }
        }
    }

    private func clearNotice() {
        noticeTask?.cancel()
        notice = nil
        undoMove = nil
        if let text = nextNotice { showNotice(text) }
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
