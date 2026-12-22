import Foundation
import Observation
import ScholarCore

/// What the Command-K panel shows and does.
@MainActor @Observable
final class QuickOpenModel {
    enum Target {
        case document(Document)
        case project(Project)
        case command(QuickOpenCommand)
        case passage(Document, page: Int, SearchSnippet)
        case unsearchable(Document, UnsearchableDocument.Reason)
        case showAllUnsearchable(count: Int)
    }

    struct Item: Identifiable {
        var id: String
        var title: String
        /// Parts of the title to stress.
        var matches: [Range<String.Index>] = []
        var target: Target

        var isUnsearchable: Bool {
            switch target {
            case .unsearchable, .showAllUnsearchable: true
            default: false
            }
        }
    }

    struct Section: Identifiable {
        var id: String { title }
        var title: String
        var items: [Item]
    }


    @ObservationIgnored let registry = CommandRegistry()
    @ObservationIgnored unowned let app: AppModel
    /// Set by `.quickOpen()`, because the library keeps these.
    @ObservationIgnored var recentDocuments: @MainActor () -> [Document] = { [] }
    @ObservationIgnored var openProject: @MainActor (Project) -> Void = { _ in }

    private(set) var isPresented = false
    var query = "" {
        didSet { if query != oldValue { queryChanged() } }
    }
    private(set) var sections: [Section] = []
    private(set) var selectedID: String?
    private(set) var progress = IndexProgress()
    /// The query whose complete results are showing.
    private(set) var settledQuery: String?

    @ObservationIgnored private let names = NameSearch()
    @ObservationIgnored private var results = SearchResults()
    @ObservationIgnored private var nameSections: [Section] = []
    @ObservationIgnored private var search: Task<Void, Never>?
    @ObservationIgnored private var following: Task<Void, Never>?
    @ObservationIgnored private var hasMovedSelection = false
    @ObservationIgnored private var opensWhenSettled = false
    @ObservationIgnored private var showsAllUnsearchable = false

    init(app: AppModel) { self.app = app }

    // MARK: Showing

    func present() {
        guard !isPresented, app.isLoaded else { return }
        isPresented = true
        query = ""
        queryChanged()
        followIndex()
    }

    func dismiss() {
        guard isPresented else { return }
        isPresented = false
        search?.cancel()
        following?.cancel()
        opensWhenSettled = false
        sections = []
        results = SearchResults()
        nameSections = []
    }

    func toggle() { isPresented ? dismiss() : present() }

    /// Results grow while documents are still being read, so look again now and then.
    private func followIndex() {
        following?.cancel()
        guard let index = app.services.index else { return }
        following = Task { [weak self] in
            var last = ContinuousClock.now
            for await progress in index.progress() {
                guard let self, !Task.isCancelled else { return }
                let isNews = progress.remaining != self.progress.remaining
                self.progress = progress
                if isNews, progress.remaining == 0 || last.duration(to: .now) > .seconds(1) {
                    last = .now
                    if self.settledQuery == self.query, !self.query.isEmpty { self.look(isRefresh: true) }
                }
            }
        }
    }

    // MARK: Searching

    private func queryChanged() {
        hasMovedSelection = false
        opensWhenSettled = false
        showsAllUnsearchable = false
        settledQuery = nil
        look()
    }

    private func look(isRefresh: Bool = false) {
        search?.cancel()
        let query = query
        guard !query.allSatisfy(\.isWhitespace) else {
            results = SearchResults()
            nameSections = suggestions()
            arrange(keepsSelection: hasMovedSelection)
            settledQuery = query
            return
        }
        search = Task {
            do {
                let found = try await matchNames(query)
                try Task.checkCancellation()
                nameSections = found
                // The text matches of the previous query stay for the few milliseconds the search takes, to avoid flicker.
                arrange(keepsSelection: hasMovedSelection || isRefresh)
                let results = try await app.services.index?.search(query) ?? SearchResults()
                try Task.checkCancellation()
                self.results = results
                arrange(keepsSelection: hasMovedSelection || isRefresh)
                settledQuery = query
                if opensWhenSettled { activateSelection() }
            } catch {
                // Cancelled: a newer search is on its way.
            }
        }
    }

    /// Before anything is typed: what was read last, and every command.
    private func suggestions() -> [Section] {
        let recent = recentDocuments().filter { $0.id != app.reader?.document.id }.prefix(6)
        return [
            Section(title: "Recent documents", items: recent.map { item(for: $0, matches: []) }),
            Section(title: "Commands", items: registry.commands.map { Item(id: "command:" + $0.id, title: $0.title, target: .command($0)) }),
        ]
    }

