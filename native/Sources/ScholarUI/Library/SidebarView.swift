import ScholarCore
import SwiftUI

/// Navigation for the library, or for the open document while reading. A floating Astryx Stone panel that stays in
/// sync with light and dark mode alongside the paper and workspace panels.
struct SidebarView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            // Leave the leading space clear for the window's close, minimise and zoom buttons.
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                SidebarToggle()
            }
            .padding(.leading, Shell.windowButtons)
            .padding(.trailing, Space.m)
            .frame(height: Shell.header)
            .background { Color.clear.movesWindow() }

            if let reader = app.reader {
                ReaderSidebar(session: reader)
            } else {
                LibrarySidebar()
            }

            SidebarDock()
        }
        .shellPanel(.panel)
        .padding([.vertical, .leading], Shell.gap)
        .readableText()
    }
}

/// Progress, Quick Open and Settings along the foot of the sidebar.
private struct SidebarDock: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Hairline()
            VStack(alignment: .leading, spacing: Space.s) {
                // The library shows its own along the bottom.
                if app.reader != nil, let progress = library.progress {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack(spacing: Space.s) {
                            Text(progress.label)
                                .font(.meta)
                                .monospacedDigit()
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Button("Cancel") { library.cancelImport() }.buttonStyle(SecondaryButtonStyle()).controlSize(.small)
                        }
                        ProgressBar(value: Double(progress.done) / Double(max(progress.total, 1)))
                    }
                    .padding(.horizontal, Space.xs)
                }
                HStack(spacing: Space.s) {
                    Button { app.quickOpen.present() } label: {
                        HStack(spacing: Space.xs + Space.xxs) {
                            Image(systemName: "magnifyingglass")
                                .font(.meta.weight(.medium))
                                .foregroundStyle(Color.secondaryText)
                                .accessibilityHidden(true)
                            Text("Quick Open")
                                .font(.buttonText)
                                .lineLimit(1)
                            Spacer(minLength: Space.xs)
                            KeyCap(keys: "⌘K")
                        }
                        .padding(.horizontal, Space.s)
                        .frame(maxWidth: .infinity, minHeight: ControlHeight.large, alignment: .leading)
                        .background(Color.quietFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
                    }
                    .buttonStyle(SidebarRowStyle())
                    .accessibilityLabel("Quick Open")
                    .help("Find documents, text and commands (⌘K)")

                    Button { openSettings() } label: {
                        Label("Settings", systemImage: "gearshape")
                            .labelStyle(.iconOnly)
                            .frame(width: ControlHeight.large, height: ControlHeight.large)
                            .background(Color.quietFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
                    }
                    .buttonStyle(ToolButtonStyle())
                    .help("Settings (⌘,)")
                }
            }
            .padding(Space.s)
        }
    }
}

/// Uses Astryx Stone's inverted action pill style, synced with light and dark mode.
private typealias SidebarRowStyle = SidebarItemStyle

private struct LibrarySidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    private var places: [LibraryScope] { [.all, .recent, .unfiled] + library.projects.map { .project($0.id) } }

    var body: some View {
        let byProject = Dictionary(grouping: app.documents, by: library.projectID)
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    SidebarNavRow(
                        title: "All documents", symbol: "books.vertical",
                        count: app.documents.count, isSelected: library.scope == .all
                    ) { library.scope = .all }
                    .id(LibraryScope.all)

                    SidebarNavRow(
                        title: "Recents", symbol: "clock",
                        count: nil, isSelected: library.scope == .recent
                    ) { library.scope = .recent }
                    .id(LibraryScope.recent)

                    SidebarNavRow(
                        title: "Unfiled", symbol: "tray",
                        count: byProject[nil]?.count ?? 0, isSelected: library.scope == .unfiled
                    ) { library.scope = .unfiled }
                    .modifier(DropRow(projectID: nil))
                    .id(LibraryScope.unfiled)

                    HStack(spacing: Space.xs) {
                        Text("Projects")
                            .font(.smallButtonText)
                            .foregroundStyle(Color.secondaryText)
                            .accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button { library.present(.newProject(moving: [])) } label: {
                            Label("New project", systemImage: "plus")
                        }
                        .buttonStyle(QuietIconStyle())
                        .help("Make an empty project (⇧⌘N)")
                        .disabled(library.phase != .ready)
                    }
                    .padding(.leading, Space.s)
                    .padding(.trailing, Space.xxs)
                    .padding(.top, Space.m)
                    .padding(.bottom, Space.xxs)

                    ForEach(library.projects) { project in
                        ProjectRow(project: project, count: byProject[project.id]?.count ?? 0)
                            .id(LibraryScope.project(project.id))
                    }

                    if library.projects.isEmpty {
                        Button { library.present(.newProject(moving: [])) } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: "folder.badge.plus")
                                    .font(.bodyText)
                                    .foregroundStyle(library.phase == .ready ? Color.secondaryText : .disabledText)
                                    .frame(width: 18)
                                    .accessibilityHidden(true)
                                Text("New project…")
                                    .font(.bodyText)
                                    .foregroundStyle(library.phase == .ready ? Color.secondaryText : .disabledText)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, Space.s)
                            .frame(minHeight: ControlHeight.regular)
                        }
                        .buttonStyle(SidebarRowStyle())
                        .disabled(library.phase != .ready)
                        .help("Group papers by course, topic or manuscript (⇧⌘N)")
                    }
                }
                .padding(.horizontal, Space.s)
                .padding(.bottom, Space.m)
            }
            .scrollIndicators(.never)
            .focusable(interactions: .activate)
            .focusEffectDisabled()
            .onMoveCommand { direction in
                guard let index = places.firstIndex(of: library.scope) else { return }
                let next = direction == .up || direction == .left ? index - 1 : index + 1
                if places.indices.contains(next) {
                    let target = places[next]
                    library.scope = target
                    proxy.scrollTo(target)
                }
            }
            .onDeleteCommand {
                if let project = library.scopeProject { library.present(.deleteProject(project)) }
            }
        }
    }
}

