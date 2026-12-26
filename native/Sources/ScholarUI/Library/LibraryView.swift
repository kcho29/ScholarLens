import QuickLook
import ScholarCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @FocusState private var isSearchFocused: Bool
    @State private var isDropTarget = false
    @State private var width: CGFloat = 0

    /// Too narrow for the title and every word in the header.
    private var isNarrow: Bool { width < 760 }
    private var isFiltering: Bool { !library.query.allSatisfy(\.isWhitespace) || library.kindFilter != .all }
    private var hasScopeDocuments: Bool { library.phase == .ready && (!library.rows.isEmpty || isFiltering) }
    private var showsEmptyImportActions: Bool {
        library.phase == .ready && library.rows.isEmpty && !isFiltering && (app.documents.isEmpty || library.scopeProject != nil)
    }
    /// The sidebar already shows totals next to All documents, Unfiled and each project.
    private var showsHeaderCount: Bool {
        !library.rows.isEmpty && (isFiltering || !library.showsSidebar || library.scope == .recent)
    }

    var body: some View {
        @Bindable var library = library
        VStack(spacing: 0) {
            header
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .dropDestination(for: URL.self) { urls, _ in
            library.drop(urls, on: library.scopeProject?.id)
        } isTargeted: { isDropTarget = $0 }
        .overlay {
            Color.clear.dropHighlight(isDropTarget, radius: Radius.container).padding(Space.s).allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if isDropTarget {
                Label(library.scopeProject.map { "Add to “\($0.name)”" } ?? "Add to your library", systemImage: "plus")
                    .font(.documentTitle)
                    .lineLimit(1)
                    .padding(.horizontal, Space.l)
                    .padding(.vertical, Space.s)
                    .raisedSurface()
                    .padding(Space.xl)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if library.phase == .ready, !library.selection.isEmpty || library.progress != nil || library.notice != nil {
                LibraryStatusBar()
            }
        }
        .background(Color.sheet)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: library.isSearchFocused) { _, wanted in
            if wanted, !hasScopeDocuments {
                library.isSearchFocused = false
            } else {
                isSearchFocused = wanted
            }
        }
        .onChange(of: isSearchFocused) { _, focused in library.isSearchFocused = focused }
        .onChange(of: library.inputs, initial: true) { library.inputsChanged() }
        .onDisappear { library.isSearchFocused = false }
        .quickLookPreview($library.previewURL, in: library.previewURLs)
    }

    private var header: some View {
        @Bindable var library = library
        return PanelHeader(isFirst: true, inset: Space.l) {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(library.title)
                    .font(.placeTitle)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                if showsHeaderCount {
                    Text(library.rows.count, format: .number)
                        .font(.documentTitle)
                        .monospacedDigit()
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityLabel("\(library.rows.count) \(library.rows.count == 1 ? "document" : "documents")")
                }
            }
            // The filter shrinks before the title is cut.
            .layoutPriority(1)
            Spacer(minLength: Space.m)
            if hasScopeDocuments {
                if library.scope == .all, !library.projects.isEmpty, library.layout == .covers {
                    Button { withMotion(.standard) { library.groupByProject.toggle() } } label: {
                        ToolLabel("By project", "folder", !isNarrow)
                    }
                    .buttonStyle(ToolButtonStyle(isOn: library.groupByProject))
                    .help(library.groupByProject ? "Show all documents together" : "Group documents by project")
                }
                LayoutSwitch()
                filterField
            }
            if let project = library.scopeProject {
                // Also in the menu beside it, and ⌘R.
                if project.folderPath != nil, !isNarrow {
                    Button { Task { await library.rescan(project) } } label: {
                        Label("Rescan folder", systemImage: "arrow.clockwise").labelStyle(.iconOnly)
                    }
                    .buttonStyle(ToolButtonStyle())
                    .disabled(library.rescanning.contains(project.id))
                    .help("Look for files added to or removed from the folder (⌘R)")
                }
                Menu {
                    ProjectMenuItems(project: project)
                } label: {
                    Label("Project options", systemImage: "ellipsis").labelStyle(.iconOnly)
                }
                .menuStyle(.button)
                .menuIndicator(.hidden)
                .buttonStyle(ToolButtonStyle())
                .fixedSize()
                .help("Rename, link folder or delete this project")
            }
            if library.phase == .ready, !showsEmptyImportActions {
                AddMenu()
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(PrimaryButtonStyle())
                    .fixedSize()
            }
        }
    }

    private var filterField: some View {
        @Bindable var library = library
        return HStack(spacing: Space.xs + Space.xxs) {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.meta.weight(.medium))
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            TextField("Filter documents", text: $library.query, prompt: Text(isNarrow ? "Filter" : "Filter documents"))
                .textFieldStyle(.plain)
                .font(.bodyText)
                .focused($isSearchFocused)
                .accessibilityLabel("Filter documents")
                .onExitCommand {
                    library.query = ""
                    isSearchFocused = false
                }
            if !library.query.isEmpty {
                Button { library.query = "" } label: { Label("Clear filter", systemImage: "xmark") }
                    .buttonStyle(QuietIconStyle())
            }
        }
        .padding(.horizontal, Space.s + Space.xxs)
        .frame(minWidth: isNarrow ? 100 : 132, maxWidth: 204)
        .frame(height: ControlHeight.regular)
        .fieldFrame(isFocused: isSearchFocused)
        .help("Filter by name, project, author or site (⌘F)")
    }

    @ViewBuilder private var content: some View {
        switch library.phase {
        case .loading:
            ProgressView("Opening your library")
        case .failed:
            EmptyPane("Your library could not be opened", symbol: "exclamationmark.triangle", detail: "Nothing has been changed.") {
                Button("Try again") { Task { await library.start() } }.buttonStyle(PrimaryButtonStyle())
            }
        case .ready:
            VStack(spacing: 0) {
                if !library.availableKindFilters.isEmpty {
                    KindFilterBar()
                }
                if library.rows.isEmpty {
                    LibraryEmptyState()
                } else if library.layout == .covers {
                    CoverGrid()
                } else {
                    VStack(spacing: 0) {
                        if let project = library.scopeProject {
                            ProjectBar(project: project)
                        } else if library.showsShelf {
                            ReadingShelf()
                        }
                        LibraryTable()
                    }
                }
            }
        }
    }
}

