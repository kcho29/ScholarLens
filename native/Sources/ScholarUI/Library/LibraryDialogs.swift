import AppKit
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
            .sheet(isPresented: Binding(get: { library.dialog != nil }, set: { if !$0, library.dialog != nil { library.dismissDialog() } })) {
                DialogSheet(dialog: library.dialog).environment(library)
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

/// A question or a message, in the app's own look.
private struct DialogSheet: View {
    @Environment(LibraryModel.self) private var library
    /// As it was when it appeared. The library forgets it before the sheet has gone.
    @State private var shown: LibraryModel.Dialog?
    @FocusState private var isNameFocused: Bool

    init(dialog: LibraryModel.Dialog?) { _shown = State(initialValue: dialog) }

    var body: some View {
        @Bindable var library = library
        if let dialog = shown {
            switch dialog {
            case .newProject(let moving):
                NewProjectSheet(moving: moving)
            case .addToProject(let project):
                AddToProjectSheet(project: project)
            default:
                standardDialog(dialog)
            }
        }
    }

    private func standardDialog(_ dialog: LibraryModel.Dialog) -> some View {
        @Bindable var library = library
        return VStack(alignment: .leading, spacing: Space.m) {
            Text(dialog.title).font(.screenTitle).fixedSize(horizontal: false, vertical: true)
            if !dialog.message.isEmpty { Text(dialog.message).foregroundStyle(Color.secondaryText).fixedSize(horizontal: false, vertical: true).textSelection(.enabled) }
            if dialog.asksForName {
                TextField("Name", text: $library.draftName).plainField().focused($isNameFocused).onAppear { isNameFocused = true }
            }
            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                if let cancel = dialog.cancelTitle {
                    Button(cancel, role: .cancel) { library.dismissDialog() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                }
                if let action = dialog.actionTitle {
                    if dialog.isDestructive {
                        // Not on Return, so that nothing is deleted by accident.
                        Button(action, role: .destructive) { confirm(dialog) }.buttonStyle(SecondaryButtonStyle())
                    } else {
                        Button(action) { confirm(dialog) }.buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction)
                            .disabled(dialog.asksForName && library.draftName.allSatisfy(\.isWhitespace))
                    }
                }
            }
            .controlSize(.large)
            .padding(.top, Space.s)
        }
        .padding(Space.xl)
        .frame(width: 420)
        .background(Color.raised)
        .readableText()
    }

    private func confirm(_ dialog: LibraryModel.Dialog) {
        guard case .locateFolder = dialog else {
            library.confirm(dialog)
            return library.dismissDialog()
        }
        // The file dialog cannot open while this one is still leaving.
        library.dismissDialog()
        Task {
            try? await Task.sleep(for: .milliseconds(350))
            library.confirm(dialog)
        }
    }
}

extension LibraryModel.Dialog {
    var asksForName: Bool { switch self { case .newProject, .renameProject, .renameDocument: true; default: false } }
    var isDestructive: Bool { switch self { case .deleteProject, .deleteDocuments, .removeMissing: true; default: false } }

    var cancelTitle: String? {
        switch self {
        case .removeMissing: "Keep"
        case .importReport, .damagedRecords: "OK"
        default: "Cancel"
        }
    }

    var actionTitle: String? {
        switch self {
        case .newProject: "Create"
        case .addToProject: "Add"
        case .renameProject, .renameDocument: "Rename"
        case .deleteProject, .deleteDocuments: "Delete"
        case .removeMissing: "Remove"
        case .importReport(let report): report.duplicates.isEmpty ? nil : report.duplicates.count == 1 ? "Add duplicate anyway" : "Add duplicates anyway"
        case .damagedRecords: "Show in Finder"
        case .locateFolder: "Locate folder…"
        case .folderInUse: "Open project"
        }
    }
}

extension LibraryModel.Dialog {
    var title: String {
        switch self {
        case .newProject: "New project"
        case .addToProject(let project): "Add documents to “\(project.name)”"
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
        case .folderInUse(let project): "This folder is already linked to “\(project.name)”"
        }
    }