/// One navigation row with a fixed icon column and right-aligned count.
private struct SidebarNavRow: View {
    let title: String
    let symbol: String
    let count: Int?
    let isSelected: Bool
    var accessibilityDetail: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: Space.s) {
                Image(systemName: symbol)
                    .font(.bodyText)
                    .foregroundStyle(isSelected ? Color.onAction : .secondaryText)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(title)
                    .font(isSelected ? .documentTitle.weight(.semibold) : .bodyText)
                    .foregroundStyle(isSelected ? Color.onAction : .primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Space.xs)
                if let count {
                    Text(count, format: .number)
                        .font(.meta)
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.onAction : .secondaryText)
                }
            }
            .padding(.horizontal, Space.s)
            .frame(minHeight: ControlHeight.regular + Space.xxs)
        }
        .buttonStyle(SidebarRowStyle(isSelected: isSelected))
        .accessibilityLabel(accessibleLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var accessibleLabel: String {
        var parts = [title]
        if let accessibilityDetail { parts.append(accessibilityDetail) }
        if let count { parts.append("\(count)") }
        return parts.joined(separator: ", ")
    }
}

/// Makes a whole sidebar row accept documents, files and links, not just its text.
private struct DropRow: ViewModifier {
    @Environment(LibraryModel.self) private var library
    let projectID: String?
    var radius = Radius.control
    @State private var isTarget = false

    func body(content: Content) -> some View {
        content
            .dropDestination(for: LibraryDrop.self) { items, _ in
                library.drop(items, on: projectID)
            } isTargeted: { isTarget = $0 }
            .dropHighlight(isTarget, radius: radius)
    }
}

private struct ProjectRow: View {
    @Environment(LibraryModel.self) private var library
    let project: Project
    let count: Int
    @State private var isHovering = false