private struct LibraryTable: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var library = library
        Table(of: LibraryRow.self, selection: $library.selection, sortOrder: $library.sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { row in
                HStack(spacing: Space.s + Space.xxs) {
                    DocumentCover(document: row.document, width: 26)
                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(row.document.shortName).font(.documentTitle).lineLimit(1).truncationMode(.tail)
                        Text(row.origin).font(.meta).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .padding(.vertical, Space.xxs)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.name), \(row.document.kind.label)")
                .help(row.name)
            }
            .width(min: 180, ideal: 320)

            if library.scopeProject == nil {
                TableColumn("Project", value: \.projectName, comparator: .localizedStandard) { row in
                    Menu {
                        MoveMenuItems(documents: [row.document])
                    } label: {
                        ProjectPill(name: row.projectName)
                    }
                    .menuStyle(.button)
                    .menuIndicator(.hidden)
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Project, \(row.projectName.isEmpty ? "Unfiled" : row.projectName)")
                    .help(row.projectName.isEmpty ? "Move to a project" : "In \(row.projectName) — click to move")
                }
                .width(min: 96, ideal: 144)
            }

            TableColumn("Date", value: \.date) { row in
                Text(row.date.dayLabel).font(.meta).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 72, ideal: 92)

            TableColumn("Size", value: \.bytes) { row in
                Text(row.sizeLabel)
                    .font(.meta)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 58, ideal: 68)
            .alignment(.numeric)

            TableColumn("Progress", value: \.progress) { row in
                ReadingProgress(row: row, savedPage: library.app.readingPositions[row.id])
            }
            .width(min: 84, ideal: 116)
        } rows: {
            ForEach(library.rows) { row in
                TableRow(row).itemProvider { DraggedDocument(id: row.id).itemProvider }
            }
        }
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .background { TableLook() }
        .background(Color.sheet)
        // Rebuilt when the project column comes or goes, so the rest fill the width again.
        .id(library.scopeProject == nil)
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty { DocumentActions(documents: library.documents(ids)) }
        } primaryAction: { ids in
            if let first = library.documents(ids).first { library.open(first.id) }
        }
        .onDeleteCommand { library.confirmDeletingSelection() }
        .onKeyPress(.space) {
            guard !library.selection.isEmpty else { return .ignored }
            library.quickLook(library.selectedDocuments)
            return .handled
        }
    }
}

