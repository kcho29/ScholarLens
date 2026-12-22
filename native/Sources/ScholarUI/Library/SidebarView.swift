import ScholarCore
import SwiftUI

/// Places in the library, or the open document's neighbours and contents while reading.
struct SidebarView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Group {
            if let reader = app.reader { ReaderSidebar(session: reader) } else { LibrarySidebar() }
        }
        // Its own colour: the system's lets the desktop picture through, which clashes with the rest.
        .scrollContentBackground(.hidden)
        .background { Color.sidebar.ignoresSafeArea() }
    }
}

private struct LibrarySidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let counts = Dictionary(grouping: app.documents, by: library.projectID).mapValues(\.count)
        List(selection: Binding<LibraryScope?>(get: { library.scope }, set: { if let scope = $0 { library.scope = scope } })) {
            Label("All documents", systemImage: "books.vertical").tag(LibraryScope.all)
            Label("Recents", systemImage: "clock").tag(LibraryScope.recent)
            Label("Unfiled", systemImage: "tray")
                .modifier(DropRow(projectID: nil))
                .badge(counts[nil] ?? 0)
                .tag(LibraryScope.unfiled)

            Section("Projects") {
                ForEach(library.projects) { project in
                    ProjectRow(project: project)
                        .badge(counts[project.id] ?? 0)
                        .tag(LibraryScope.project(project.id))
                }
            }
        }
        .listStyle(.sidebar)
        .onDeleteCommand {
            if let project = library.scopeProject { library.present(.deleteProject(project)) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                Button("New project", systemImage: "plus.circle") { library.present(.newProject(moving: [])) }
                    .buttonStyle(.borderless)
                    .help("Make an empty project")
                Spacer()
            }
            .padding(Space.m)
            .disabled(library.phase != .ready)
        }
    }
}

/// Makes a whole sidebar row accept documents, files and links, not just its text.
private struct DropRow: ViewModifier {
    @Environment(LibraryModel.self) private var library
    let projectID: String?
    @State private var isTarget = false

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(.rect)
            .dropDestination(for: LibraryDrop.self) { items, _ in
                library.drop(items, on: projectID)
            } isTargeted: { isTarget = $0 }
            .background {
                if isTarget {
                    RoundedRectangle(cornerRadius: 6).fill(Color.brand.opacity(0.25)).padding(-Space.xs)
                }
            }
    }
}

private struct ProjectRow: View {
    @Environment(LibraryModel.self) private var library
    let project: Project

    var body: some View {
        Label(project.name, systemImage: project.folderPath == nil ? "folder" : "externaldrive")
            .help((project.folderPath.map { $0 + "\n" } ?? "") + "Created \(project.createdAt.formatted(date: .abbreviated, time: .omitted))")
            .modifier(DropRow(projectID: project.id))
            .contextMenu {
                Button("Add files…") { library.picker = .files(projectID: project.id) }
                Button("Add from link…") { library.linkDestination = .init(projectID: project.id) }
                Divider()
                Button(project.folderPath == nil ? "Link to folder…" : "Change folder…") {
                    library.picker = .linkedFolder(projectID: project.id)
                }
                if let path = project.folderPath {
                    Button("Rescan folder") { Task { await library.rescan(project) } }
                        .disabled(library.rescanning.contains(project.id))
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
                }
                Divider()
                Button("Rename…") { library.present(.renameProject(project)) }
                Button("Delete…", role: .destructive) { library.present(.deleteProject(project)) }
            }
    }
}

private struct ReaderSidebar: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    let session: ReaderSession

    var body: some View {
        // Only PDFs have page thumbnails. The choice is kept for the next PDF.
        let hasPages = session.document.kind == .pdf
        let tab = library.readerTab == .pages && !hasPages ? .documents : library.readerTab
        VStack(spacing: 0) {
            PaneTabs(
                label: "Sidebar",
                items: [.init("Documents", LibraryModel.ReaderTab.documents), .init("Contents", .contents)] + (hasPages ? [.init("Pages", .pages)] : []),
                selection: Binding(get: { tab }, set: { library.readerTab = $0 })
            )
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)

            switch tab {
            case .documents: documents
            case .contents: ContentsList(session: session)
            case .pages: PageThumbnails(session: session)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var documents: some View {
        List(selection: Binding<String?>(get: { app.reader?.document.id }, set: { if let id = $0 { library.open(id) } })) {
            Section(library.project(library.destinationProjectID)?.name ?? "Unfiled") {
                ForEach(library.readerDocuments) { document in
                    HStack(spacing: 10) {
                        DocumentCover(document: document, width: 27)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(document.shortName).lineLimit(1).truncationMode(.tail).accessibilityLabel("\(document.name), \(document.kind.label)")
                            Text(document.addedAt.dayLabel)
                                .font(.meta)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 3)
                        .help(document.name)
                        .contextMenu {
                            Button("Rename…") { library.present(.renameDocument(document)) }
                            MoveMenu(documents: [document])
                            Divider()
                            Button("Delete…", role: .destructive) { library.present(.deleteDocuments([document])) }
                        }
                        .tag(document.id)
                }
            }
        }
        .listStyle(.sidebar)
        .dropDestination(for: URL.self) { urls, _ in library.drop(urls, on: library.destinationProjectID) }
        .onDeleteCommand {
            if let document = library.document(session.document.id) { library.present(.deleteDocuments([document])) }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack {
                AddMenu().menuStyle(.borderlessButton).tint(.secondaryText).fixedSize()
                Spacer()
                if let progress = library.progress {
                    Text(progress.label).font(.meta).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .padding(Space.m)
        }
    }
}

/// The outline of the open document.
private struct ContentsList: View {
    let session: ReaderSession

    var body: some View {
        switch session.loading {
        case .loading:
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        case .failed:
            EmptyPane("No contents", symbol: "list.bullet", detail: "The text of this document could not be read.")
        case .ready where session.sections.isEmpty:
            EmptyPane("No contents", symbol: "list.bullet", detail: "No outline or headings were found in this document.")
        case .ready:
            let current = session.sections.lastIndex { $0.startPage <= session.currentPage }
            List {
                ForEach(Array(session.sections.enumerated()), id: \.offset) { index, section in
                    Button { session.go(to: section.startPage) } label: {
                        HStack(alignment: .firstTextBaseline) {
                            Text(section.title)
                                .fontWeight(index == current ? .semibold : section.level <= 0 ? .medium : .regular)
                                .foregroundStyle(index == current || section.level <= 0 ? AnyShapeStyle(.primary) : AnyShapeStyle(SecondaryText()))
                                .lineLimit(2)
                            Spacer(minLength: Space.s)
                            Text("\(section.startPage)").font(.meta).foregroundStyle(.secondary).monospacedDigit()
                        }
                        .padding(.leading, CGFloat(min(max(section.level, 0), 5)) * 14)
                        .padding(.vertical, 3)
                        .padding(.horizontal, 6)
                        .background(index == current ? AnyShapeStyle(.primary.opacity(0.09)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 6, style: .continuous))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(section.title)
                    .accessibilityLabel("\(section.title), page \(section.startPage)")
                    .accessibilityAddTraits(index == current ? .isSelected : [])
                }
                if session.sections.contains(where: \.isHeuristic) {
                    Text("Found from headings, so it may not be exact.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            .listStyle(.sidebar)
        }
    }
}
