import Foundation
import Observation
import ScholarCore

/// Imports a web library into the open one and remembers how it went.
@MainActor @Observable
final class WebLibraryImport {
    struct Outcome: Equatable {
        var report: WebImportReport
        /// Set when the web settings replaced the built-in model with another provider.
        var newProvider: ModelProvider?

        var missingFiles: [SkippedItem] { report.skipped.filter(\.isMissingFile) }
        var otherSkipped: [SkippedItem] { report.skipped.filter { !$0.isMissingFile } }

        var summary: String {
            let counts: [(Int, String, String)] = [
                (report.projects, "project", "projects"),
                (report.documents, "document", "documents"),
                (report.annotations, "note or highlight", "notes and highlights"),
                (report.chats, "chat", "chats"),
                (report.tutorSessions, "tutor session", "tutor sessions"),
            ]
            var parts = counts.filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.0 == 1 ? $0.1 : $0.2)" }
            if report.importedSettings { parts.append("your settings") }
            if report.importedGeminiKey { parts.append("your Gemini key") }
            return parts.isEmpty ? "Nothing new to import." : "Imported \(parts.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
        }
    }

    enum State: Equatable { case idle, importing, finished(Outcome), failed(String) }

    private(set) var state: State = .idle

    func start(_ folder: URL, into app: AppModel) async {
        guard state != .importing, app.isLoaded else { return }
        state = .importing
        await app.flush()
        let before = app.settings.provider
        let clearing = app.clearings
        let merge: @MainActor @Sendable (ImportedRecord) async throws -> MergeResult = { record in
            guard app.clearings == clearing else { throw LibraryCleared() }
            return try await app.merge(record)
        }
        let result: Result<WebImportReport, Error>
        do { result = .success(try await WebLibraryImporter(secrets: app.services.secrets, merge: merge).importLibrary(from: folder)) }
        catch {
            result = .failure(error)
            // The record that failed may be in memory only.
            await app.load()
        }
        await app.flush()
        app.settingsEditor.settingsWereReplaced()
        switch result {
        case .success(let report):
            let provider = app.settings.provider
            state = .finished(Outcome(report: report, newProvider: before == .builtIn && provider != .builtIn ? provider : nil))
        case .failure(let error):
            state = .failed(error.localizedDescription)
        }
    }
}
