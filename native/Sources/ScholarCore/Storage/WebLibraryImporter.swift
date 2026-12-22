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
/// changed in the app since.
///
/// The importer never reads the library. It hands over one record at a time, and whoever holds the library combines
/// it with what is there at that moment. While the app is open that must be `AppModel.merge`, because the app keeps
/// a copy in memory and saves whole lists from it.
public struct WebLibraryImporter: Sendable {
    private let secrets: any SecretStore
    private let merge: @Sendable (ImportedRecord) async throws -> MergeResult

    public init(secrets: any SecretStore, merge: @escaping @Sendable (ImportedRecord) async throws -> MergeResult) {
        self.secrets = secrets
        self.merge = merge
    }

    /// For a library that no `AppModel` has open.
    public init(store: any LibraryStore, secrets: any SecretStore) {
        self.init(secrets: secrets) { try await store.merge($0) }
    }

    @concurrent
    public func importLibrary(from folder: URL) async throws -> WebImportReport {
        let web = try WebLibrary(folder: folder)
        let contents = web.contents
        var report = WebImportReport(skipped: web.skipped)

        for project in contents.projects {
            report.projects += try await merge(.project(project)).added
        }
        for document in contents.documents {
            try Task.checkCancellation()
            guard let file = web.files[document.id] else { continue }
            let result = try await merge(.document(document, file: file))
            report.documents += result.added
            if result == .unreadableFile {
                report.skipped.append(SkippedItem(item: "Document “\(document.name)”", reason: "Its file could not be read.", isMissingFile: true))
            }
        }
        for (id, annotations) in contents.annotations {
            report.annotations += try await merge(.annotations(annotations, documentID: id)).added
        }
        for (key, messages) in contents.chats {
            let result = try await merge(.chat(messages, key))
            report.chats += result.added
            if result == .conflict {
                report.skipped.append(SkippedItem(item: "A chat with " + WebLibrary.count(messages.count, "message"), reason: "This library already has a different version of it."))
            }
        }
        for (id, session) in contents.tutorSessions {
            report.tutorSessions += try await merge(.tutorSession(session, documentID: id)).added
        }
        if !contents.readingPositions.isEmpty { _ = try await merge(.readingPositions(contents.readingPositions)) }
        if web.hasSettings {
            let result = try await merge(.settings(contents.settings))
            report.importedSettings = result.added > 0
            if result == .conflict {
                report.skipped.append(SkippedItem(item: "Settings", reason: "You have already changed settings in this app."))
            }
        }
        if let key = web.geminiKey { importKey(key, report: &report) }
        return report
    }

    private func importKey(_ key: String, report: inout WebImportReport) {
        do {
            let result = try secrets.mergeGeminiKey(key)
            report.importedGeminiKey = result.added > 0
            if result == .conflict {
                report.skipped.append(SkippedItem(item: "Gemini key", reason: "This app already has a different key."))
            }
        } catch {
            report.skipped.append(SkippedItem(item: "Gemini key", reason: error.localizedDescription))
        }
    }
}

private extension MergeResult {
    var added: Int { if case .added(let count) = self { count } else { 0 } }
}