/// Where a document is filed. It turns light on a selected row, as the text beside it does.
private struct ProjectPill: View {
    @Environment(\.backgroundProminence) private var prominence
    let name: String

    var body: some View {
        HStack(spacing: Space.xs) {
            Text(name.isEmpty ? "Unfiled" : name)
                .lineLimit(1)
                .truncationMode(.tail)
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .semibold))
                .accessibilityHidden(true)
        }
        .font(.meta)
        .foregroundStyle(name.isEmpty ? AnyShapeStyle(SecondaryText()) : AnyShapeStyle(PrimaryText()))
        .padding(.horizontal, Space.s)
        .padding(.vertical, Space.xxs)
        .background(prominence == .increased ? Color.onSelection.opacity(0.18) : .quietFill, in: Capsule(style: .circular))
    }
}

struct DocumentActions: View {
    @Environment(LibraryModel.self) private var library
    let documents: [Document]

    var body: some View {
        Button("Open") { if let first = documents.first { library.open(first.id) } }
        Button("Quick Look") { library.quickLook(documents) }
        Divider()
        if documents.count == 1, let document = documents.first {
            Button("Rename…") { library.present(.renameDocument(document)) }
        }
        MoveMenu(documents: documents)
        Divider()
        Button("Delete…", role: .destructive) { library.present(.deleteDocuments(documents)) }
    }
}

struct MoveMenu: View {
    let documents: [Document]

    var body: some View {
        Menu("Move to project") {
            MoveMenuItems(documents: documents)
        }
    }
}

/// Shared menu items for assigning one or more documents to a project.
struct MoveMenuItems: View {
    @Environment(LibraryModel.self) private var library
    let documents: [Document]

    var body: some View {
        let ids = documents.map(\.id)
        let current = Set(documents.map(\.projectID))
        Button("New project…", systemImage: "folder.badge.plus") { library.present(.newProject(moving: ids)) }
        if !library.projects.isEmpty {
            Divider()
            ForEach(library.projects) { project in
                Button {
                    library.move(ids, to: project.id, announce: true)
                } label: {
                    if current == [project.id] {
                        Label(project.name, systemImage: "checkmark")
                    } else {
                        Label(project.name, systemImage: project.folderPath == nil ? "folder" : "externaldrive")
                    }
                }
                .disabled(current == [project.id])
            }
        }
        if current != [nil] {
            Divider()
            Button("Remove from project", systemImage: "tray") {
                library.move(ids, to: nil, announce: true)
            }
        }
    }
}

/// Shared management actions for a project, used in both the project header and sidebar.
struct ProjectMenuItems: View {
    @Environment(LibraryModel.self) private var library
    let project: Project

    var body: some View {
        Button("Add files…", systemImage: "doc.badge.plus") { library.picker = .files(projectID: project.id) }
        if !library.documentsOutside(project.id).isEmpty {
            Button("Add from library…", systemImage: "books.vertical") { library.present(.addToProject(project)) }
        }
        Button("Add from link…", systemImage: "link") { library.linkDestination = .init(projectID: project.id) }
        Divider()
        if let path = project.folderPath {
            Button("Rescan folder", systemImage: "arrow.clockwise") { Task { await library.rescan(project) } }
                .disabled(library.rescanning.contains(project.id))
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
            Button("Change folder…", systemImage: "externaldrive") { library.picker = .linkedFolder(projectID: project.id) }
            Button("Unlink folder", systemImage: "link.badge.minus") { library.unlinkFolder(of: project) }
        } else {
            Button("Link to folder…", systemImage: "externaldrive.badge.plus") { library.picker = .linkedFolder(projectID: project.id) }
        }
        Divider()
        Button("Rename…", systemImage: "pencil") { library.present(.renameProject(project)) }
        Button("Delete project…", systemImage: "trash", role: .destructive) { library.present(.deleteProject(project)) }
    }
}

/// Compact workspace bar at the top of a project showing progress, folder link and quick filing.
struct ProjectBar: View {
    @Environment(LibraryModel.self) private var library
    let project: Project