    var message: String {
        switch self {
        case .newProject(let moving):
            switch moving.count {
            case 0: "Group related papers, link a folder on disk, or start with documents already in your library."
            case 1: "The selected document will be moved into this project."
            default: "\(moving.count) selected documents will be moved into this project."
            }
        case .addToProject:
            "Choose documents from your library to organize into this project."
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
        case .folderInUse: "A folder can belong to one project only, so that its files are not added twice."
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

/// Create a project, optionally linking a folder and filing existing library documents in one flow.
private struct NewProjectSheet: View {
    @Environment(LibraryModel.self) private var library
    let moving: [String]
    @State private var filter = ""
    @FocusState private var isNameFocused: Bool

    private var candidates: [Document] {
        let initial = Set(moving)
        return library.app.documents.sorted { a, b in
            let aPre = initial.contains(a.id), bPre = initial.contains(b.id)
            if aPre != bPre { return aPre }
            let aUnfiled = library.projectID(of: a) == nil, bUnfiled = library.projectID(of: b) == nil
            if aUnfiled != bUnfiled { return aUnfiled }
            return a.addedAt > b.addedAt
        }
    }

    var body: some View {
        @Bindable var library = library
        let count = library.draftSelection.count
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("New project").font(.screenTitle)
                Text("Group related papers, link a folder, or pull in documents already in your library.")
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Name").font(.documentTitle)
                TextField("Project name", text: $library.draftName, prompt: Text("e.g. Sequence models, Thesis"))
                    .labelsHidden()
                    .plainField()
                    .accessibilityLabel("Name")
                    .focused($isNameFocused)
            }

            folderRow
            if let owner = library.draftFolderOwner {
                HStack(spacing: Space.s) {
                    InlineError(message: "That folder is already linked to “\(owner.name)”.")
                    Button("Open project") {
                        library.dismissDialog()
                        library.show(owner)
                    }
                    .buttonStyle(SecondaryButtonStyle())
                    .controlSize(.small)
                }
            }

            if !candidates.isEmpty {
                DocumentChecklist(
                    title: "Include from library",
                    documents: candidates,
                    selection: $library.draftSelection,
                    filter: $filter
                )
            }

            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { library.dismissDialog() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(count > 0 ? "Create & add \(count)" : "Create project") {
                    library.confirm(.newProject(moving: moving))
                    library.dismissDialog()
                }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
                .disabled(library.draftName.allSatisfy(\.isWhitespace))
            }
            .controlSize(.large)
        }
        .padding(Space.xl)
        .frame(width: 480)
        .background(Color.raised)
        .readableText()
        .onAppear { isNameFocused = true }
    }

    private var folderRow: some View {
        HStack(spacing: Space.s) {
            Image(systemName: library.draftFolder == nil ? "folder.badge.plus" : "externaldrive")
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                if let folder = library.draftFolder {
                    Text(folder.lastPathComponent).font(.documentTitle).lineLimit(1)
                    Text(folder.path(percentEncoded: false))
                        .font(.meta).foregroundStyle(Color.secondaryText).lineLimit(1).truncationMode(.middle)
                } else {
                    Text("Link a folder (optional)").font(.documentTitle)
                    Text("Its documents are added here. Rescan it later for new ones.")
                        .font(.meta).foregroundStyle(Color.secondaryText).lineLimit(2)
                }
            }
            Spacer(minLength: Space.s)
            if library.draftFolder != nil {
                Button { library.draftFolder = nil } label: {
                    Label("Clear linked folder", systemImage: "xmark")
                }
                .buttonStyle(QuietIconStyle())
            } else {
                Button("Choose folder…", action: pickFolder)
                    .buttonStyle(SecondaryButtonStyle())
                    .controlSize(.small)
            }
        }
        .padding(Space.m)
        .background(Color.panel, in: .rect(cornerRadius: Radius.control, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
    }

    private func pickFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Link folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        library.chooseDraftFolder(url)
    }
}

/// Pull existing documents from the library into an existing project.
private struct AddToProjectSheet: View {
    @Environment(LibraryModel.self) private var library
    let project: Project
    @State private var filter = ""

    private var candidates: [Document] { library.documentsOutside(project.id) }

    var body: some View {
        @Bindable var library = library
        let count = library.draftSelection.count
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Add to “\(project.name)”").font(.screenTitle).lineLimit(2)
                Text("Choose documents already in your library. Papers in another project will move here.")
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if candidates.isEmpty {
                EmptyPane("Everything is already here", symbol: "checkmark.circle", detail: "All documents in your library belong to “\(project.name)”.")
                    .frame(height: 180)
            } else {
                DocumentChecklist(
                    title: "Library documents",
                    documents: candidates,
                    selection: $library.draftSelection,
                    filter: $filter
                )
            }

            HStack(spacing: Space.s) {
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { library.dismissDialog() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                if !candidates.isEmpty {
                    Button(count > 0 ? "Add \(count) \(count == 1 ? "document" : "documents")" : "Add") {
                        library.confirm(.addToProject(project))
                        library.dismissDialog()
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(count == 0)
                }
            }
            .controlSize(.large)
        }
        .padding(Space.xl)
        .frame(width: 480)
        .background(Color.raised)
        .readableText()
    }
}

/// Filterable multi-select document list shared by NewProjectSheet and AddToProjectSheet.
private struct DocumentChecklist: View {
    @Environment(LibraryModel.self) private var library
    let title: String
    let documents: [Document]
    @Binding var selection: Set<String>
    @Binding var filter: String
    @FocusState private var isFilterFocused: Bool

    private var filtered: [Document] {
        let words = filter.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return documents }
        return documents.filter { document in
            let projectName = library.project(document.projectID)?.name ?? "unfiled"
            let haystack = "\(document.name) \(projectName)".folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            return words.allSatisfy { haystack.contains($0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)) }
        }
    }

