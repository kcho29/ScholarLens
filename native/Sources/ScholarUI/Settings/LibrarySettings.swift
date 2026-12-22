import ScholarCore
import SwiftUI

struct LibrarySettings: View {
    @Environment(AppModel.self) private var app
    @State private var webImport: WebLibraryImport
    @State private var isPicking = false
    @State private var showsSkipped = true
    @State private var isConfirmingClear = false

    init(webImport: WebLibraryImport = WebLibraryImport()) { _webImport = State(initialValue: webImport) }

    var body: some View {
        Form {
            Section {
                LabeledContent("Documents", value: app.documents.count.formatted())
                LabeledContent("Messages", value: app.messageCount.formatted())
            } footer: {
                Caption("Documents, notes and conversations are stored on this Mac.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Section {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Import from the web app")
                        Caption("Choose the folder the web app runs from. Its projects, documents, notes and chats are copied here, and nothing in it changes.")
                    }
                    Spacer(minLength: Space.m)
                    Button("Choose folder…") { isPicking = true }
                        .keyboardShortcut("i")
                        .help("Choose folder (⌘I)")
                        .disabled(webImport.state == .importing || !app.isLoaded)
                }
                importResult
            }
            Section {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Clear library")
                        Caption("Deletes all projects, documents, notes and chats from ScholarLens. Your original files and settings are kept.")
                    }
                    Spacer(minLength: Space.m)
                    Button("Clear…", role: .destructive) { isConfirmingClear = true }
                        .disabled(app.isLibraryEmpty || webImport.state == .importing)
                }
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $isPicking, allowedContentTypes: [.folder]) { result in
            guard case .success(let folder) = result else { return }
            Task { await webImport.start(folder, into: app) }
        }
        .fileDialogMessage("Choose the folder the web app runs from.")
        .confirmationDialog("Clear your library?", isPresented: $isConfirmingClear) {
            Button("Clear library", role: .destructive) { app.clearLibrary() }
        } message: {
            Text("All projects, documents, notes and chats in ScholarLens will be deleted. This cannot be undone.")
        }
    }

    @ViewBuilder private var importResult: some View {
        switch webImport.state {
        case .idle: EmptyView()
        case .importing:
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small)
                Text("Importing…").foregroundStyle(.secondary)
            }
        case .failed(let message):
            Caption(message, isError: true)
        case .finished(let outcome):
            Text(outcome.summary).fixedSize(horizontal: false, vertical: true)
            if let provider = outcome.newProvider, app.settings.provider == provider {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    Caption("Answers now come from \(provider == .gemini ? "Gemini" : "the server at \(app.settings.endpoint)"), as in the web app.")
                    Spacer(minLength: Space.m)
                    Button("Use built-in model") { app.settingsEditor.provider = .builtIn }
                }
            }
            if !outcome.report.skipped.isEmpty {
                DisclosureGroup("\(outcome.report.skipped.count.formatted()) not imported", isExpanded: $showsSkipped) {
                    ForEach(Array(outcome.report.skipped.enumerated()), id: \.offset) { _, skipped in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skipped.item)
                            Caption(skipped.reason)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, Space.xs)
                    }
                }
            }
        }
    }
}

extension AppModel {
    var messageCount: Int {
        chats.values.reduce(0) { $0 + $1.count }
            + annotations.values.joined().reduce(0) { $0 + $1.messages.count }
            + tutorSessions.values.reduce(0) { $0 + $1.messages.count { !$0.isHidden } }
    }

    var isLibraryEmpty: Bool { projects.isEmpty && documents.isEmpty && chats.values.allSatisfy(\.isEmpty) }

    /// Settings are kept, as in the web app.
    func clearLibrary() {
        for key in chats.keys { setChat([], for: key) }
        for document in documents { deleteDocument(document.id) }
        for project in projects { deleteProject(project.id) }
    }
}