    var body: some View {
        let summary = library.summary(for: project)
        let outsideCount = library.documentsOutside(project.id).count
        HStack(spacing: Space.m) {
            HStack(spacing: Space.s) {
                if let fraction = summary.fraction, summary.read > 0 {
                    ProgressBar(value: fraction)
                        .frame(width: 44)
                }
                Text(summary.label)
                    .font(.meta)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
            }
            if let path = project.folderPath {
                BarDivider()
                HStack(spacing: Space.xs) {
                    Image(systemName: "externaldrive")
                        .font(.meta)
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityHidden(true)
                    Text(URL(filePath: path).lastPathComponent)
                        .font(.meta)
                        .foregroundStyle(Color.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(path)
                    Button {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
                    } label: {
                        Label("Show in Finder", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(QuietIconStyle())
                    .help("Show linked folder in Finder")
                }
            }
            Spacer(minLength: Space.s)
            if project.folderPath == nil {
                Button { library.picker = .linkedFolder(projectID: project.id) } label: {
                    Label("Link folder", systemImage: "externaldrive.badge.plus")
                }
                .buttonStyle(ToolButtonStyle())
                .font(.smallButtonText)
                .help("Mirror a folder on your Mac into this project")
            }
            if outsideCount > 0 {
                Button { library.present(.addToProject(project)) } label: {
                    Label("Add from library", systemImage: "plus")
                }
                .buttonStyle(SecondaryButtonStyle())
                .controlSize(.small)
                .help("Move existing documents from your library into this project")
            }
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Color.panel, in: .rect(cornerRadius: Radius.container, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.container, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
        .padding(.horizontal, Space.l)
        .padding(.top, Space.xs)
        .padding(.bottom, Space.s)
    }
}

/// Every way to bring something in. New documents go to the project being shown or read.
struct AddMenu: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Menu("Add", systemImage: "plus") {
            Button("Add files…") { library.picker = .files(projectID: library.destinationProjectID) }
            if let project = library.scopeProject, !library.documentsOutside(project.id).isEmpty {
                Button("Add from library…") { library.present(.addToProject(project)) }
            }
            Button("Add from link…") { library.linkDestination = .init(projectID: library.destinationProjectID) }
            Divider()
            Button("Open folder as project…") { library.picker = .folder }
            Button("New project…") { library.present(.newProject(moving: [])) }
        }
        .help("Add documents")
        .disabled(library.phase != .ready)
    }
}

private struct LibraryStatusBar: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        FloatingBar {
            if library.undoMove == nil, let progress = library.progress {
                ProgressBar(value: Double(progress.done) / Double(max(progress.total, 1)))
                    .frame(width: 120)
                    .accessibilityRepresentation {
                        ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1))).accessibilityLabel("Adding documents")
                    }
                Text(progress.label)
                    .font(.meta)
                    .monospacedDigit()
                    .foregroundStyle(Color.secondaryText)
                Spacer(minLength: Space.s)
                Button("Cancel") { library.cancelImport() }.buttonStyle(SecondaryButtonStyle()).controlSize(.small)
            } else if library.notice == nil {
                SelectionControls()
            } else if library.selection.isEmpty {
                NoticeLine()
            } else {
                // The notice first: what it can undo is gone in a few seconds, and the selection stays.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.m) {
                        NoticeLine()
                        BarDivider()
                        SelectionControls()
                    }
                    NoticeLine()
                }
            }
        }
    }
}

/// Lies over the bottom of the library or the paper for as long as there is something to say.
struct FloatingBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.m) { content }
            .padding(.horizontal, Space.m)
            .frame(minHeight: 40)
            .raisedSurface(.medium, radius: Radius.container)
            .padding(Space.l)
    }
}

/// What just happened, and the way back.
struct NoticeLine: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        HStack(spacing: Space.m) {
            Text(library.notice ?? "")
                .font(.meta)
                .foregroundStyle(Color.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)
            if library.undoMove != nil {
                Button("Undo") { library.undoLastMove() }
                    .buttonStyle(SecondaryButtonStyle())
                    .controlSize(.small)
                    .fixedSize()
            }
        }
    }
}