    /// Only those listed, so that nothing out of sight is picked.
    private var unfiledIDs: [String] {
        filtered.filter { library.projectID(of: $0) == nil }.map(\.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                Text(title).font(.documentTitle)
                if !selection.isEmpty {
                    Text("\(selection.count) selected")
                        .font(.meta).monospacedDigit()
                        .foregroundStyle(Color.onAction)
                        .padding(.horizontal, Space.s)
                        .padding(.vertical, Space.xxs)
                        .background(Color.actionFill, in: Capsule(style: .circular))
                }
                Spacer(minLength: 0)
                if !unfiledIDs.isEmpty {
                    let allUnfiledPicked = unfiledIDs.allSatisfy { selection.contains($0) }
                    Button(allUnfiledPicked ? "Clear unfiled" : "Select unfiled (\(unfiledIDs.count))") {
                        if allUnfiledPicked {
                            selection.subtract(unfiledIDs)
                        } else {
                            selection.formUnion(unfiledIDs)
                        }
                    }
                    .buttonStyle(.plain)
                    .font(.smallButtonText)
                    .foregroundStyle(Color.secondaryText)
                }
            }

            if documents.count > 5 {
                HStack(spacing: Space.xs) {
                    Image(systemName: "magnifyingglass")
                        .font(.meta).foregroundStyle(Color.secondaryText).accessibilityHidden(true)
                    TextField("Filter documents", text: $filter)
                        .textFieldStyle(.plain)
                        .font(.bodyText)
                        .focused($isFilterFocused)
                        .accessibilityLabel("Filter library documents")
                    if !filter.isEmpty {
                        Button { filter = "" } label: { Label("Clear filter", systemImage: "xmark") }
                            .buttonStyle(QuietIconStyle())
                    }
                }
                .padding(.horizontal, Space.s)
                .frame(height: ControlHeight.regular)
                .fieldFrame(isFocused: isFilterFocused)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: Space.xxs) {
                    ForEach(filtered) { document in
                        let picked = selection.contains(document.id)
                        let projectName = library.project(document.projectID)?.name
                        Button {
                            if picked { selection.remove(document.id) } else { selection.insert(document.id) }
                        } label: {
                            HStack(spacing: Space.s) {
                                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked ? Color.actionFill : .secondaryText)
                                    .accessibilityHidden(true)
                                Image(systemName: document.kind.symbol)
                                    .font(.meta)
                                    .foregroundStyle(Color.secondaryText)
                                    .frame(width: 14)
                                    .accessibilityHidden(true)
                                Text(document.shortName)
                                    .font(.bodyText)
                                    .foregroundStyle(Color.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: Space.s)
                                Text(projectName ?? "Unfiled")
                                    .font(.meta)
                                    .foregroundStyle(Color.secondaryText)
                                    .padding(.horizontal, Space.xs + Space.xxs)
                                    .padding(.vertical, Space.xxs)
                                    .background(Color.quietFill, in: Capsule(style: .circular))
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, Space.s)
                            .frame(minHeight: ControlHeight.regular)
                            .contentShape(.rect)
                        }
                        .buttonStyle(RowButtonStyle())
                        .accessibilityLabel("\(document.shortName), \(projectName ?? "Unfiled")")
                        .accessibilityAddTraits(picked ? .isSelected : [])
                    }
                    if filtered.isEmpty {
                        Text("No matching documents")
                            .font(.meta)
                            .foregroundStyle(Color.secondaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, Space.l)
                    }
                }
                .padding(Space.xs)
            }
            .frame(maxHeight: 200)
            .fixedSize(horizontal: false, vertical: filtered.count <= 5)
            .background(Color.panel, in: .rect(cornerRadius: Radius.control, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
        }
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

    private var clipboardLink: String? {
        guard let raw = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, LinkParser.url(from: raw) != nil else { return nil }
        return raw
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Add from link").font(.screenTitle)
                Text("Import a website article, a direct PDF, an arXiv paper, or a DOI into \(library.project(destination.projectID)?.name ?? "your library").")
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: Space.s) {
                TextField("Address", text: $text, prompt: Text("https://example.com/article or arxiv.org/abs/..."))
                    .labelsHidden()
                    .plainField()
                    .accessibilityLabel("Address")
                    .focused($isAddressFocused)
                    .disabled(work != nil)
                    .onChange(of: text) {
                        problem = nil
                        duplicate = nil
                    }
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let pasted = clipboardLink, work == nil {
                    Button("Paste") { text = pasted }
                        .buttonStyle(SecondaryButtonStyle())
                        .controlSize(.small)
                        .help("Paste link from clipboard")
                }
            }
            if let problem { InlineError(message: problem) }
            if let duplicate {
                Text("“\(duplicate.name)” is already in \(library.project(destination.projectID)?.name ?? "your library").")
                    .foregroundStyle(Color.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if work != nil {
                    ProgressView().controlSize(.small)
                    Text("Fetching article or PDF…").foregroundStyle(Color.secondaryText)
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(SecondaryButtonStyle()).keyboardShortcut(.cancelAction)
                Button(duplicate == nil ? "Import" : "Add anyway", action: add)
                    .buttonStyle(PrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(work != nil || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .controlSize(.large)
        }
        .padding(Space.xl)
        .frame(width: 460)
        .background(Color.raised)
        .readableText()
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
