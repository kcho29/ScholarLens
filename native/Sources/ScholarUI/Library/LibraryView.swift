import QuickLook
import ScholarCore
import SwiftUI

struct LibraryView: View {
    @Environment(LibraryModel.self) private var library
    @FocusState private var isSearchFocused: Bool
    @State private var isDropTarget = false

    var body: some View {
        @Bindable var library = library
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dropDestination(for: URL.self) { urls, _ in
                library.drop(urls, on: library.scopeProject?.id)
            } isTargeted: { isDropTarget = $0 }
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(Color.accentColor, lineWidth: 3)
                        .padding(Space.xs)
                        .allowsHitTesting(false)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if library.phase == .ready, !library.rows.isEmpty || library.progress != nil || library.notice != nil { LibraryStatusBar() }
            }
            .navigationTitle(library.title)
            .searchable(text: $library.query, placement: .toolbar, prompt: "Search")
            .searchFocused($isSearchFocused)
            .onChange(of: library.isSearchFocused) { _, wanted in isSearchFocused = wanted }
            .onChange(of: isSearchFocused) { _, focused in library.isSearchFocused = focused }
            .onChange(of: library.inputs, initial: true) { library.inputsChanged() }
            .onDisappear { library.isSearchFocused = false }
            .quickLookPreview($library.previewURL, in: library.previewURLs)
            .toolbar {
                if let project = library.scopeProject, project.folderPath != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Rescan folder", systemImage: "arrow.clockwise") {
                            Task { await library.rescan(project) }
                        }
                        .disabled(library.rescanning.contains(project.id))
                        .help("Look for files added to or removed from the folder")
                    }
                }
                ToolbarItem(placement: .primaryAction) { AddMenu() }
            }
    }

    @ViewBuilder private var content: some View {
        switch library.phase {
        case .loading:
            ProgressView("Opening your library")
        case .failed:
            ContentUnavailableView {
                Label("Your library could not be opened", systemImage: "exclamationmark.triangle")
            } description: {
                Text("Nothing has been changed.")
            } actions: {
                Button("Try again") { Task { await library.start() } }
            }
        case .ready:
            if library.rows.isEmpty { LibraryEmptyState() } else { LibraryTable() }
        }
    }
}

private struct LibraryTable: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var library = library
        Table(of: LibraryRow.self, selection: $library.selection, sortOrder: $library.sortOrder) {
            TableColumn("Name", value: \.name, comparator: .localizedStandard) { row in
                Label {
                    Text(row.name).truncationMode(.middle).accessibilityLabel("\(row.name), \(row.document.kind.label)")
                } icon: {
                    Image(systemName: row.document.kind.symbol)
                        .foregroundStyle(.secondary)
                        // Symbols differ in width; names should still line up.
                        .frame(width: 20)
                        .accessibilityHidden(true)
                }
                .help(row.name)
            }
            .width(min: 180, ideal: 340)

            if library.scopeProject == nil {
                TableColumn("Project", value: \.projectName, comparator: .localizedStandard) { row in
                    Text(row.projectName).foregroundStyle(.secondary)
                }
                .width(min: 80, ideal: 130)
            }

            TableColumn("Date", value: \.date) { row in
                Text(row.date, format: .dateTime.day().month(.abbreviated).year()).foregroundStyle(.secondary)
            }
            .width(min: 80, ideal: 100)

            TableColumn("Size", value: \.bytes) { row in
                Text(row.sizeLabel)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 70)

            TableColumn("Page", value: \.progress) { row in
                Text(row.progressLabel).monospacedDigit().foregroundStyle(.secondary)
            }
            .width(min: 60, ideal: 80)
        } rows: {
            ForEach(library.rows) { row in
                TableRow(row).itemProvider { DraggedDocument(id: row.id).itemProvider }
            }
        }
        .alternatingRowBackgrounds(.disabled)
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

private struct DocumentActions: View {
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
    @Environment(LibraryModel.self) private var library
    let documents: [Document]

    var body: some View {
        let ids = documents.map(\.id)
        let current = Set(documents.map(\.projectID))
        Menu("Move to project") {
            Button("New project…") { library.present(.newProject(moving: ids)) }
            Divider()
            ForEach(library.projects) { project in
                Button(project.name) { library.move(ids, to: project.id) }.disabled(current == [project.id])
            }
            if !library.projects.isEmpty { Divider() }
            Button("No project") { library.move(ids, to: nil) }.disabled(current == [nil])
        }
    }
}

/// Every way to bring something in. New documents go to the project being shown or read.
struct AddMenu: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Menu("Add", systemImage: "plus") {
            Button("Add files…") { library.picker = .files(projectID: library.destinationProjectID) }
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
        BottomBar {
            if let progress = library.progress {
                ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                    .frame(width: 120)
                    .accessibilityLabel("Adding documents")
                Text(progress.label).monospacedDigit()
                Spacer()
                Button("Cancel") { library.cancelImport() }.controlSize(.small)
            } else {
                Text(summary)
                Spacer()
                if let notice = library.notice { Text(notice) }
            }
        }
        .font(.meta)
        .foregroundStyle(.secondary)
        .background(.bar)
    }

    private var summary: String {
        let count = library.rows.count
        guard count > 0 else { return "" }
        let total = "\(count) \(count == 1 ? "document" : "documents")"
        return library.selection.count > 1 ? "\(library.selection.count) of \(total) selected" : total
    }
}

private struct LibraryEmptyState: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library

    var body: some View {
        if !library.query.trimmingCharacters(in: .whitespaces).isEmpty {
            ContentUnavailableView.search(text: library.query)
        } else if let project = library.scopeProject {
            ContentUnavailableView {
                Label("No documents in this project", systemImage: "folder")
            } description: {
                Text(project.folderPath == nil
                    ? "Drop files here, or drag documents onto the project in the sidebar."
                    : "No \(DocumentKind.importableDescription) files were found in the folder. Subfolders are not searched.")
            } actions: { addFiles }
        } else if app.documents.isEmpty {
            ContentUnavailableView {
                Label("No documents yet", systemImage: "books.vertical")
            } description: {
                Text("Drop \(DocumentKind.importableDescription) files here. ScholarLens keeps its own copy.")
            } actions: {
                HStack {
                    addFiles
                    Button("Open folder…") { library.picker = .folder }
                    Button("Add from link…") { library.linkDestination = .init() }
                }
            }
        } else {
            ContentUnavailableView(
                "Nothing unfiled", systemImage: "tray",
                description: Text("Every document is in a project.")
            )
        }
    }

    private var addFiles: some View {
        Button("Add files…") { library.picker = .files(projectID: library.scopeProject?.id) }
    }
}