private struct SelectionControls: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let selected = library.selectedDocuments
        HStack(spacing: Space.m) {
            HStack(spacing: Space.xs) {
                Text("\(selected.count) selected")
                    .font(.buttonText)
                    .monospacedDigit()
                    .foregroundStyle(Color.primaryText)
                Button { library.selection = [] } label: { Label("Clear selection", systemImage: "xmark") }
                    .buttonStyle(QuietIconStyle())
                    .help("Clear selection")
            }
            .fixedSize()
            BarDivider()
            Menu {
                MoveMenuItems(documents: selected)
            } label: {
                HStack(spacing: Space.xs) {
                    Image(systemName: "folder")
                    Text("Move to project")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                }
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(SecondaryButtonStyle())
            .controlSize(.small)
            .fixedSize()
            .help("Organize selected documents into a project")

            Button(role: .destructive) { library.confirmDeletingSelection() } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(SecondaryButtonStyle())
            .controlSize(.small)
            .fixedSize()
            .help("Delete selected documents")
        }
    }
}

private struct KindFilterBar: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: Space.xs) {
                ForEach(library.availableKindFilters, id: \.filter) { item in
                    let isSelected = library.kindFilter == item.filter
                    Button {
                        withMotion(.quick) { library.kindFilter = item.filter }
                    } label: {
                        HStack(spacing: Space.xs) {
                            Image(systemName: item.filter.symbol)
                                .font(.meta)
                                .accessibilityHidden(true)
                            Text(item.filter.label)
                                .font(.smallButtonText)
                            Text(item.count, format: .number)
                                .font(.meta)
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? Color.onAction : .secondaryText)
                        }
                        .foregroundStyle(isSelected ? Color.onAction : .primaryText)
                        .padding(.horizontal, Space.s + Space.xs)
                        .frame(height: ControlHeight.regular)
                        .background(isSelected ? Color.actionFill : .quietFill, in: Capsule(style: .circular))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(item.filter.label), \(item.count)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.bottom, Space.s)
        }
        .scrollIndicators(.never)
    }
}

private struct LibraryEmptyState: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let trimmed = library.query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            EmptyPane(
                "No matching documents",
                symbol: "line.3.horizontal.decrease",
                detail: "Nothing in \(library.title) matches “\(trimmed)”."
            ) {
                HStack(spacing: Space.s) {
                    Button("Clear filter") { library.query = "" }
                        .buttonStyle(SecondaryButtonStyle())
                    if library.kindFilter != .all {
                        Button("Show all formats") { library.kindFilter = .all }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                }
            }
        } else if library.kindFilter != .all {
            EmptyPane(
                "No \(library.kindFilter.label.lowercased()) here",
                symbol: library.kindFilter.symbol,
                detail: "Nothing in \(library.title) matches this format filter."
            ) {
                Button("Show all formats") { library.kindFilter = .all }
                    .buttonStyle(SecondaryButtonStyle())
            }
        } else if let project = library.scopeProject {
            EmptyScreen(
                title: "No documents in this project",
                detail: project.folderPath == nil
                    ? "Drop files here, paste a web link, pick documents from your library, or link a folder."
                    : "No \(DocumentKind.importableDescription) files were found in the folder. Subfolders are not searched."
            ) {
                addFiles
                Group {
                    if !library.documentsOutside(project.id).isEmpty {
                        Button("Add from library…") { library.present(.addToProject(project)) }
                    }
                    if project.folderPath == nil {
                        Button("Link folder…") { library.picker = .linkedFolder(projectID: project.id) }
                    }
                    Button("Add from link…") { library.linkDestination = .init(projectID: project.id) }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        } else if app.documents.isEmpty {
            EmptyScreen(
                title: "Start your library",
                detail: "Drop \(DocumentKind.importableDescription) files here, or paste a website, arXiv or DOI link."
            ) {
                addFiles
                Group {
                    Button("Add from link…") { library.linkDestination = .init() }
                    Button("Open folder as project…") { library.picker = .folder }
                    Button("Import web library…") {
                        app.settingsEditor.tab = .library
                        openSettings()
                    }
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        } else {
            EmptyPane("Nothing unfiled", symbol: "tray", detail: "Every document is in a project.")
        }
    }

    private var addFiles: some View {
        Button("Add files…") { library.picker = .files(projectID: library.scopeProject?.id) }
            .buttonStyle(PrimaryButtonStyle())
    }
}