    private func matchNames(_ query: String) async throws -> [Section] {
        let documents = app.documents, projects = app.projects, commands = registry.commands
        let recency = Dictionary(recentDocuments().enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let documentMatches = try await names.matches(for: query, in: documents.map(\.name))
        let projectMatches = try await names.matches(for: query, in: projects.map(\.name))
        let commandMatches = try await names.matches(for: query, in: commands.map(\.title))
        // Keywords count a little less than the title.
        let keywordMatches = try await names.matches(for: query, in: commands.map { ([$0.title] + $0.keywords).joined(separator: " ") })

        func best<Value>(_ values: [Value], _ scores: [Double?], limit: Int, _ makeItem: (Int) -> Item) -> (score: Double, items: [Item]) {
            let ranked = values.indices.compactMap { index in scores[index].map { (index, $0) } }
                .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(limit)
            return (ranked.first?.1 ?? 0, ranked.map { makeItem($0.0) })
        }

        // Recently read documents win over others that match about as well.
        let documentScores = zip(documents, documentMatches).map { document, match in
            match.map { $0.score + (recency[document.id].map { 2 - Double($0) * 0.2 } ?? 0) }
        }
        let commandScores = zip(commandMatches, keywordMatches).map { $0?.score ?? $1.map { $0.score - 4 } }
        let found = [
            ("Documents", best(documents, documentScores, limit: 8) { item(for: documents[$0], matches: documentMatches[$0]?.matches ?? []) }),
            ("Projects", best(projects, projectMatches.map { $0?.score }, limit: 4) {
                Item(id: "project:" + projects[$0].id, title: projects[$0].name, matches: projectMatches[$0]?.matches ?? [], target: .project(projects[$0]))
            }),
            ("Commands", best(commands, commandScores, limit: 5) {
                Item(id: "command:" + commands[$0].id, title: commands[$0].title, matches: commandMatches[$0]?.matches ?? [], target: .command(commands[$0]))
            }),
        ]
        // Documents lead unless another kind matches clearly better.
        return found.enumerated()
            .sorted { ($0.element.1.score + ($0.offset == 0 ? 2 : 0), -$0.offset) > ($1.element.1.score + ($1.offset == 0 ? 2 : 0), -$1.offset) }
            .map { Section(title: $0.element.0, items: $0.element.1.items) }
    }

    private func item(for document: Document, matches: [Range<String.Index>]) -> Item {
        // The ending of the file is searched but not shown.
        let title = document.shortName
        let shown = matches.compactMap { range -> Range<String.Index>? in
            let start = document.name.distance(from: document.name.startIndex, to: range.lowerBound)
            let end = min(document.name.distance(from: document.name.startIndex, to: range.upperBound), title.count)
            return start < end ? title.index(title.startIndex, offsetBy: start)..<title.index(title.startIndex, offsetBy: end) : nil
        }
        return Item(id: "document:" + document.id, title: title, matches: shown, target: .document(document))
    }

    private func arrange(keepsSelection: Bool) {
        // Names come from the library, not the index, so a rename shows at once and a deleted document never does.
        let documents = Dictionary(app.documents.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let passages = results.hits.compactMap { hit in
            documents[hit.documentID].map { Item(id: "passage:" + hit.id, title: $0.shortName, target: .passage($0, page: hit.page, hit.snippet)) }
        }
        let unsearchable = results.unsearchable.compactMap { entry in
            documents[entry.documentID].map { Item(id: "unsearchable:" + $0.id, title: $0.shortName, target: .unsearchable($0, entry.reason)) }
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        var shown = unsearchable
        if unsearchable.count > 3, !showsAllUnsearchable {
            shown = unsearchable.prefix(2) + [Item(id: "all-unsearchable", title: "Show all \(unsearchable.count)", target: .showAllUnsearchable(count: unsearchable.count))]
        }
        sections = (nameSections + [Section(title: "In documents", items: passages), Section(title: "Not searched", items: shown)]).filter { !$0.items.isEmpty }
        if !keepsSelection || selectedItem == nil {
            // A document that was not searched is not an answer, so Return must not open it unasked.
            selectedID = items.first { !$0.isUnsearchable }?.id
        }
    }

    // MARK: Choosing

    var items: [Item] { sections.flatMap(\.items) }
    var selectedItem: Item? { items.first { $0.id == selectedID } }

    /// Stops at both ends.
    func moveSelection(by offset: Int) {
        let items = items
        guard !items.isEmpty else { return }
        hasMovedSelection = true
        let current = items.firstIndex { $0.id == selectedID } ?? (offset > 0 ? -1 : 0)
        selectedID = items[min(max(0, current + offset), items.count - 1)].id
    }

    /// For Return. Someone typing fast means what they typed, not the list from a moment before.
    func activateSelection() {
        guard settledQuery == query || hasMovedSelection else {
            opensWhenSettled = true
            return
        }
        opensWhenSettled = false
        if let item = selectedItem { activate(item) }
    }

    func activate(_ item: Item) {
        if case .showAllUnsearchable = item.target {
            let position = items.firstIndex { $0.id == item.id }
            showsAllUnsearchable = true
            arrange(keepsSelection: true)
            if let position, items.indices.contains(position) { selectedID = items[position].id }
            hasMovedSelection = true
            return
        }
        // Closed first, because commands can open dialogs of their own.
        dismiss()
        switch item.target {
        case .document(let document), .unsearchable(let document, _): open(document)
        case .passage(let document, let page, let snippet):
            open(document)
            if app.reader?.document.id == document.id { app.reader?.go(to: page, showing: snippet) }
        case .project(let project):
            if app.projects.contains(where: { $0.id == project.id }) { openProject(project) }
        case .command(let command): command.run()
        case .showAllUnsearchable: break
        }
    }

    /// It may have been renamed or deleted since the search.
    private func open(_ document: Document) {
        if let current = app.documents.first(where: { $0.id == document.id }) { app.open(current) }
    }

    func projectName(of document: Document) -> String? {
        document.projectID.flatMap { id in app.projects.first { $0.id == id }?.name }
    }

    /// Below the list, when results may be missing.
    var footnote: String? {
        if let problem = progress.problem { return problem }
        guard progress.remaining > 0 else { return nil }
        return progress.remaining == 1 ? "Still reading 1 document. Its text is not searched yet." : "Still reading \(progress.remaining) documents. Their text is not searched yet."
    }

    var hasNoMatches: Bool { settledQuery == query && items.allSatisfy(\.isUnsearchable) }
}