    var body: some View {
        let scope = LibraryScope.project(project.id)
        let isSelected = library.scope == scope
        let isLinked = project.folderPath != nil
        ZStack(alignment: .trailing) {
            SidebarNavRow(
                title: project.name,
                symbol: isLinked ? "externaldrive" : "folder",
                count: isHovering ? nil : count,
                isSelected: isSelected,
                accessibilityDetail: isLinked ? "linked folder" : nil
            ) {
                library.scope = scope
            }
            if isHovering {
                Menu {
                    ProjectMenuItems(project: project)
                } label: {
                    Label("Project options for \(project.name)", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                        .font(.meta.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.onAction : .secondaryText)
                        .frame(width: 22, height: 22)
                        .contentShape(.rect)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(.plain)
                .padding(.trailing, Space.xs)
                .help("Manage “\(project.name)”")
            }
        }
        .onHover { isHovering = $0 }
        .help((project.folderPath.map { $0 + "\n" } ?? "") + "Created \(project.createdAt.formatted(date: .abbreviated, time: .omitted))")
        .modifier(DropRow(projectID: project.id))
        .contextMenu { ProjectMenuItems(project: project) }
    }
}

private struct ReaderSidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    let session: ReaderSession
    @State private var isDropTarget = false
    @FocusState private var papersHaveFocus: Bool

    var body: some View {
        // PDFs and presentations both have page/slide thumbnails.
        let hasPages = session.document.kind == .pdf || session.document.kind == .pptx
        let tab = library.readerTab == .pages && !hasPages ? .contents : library.readerTab
        let items: [PaneTabs<LibraryModel.ReaderTab>.Item] =
            [.init("Contents", .contents)]
            + (hasPages ? [.init(session.document.kind == .pptx ? "Slides" : "Pages", .pages)] : [])
            + [.init("Papers", .documents)]

        VStack(spacing: 0) {
            PaneTabs(
                label: "Sidebar",
                items: items,
                selection: Binding(get: { tab }, set: { library.readerTab = $0 })
            )
            .padding(.horizontal, Space.m)
            .padding(.bottom, Space.s)

            switch tab {
            case .contents: ContentsList(session: session)
            case .pages: PageThumbnails(session: session)
            case .documents: documents
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Sibling papers in the current project or unfiled shelf, as compact rows.
    private var documents: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.xs) {
                Text(library.project(library.destinationProjectID)?.name ?? "Unfiled")
                    .font(.smallButtonText)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                AddMenu()
                    .labelStyle(.iconOnly)
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(QuietIconStyle())
                    .fixedSize()
            }
            .padding(.leading, Space.l)
            .padding(.trailing, Space.s + Space.xxs)
            .padding(.vertical, Space.xs)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xxs) {
                        ForEach(library.readerDocuments) { document in
                            let isOpen = document.id == session.document.id
                            PaperRow(
                                document: document,
                                isOpen: isOpen,
                                savedPage: isOpen ? session.currentPage : app.readingPositions[document.id]
                            ) {
                                library.open(document.id)
                                papersHaveFocus = true
                            }
                            .id(document.id)
                        }
                    }
                    .padding(.horizontal, Space.s)
                    .padding(.bottom, Space.m)
                }
                .scrollIndicators(.never)
                .onAppear { proxy.scrollTo(session.document.id, anchor: .center) }
                .onChange(of: session.document.id) { _, id in proxy.scrollTo(id) }
                .focusable()
                .focused($papersHaveFocus)
                .onMoveCommand { direction in
                    guard direction == .up || direction == .down else { return }
                    let documents = library.readerDocuments
                    guard let index = documents.firstIndex(where: { $0.id == session.document.id }) else { return }
                    let next = index + (direction == .up ? -1 : 1)
                    if documents.indices.contains(next) { library.open(documents[next].id) }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .dropDestination(for: LibraryDrop.self) { items, _ in
            library.drop(items, on: library.destinationProjectID)
        } isTargeted: { isDropTarget = $0 }
        .dropHighlight(isDropTarget, radius: Radius.control)
        .onDeleteCommand {
            if let document = library.document(session.document.id) { library.present(.deleteDocuments([document])) }
        }
    }
}

/// A flat document row in the reader's Papers tab.
private struct PaperRow: View {
    @Environment(LibraryModel.self) private var library
    let document: Document
    let isOpen: Bool
    let savedPage: Int?
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: Space.s) {
                Image(systemName: document.kind.symbol)
                    .font(.bodyText)
                    .foregroundStyle(isOpen ? Color.onAction : .secondaryText)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                Text(document.shortName)
                    .font(isOpen ? .documentTitle.weight(.semibold) : .bodyText)
                    .foregroundStyle(isOpen ? Color.onAction : .primaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: Space.xs)
                if let pageLabel {
                    Text(pageLabel)
                        .font(.meta)
                        .monospacedDigit()
                        .foregroundStyle(isOpen ? Color.onAction : .secondaryText)
                }
            }
            .padding(.horizontal, Space.s)
            .frame(minHeight: ControlHeight.regular + Space.xxs)
        }
        .buttonStyle(SidebarRowStyle(isSelected: isOpen))
        .help(document.name)
        .accessibilityLabel("\(document.name), \(document.kind.label)")
        .accessibilityAddTraits(isOpen ? .isSelected : [])
        .contextMenu {
            if !isOpen {
                Button("Open") { library.open(document.id) }
                Divider()
            }
            Button("Quick Look") { library.quickLook([document]) }
            Button("Rename…") { library.present(.renameDocument(document)) }
            MoveMenu(documents: [document])
            Divider()
            Button("Delete…", role: .destructive) { library.present(.deleteDocuments([document])) }
        }
    }

    private var pageLabel: String? {
        guard let savedPage, savedPage > 1 || isOpen else { return nil }
        switch document.kind {
        case .pdf, .pptx: return "p. \(savedPage)"
        case .text, .markdown, .html, .web: return nil
        }
    }
}

