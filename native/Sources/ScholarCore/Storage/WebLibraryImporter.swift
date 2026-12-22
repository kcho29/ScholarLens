import Foundation

public struct WebImportReport: Sendable, Hashable {
    /// Counts of what this import added. Everything already in the library is left as it was.
    public var projects = 0
    public var documents = 0
    public var annotations = 0
    public var chats = 0
    public var tutorSessions = 0
    public var importedSettings = false
    public var importedGeminiKey = false
    public var skipped: [SkippedItem] = []
}

/// Copies a web library into the native one. Importing again adds only what is new, and never overwrites anything
/// changed in the app since. Call `AppModel.flush()` first and `load()` afterwards.
public struct WebLibraryImporter: Sendable {
    private let store: any LibraryStore
    private let secrets: any SecretStore

    public init(store: any LibraryStore, secrets: any SecretStore) {
        self.store = store
        self.secrets = secrets
    }

    @concurrent
    public func importLibrary(from folder: URL) async throws -> WebImportReport {
        let web = try WebLibrary(folder: folder)
        let current = try await store.load()
        var report = WebImportReport(skipped: web.skipped)

        let projectIDs = Set(current.projects.map(\.id))
        for project in web.contents.projects where !projectIDs.contains(project.id) {
            try await store.save(project)
            report.projects += 1
        }

        var available = Set(current.documents.map(\.id))
        for document in web.contents.documents where !available.contains(document.id) {
            try Task.checkCancellation()
            guard let file = web.files[document.id], let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
                report.skipped.append(SkippedItem(item: "Document “\(document.name)”", reason: "Its file could not be read.", isMissingFile: true))
                continue
            }
            try await store.save(document, data: data)
            available.insert(document.id)
            report.documents += 1
        }

        for (id, annotations) in web.contents.annotations where available.contains(id) {
            let existing = current.annotations[id] ?? []
            let existingIDs = Set(existing.map(\.id))
            let new = annotations.filter { !existingIDs.contains($0.id) }
            guard !new.isEmpty else { continue }
            try await store.save(existing + new, for: id)
            report.annotations += new.count
        }

        for (key, messages) in web.contents.chats {
            if case .document(let id) = key, !available.contains(id) { continue }
            let existing = current.chats[key] ?? []
            // Replace a chat only when the web copy is the same conversation carried further.
            if messages.count > existing.count, messages.map(\.id).starts(with: existing.map(\.id)) {
                try await store.save(messages, for: key)
                report.chats += 1
            } else if !existing.map(\.id).starts(with: messages.map(\.id)) {
                report.skipped.append(SkippedItem(item: "A chat with " + WebLibrary.count(messages.count, "message"), reason: "This library already has a different version of it."))
            }
        }

        for (id, session) in web.contents.tutorSessions where available.contains(id) && current.tutorSessions[id] == nil {
            try await store.save(session, for: id)
            report.tutorSessions += 1
        }

        let positions = web.contents.readingPositions.filter { available.contains($0.key) }
            .merging(current.readingPositions) { _, native in native }
        if positions != current.readingPositions { try await store.save(readingPositions: positions) }

        try await importSettings(web, current: current.settings, report: &report)
        return report
    }

    private func importSettings(_ web: WebLibrary, current: AppSettings, report: inout WebImportReport) async throws {
        if web.hasSettings, web.contents.settings != current {
            if current == AppSettings() {
                try await store.save(web.contents.settings)
                report.importedSettings = true
            } else {
                report.skipped.append(SkippedItem(item: "Settings", reason: "You have already changed settings in this app."))
            }
        }
        guard let key = web.geminiKey, secrets.geminiKey() != key else { return }
        guard secrets.geminiKey() == nil else {
            report.skipped.append(SkippedItem(item: "Gemini key", reason: "This app already has a different key."))
            return
        }
        do {
            try secrets.setGeminiKey(key)
            report.importedGeminiKey = true
        } catch {
            report.skipped.append(SkippedItem(item: "Gemini key", reason: error.localizedDescription))
        }
    }
}
