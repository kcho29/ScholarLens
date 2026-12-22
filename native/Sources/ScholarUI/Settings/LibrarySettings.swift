import AppKit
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
                LabeledContent("Documents") { Text(app.documents.count.formatted()).foregroundStyle(.secondary) }
                LabeledContent("Messages") { Text(app.messageCount.formatted()).foregroundStyle(.secondary) }
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Caption("Documents, notes and conversations are stored on this Mac.")
                    Spacer(minLength: Space.m)
                    if let root = (app.services.store as? FileLibraryStore)?.root {
                        Button("Show in Finder") { NSWorkspace.shared.open(root) }
                            .linkStyle()
                            .help(root.path(percentEncoded: false))
                    }
                }
            }
            Section {
                HStack(alignment: .firstTextBaseline, spacing: Space.m) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text("Import from the web app")
                        Caption("Choose the folder with your exported web library. Its projects, documents, notes and chats are copied here, and nothing in it changes.")
                    }
                    Spacer(minLength: Space.m)
                    Button("Choose folder…") { isPicking = true }
                        .keyboardShortcut("o", modifiers: [.command, .control])
                        .help("Choose folder (⌃⌘O)")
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
        .fileDialogMessage("Choose the folder with your exported web library.")
        .confirmationDialog("Clear your library?", isPresented: $isConfirmingClear) {
            Button("Clear library", role: .destructive) { Task { await app.clearLibrary() } }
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
            let missing = outcome.missingFiles, others = outcome.otherSkipped
            if !missing.isEmpty {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Label("\(missing.count.formatted()) \(missing.count == 1 ? "document was" : "documents were") not imported because the web library no longer has the file", systemImage: "exclamationmark.triangle")
                    Caption("Add the original files again to read them here.")
                    SkippedList(items: missing)
                }
            }
            if !others.isEmpty {
                DisclosureGroup("\(others.count.formatted()) other \(others.count == 1 ? "item" : "items") not imported", isExpanded: $showsSkipped) { SkippedList(items: others) }
            }
        }
    }
}

private struct SkippedList: View {
    let items: [SkippedItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, skipped in
            VStack(alignment: .leading, spacing: 2) {
                Text(skipped.item)
                Caption(skipped.reason)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, Space.xs)
        }
    }
}

extension AppModel {
    var messageCount: Int {
        chats.values.reduce(0) { $0 + $1.count }
            + annotations.values.joined().reduce(0) { $0 + $1.messages.count }
            + tutorSessions.values.reduce(0) { $0 + $1.messages.count { !$0.isHidden } }
    }

    var isLibraryEmpty: Bool {
        projects.isEmpty && documents.isEmpty && chats.values.allSatisfy(\.isEmpty)
            && annotations.values.allSatisfy(\.isEmpty) && tutorSessions.isEmpty && !damagedRecords.contains { !$0.hasPrefix("settings-") }
    }

    /// Settings are kept, as in the web app.
    func clearLibrary() async {
        guard isLoaded else { return }
        clearings += 1
        for key in chats.keys { setChat([], for: key) }
        // Notes can outlive a document whose record was damaged, so go by everything that names one.
        let ids = Set(documents.map(\.id)).union(annotations.keys).union(tutorSessions.keys).union(readingPositions.keys)
        for id in ids { deleteDocument(id) }
        for project in projects { deleteProject(project.id) }
        conversations.discard(.project(nil))
        await flush()
        do { try await (services.store as? FileLibraryStore)?.removeLeftovers() }
        catch { errorMessage = "Some damaged files could not be deleted. \(error.localizedDescription)" }
    }
}