/// The outline of the open document, with subtle signals for sections carrying actual annotations.
private struct ContentsList: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    let session: ReaderSession

    var body: some View {
        switch session.loading {
        case .loading:
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small)
                Text("Reading the document").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            fallbackPane(detail: "The text of this document could not be read.")
        case .ready where session.sections.isEmpty:
            fallbackPane(detail: "No outline or headings were found in this document.")
        case .ready:
            let current = session.currentSection
            let isPaginated = session.document.kind.isPaginated
            let isSlide = session.document.kind == .pptx
            let annotations = isPaginated ? app.annotations(for: session.document.id) : []
            let counts = Self.annotationCounts(in: session.sections, annotations: annotations)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.xxs) {
                        ForEach(Array(session.sections.enumerated()), id: \.offset) { index, section in
                            ContentsRow(
                                section: section,
                                isCurrent: index == current,
                                annotationCount: counts[index] ?? 0,
                                showsPageNumber: isPaginated,
                                isSlide: isSlide
                            ) {
                                session.go(toSection: index)
                            }
                            .contextMenu { if isPaginated { SectionActions(session: session, index: index) } }
                            .id(index)
                        }
                        if session.sections.contains(where: \.isHeuristic) {
                            Text("Found from headings, so it may not be exact.")
                                .font(.meta)
                                .foregroundStyle(Color.secondaryText)
                                .lineLimit(3)
                                .padding(.horizontal, Space.s)
                                .padding(.top, Space.xs)
                        }
                    }
                    .padding(.horizontal, Space.s)
                    .padding(.bottom, Space.m)
                }
                .scrollIndicators(.never)
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
                .onChange(of: current) { _, next in if let next { proxy.scrollTo(next) } }
            }
        }
    }

    private func fallbackPane(detail: String) -> some View {
        EmptyPane("No contents", symbol: "list.bullet", detail: detail) {
            VStack(spacing: Space.s) {
                if session.document.kind == .pdf || session.document.kind == .pptx {
                    Button(session.document.kind == .pptx ? "Browse slides" : "Browse pages") { library.readerTab = .pages }
                        .buttonStyle(SecondaryButtonStyle())
                }
                Button("Browse papers") { library.readerTab = .documents }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    /// Assigns each annotation to the most specific section containing its page, avoiding double-counting nested sections.
    private static func annotationCounts(in sections: [DocumentSection], annotations: [Annotation]) -> [Int: Int] {
        guard !annotations.isEmpty, !sections.isEmpty else { return [:] }
        var counts: [Int: Int] = [:]
        for annotation in annotations {
            if let owner = sections.heading(at: annotation.page, offset: annotation.rects.first?.y ?? annotation.frame?.y) {
                counts[owner, default: 0] += 1
            }
        }
        return counts
    }
}

private struct ContentsRow: View {
    let section: DocumentSection
    let isCurrent: Bool
    let annotationCount: Int
    var showsPageNumber = true
    var isSlide = false
    let action: () -> Void

    var body: some View {
        let isTopLevel = section.level <= 0
        let indent = CGFloat(min(max(section.level, 0), 4)) * Space.m
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                Text(section.title)
                    .font(isCurrent ? .documentTitle.weight(.semibold) : isTopLevel ? .documentTitle : .bodyText)
                    .foregroundStyle(isCurrent || isTopLevel ? Color.primaryText : .secondaryText)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: Space.xs)
                if annotationCount > 0 {
                    HStack(spacing: Space.xxs) {
                        Image(systemName: "highlighter")
                            .font(.system(size: 9, weight: .medium))
                            .accessibilityHidden(true)
                        Text(annotationCount, format: .number)
                            .font(.meta)
                            .monospacedDigit()
                    }
                    .foregroundStyle(isCurrent ? Color.primaryText : .secondaryText)
                }
                if showsPageNumber {
                    Text(section.startPage, format: .number)
                        .font(.meta)
                        .monospacedDigit()
                        .foregroundStyle(isCurrent ? Color.primaryText : .secondaryText)
                        .frame(minWidth: 18, alignment: .trailing)
                }
            }
            .padding(.leading, Space.m + indent)
            .padding(.trailing, Space.s)
            .padding(.vertical, Space.xs + Space.xxs)
        }
        .buttonStyle(ReadingSectionRowStyle(isCurrent: isCurrent))
        .help(helpText)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var annotationSummary: String {
        annotationCount == 1 ? "1 annotation" : "\(annotationCount) annotations"
    }

    private var helpText: String {
        annotationCount > 0 ? "\(section.title) (\(annotationSummary))" : section.title
    }

    private var accessibilityText: String {
        var parts = [section.title]
        if showsPageNumber { parts.append("\(isSlide ? "slide" : "page") \(section.startPage)") }
        if annotationCount > 0 { parts.append(annotationSummary) }
        return parts.joined(separator: ", ")
    }
}
