import ScholarCore
import SwiftUI
import UniformTypeIdentifiers

/// Every alert, sheet and file picker of the library, attached once at the root so they work
/// from the library, the reader and the menus alike.
struct LibraryDialogs: ViewModifier {
    @Environment(LibraryModel.self) private var library

    func body(content: Content) -> some View {
        @Bindable var library = library
        content
            .alert(
                library.dialog?.title ?? "",
                isPresented: Binding(get: { library.dialog != nil }, set: { if !$0 { library.dismissDialog() } }),
                presenting: library.dialog
            ) { dialog in
                DialogActions(dialog: dialog, name: $library.draftName) { library.confirm(dialog) }
            } message: { dialog in
                Text(dialog.message)
            }
            .sheet(item: $library.linkDestination) { LinkSheet(destination: $0) }
            .fileImporter(
                isPresented: Binding(get: { library.picker != nil }, set: { if !$0 { library.picker = nil } }),
                allowedContentTypes: library.picker?.choosesFolder == true ? [.folder] : DocumentKind.importableTypes,
                allowsMultipleSelection: library.picker?.choosesFolder != true
            ) { result in
                switch result {
                case .success(let urls): library.addPicked(urls)
                case .failure(let error): library.app.errorMessage = "The files could not be opened. \(error.localizedDescription)"
                }
            }
    }
}

/// Alert content does not inherit the environment, so everything is passed in.
private struct DialogActions: View {
    let dialog: LibraryModel.Dialog
    @Binding var name: String
    let confirm: () -> Void

    var body: some View {
        switch dialog {
        case .newProject:
            TextField("Name", text: $name)
            Button("Create", action: confirm)
            Button("Cancel", role: .cancel) {}
        case .renameProject, .renameDocument:
            TextField("Name", text: $name)
            Button("Rename", action: confirm)
            Button("Cancel", role: .cancel) {}
        case .deleteProject, .deleteDocuments:
            Button("Delete", role: .destructive, action: confirm)
            Button("Cancel", role: .cancel) {}
        case .removeMissing:
            Button("Remove", role: .destructive, action: confirm)
            Button("Keep", role: .cancel) {}
        case .importReport(let report):
            Button("OK", role: .cancel) {}
            if !report.duplicates.isEmpty {
                Button(report.duplicates.count == 1 ? "Add duplicate anyway" : "Add duplicates anyway", action: confirm)
            }
        case .damagedRecords:
            Button("OK", role: .cancel) {}
            Button("Show in Finder", action: confirm)
        case .locateFolder:
            Button("Locate folder…", action: confirm)
            Button("Cancel", role: .cancel) {}
        }
    }
}

extension LibraryModel.Dialog {
    var title: String {
        switch self {
        case .newProject: "New project"
        case .renameProject: "Rename project"
        case .renameDocument: "Rename document"
        case .deleteProject(let project): "Delete the project “\(project.name)”?"
        case .deleteDocuments(let documents):
            documents.count == 1 ? "Delete “\(documents[0].name)”?" : "Delete \(documents.count) documents?"
        case .importReport(let report): report.title
        case .removeMissing(let documents, _, _):
            documents.count == 1 ? "Remove a document that is no longer in the folder?" : "Remove \(documents.count) documents that are no longer in the folder?"
        case .damagedRecords: "Part of your library could not be read"
        case .locateFolder(let project, _): "Where is the folder of “\(project.name)”?"
        }
    }

    var message: String {
        switch self {
        case .newProject(let moving):
            switch moving.count {
            case 0: "Projects group documents, so you can chat about all of them at once."
            case 1: "The document will be moved into it."
            default: "\(moving.count) documents will be moved into it."
            }
        case .renameProject(let project):
            project.folderPath == nil ? "" : "The folder on your Mac keeps its name."
        case .renameDocument: ""
        case .deleteProject(let project):
            "The project and its chat are deleted. Its documents stay in your library, unfiled."
                + (project.folderPath == nil ? "" : " The folder on your Mac is not touched.")
        case .deleteDocuments(let documents):
            documents.count == 1
                ? "Its highlights, notes, chats and tutor session are deleted too. This cannot be undone. The file you added it from is not touched."
                : "Their highlights, notes, chats and tutor sessions are deleted too. This cannot be undone. The files you added them from are not touched."
        case .importReport(let report): report.message
        case .removeMissing(let documents, let project, let warning):
            "Not found in the folder of “\(project.name)”: \(ImportReport.list(documents.map(\.name))).\n\n\(warning) Removing cannot be undone."
        case .damagedRecords(let files):
            "ScholarLens could not read \(DamagedRecords.summary(files)). The damaged files were set aside, not deleted, and everything else was loaded."
        case .locateFolder(_, let reason): reason + " Your documents have not been changed."
        }
    }
}

extension LibraryModel.Picker {
    var choosesFolder: Bool { if case .files = self { false } else { true } }
}

extension LibraryModel {
    /// Asks first. Does nothing without a selection.
    func confirmDeletingSelection() {
        let documents = selectedDocuments
        if !documents.isEmpty { present(.deleteDocuments(documents)) }
    }
}

struct LinkSheet: View {
    @Environment(LibraryModel.self) private var library
    @Environment(\.dismiss) private var dismiss
    let destination: LibraryModel.LinkDestination
    @State private var text: String
    @State private var problem: String?
    @State private var duplicate: ImportedResource?
    @State private var work: Task<Void, Never>?
    @FocusState private var isAddressFocused: Bool

    init(destination: LibraryModel.LinkDestination) {
        self.destination = destination
        _text = State(initialValue: destination.text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Add from link").font(.screenTitle)
            Text("Paste the address of an article, a PDF, or an arXiv or DOI page.")
                .foregroundStyle(.secondary)
            TextField("Address", text: $text, prompt: Text("https://"))
                .labelsHidden()
                .plainField()
                .accessibilityLabel("Address")
                .focused($isAddressFocused)
                .disabled(work != nil)
                .onChange(of: text) {
                    problem = nil
                    duplicate = nil
                }
            if let problem { InlineError(message: problem) }
            if let duplicate {
                Text("“\(duplicate.name)” is already in \(library.project(destination.projectID)?.name ?? "your library").")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if work != nil {
                    ProgressView().controlSize(.small)
                    Text("Fetching").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(duplicate == nil ? "Add" : "Add anyway", action: add)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(work != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Color.panel)
        .tint(.brand)
        .onAppear { isAddressFocused = true }
        .onDisappear { work?.cancel() }
    }

    private func add() {
        guard work == nil else { return }
        problem = nil
        work = Task {
            defer { work = nil }
            do {
                if let duplicate {
                    try await library.save(duplicate, to: destination.projectID)
                } else if case .duplicate(let resource) = try await library.importLink(text, to: destination.projectID) {
                    duplicate = resource
                    return
                }
                dismiss()
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
