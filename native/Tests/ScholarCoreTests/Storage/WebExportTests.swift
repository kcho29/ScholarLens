import Foundation
import Testing
@testable import ScholarCore

private let exported = ProcessInfo.processInfo.environment["WEB_EXPORT_FOLDER"]

private struct NoSecrets: SecretStore {
    func geminiKey() -> String? { nil }
    func setGeminiKey(_ key: String?) throws {}
}

/// The last step of `native/scripts/web-export/test/export.test.mjs`, which makes the folder and checks the result.
@Suite(.enabled(if: exported != nil)) struct WebExportTests {
    private struct Result: Encodable {
        struct File: Encodable { let id, name, kind, path: String }
        struct Conversation: Encodable { let key: String; let texts: [String] }
        let counts: [String: Int]
        let isGeminiKeyImported: Bool
        let areSettingsImported: Bool
        let skipped: [String]
        let documents: [File]
        let notes: [String: [String]]
        let chats: [Conversation]
        let positions: [String: Int]
        let endpointModel: String
    }

    @Test func importsAnExportIntoAnEmptyLibrary() async throws {
        let folder = URL(filePath: try #require(exported), directoryHint: .isDirectory)
        let environment = ProcessInfo.processInfo.environment
        let home = try #require(environment["SCHOLARLENS_HOME"], "Never import into the real library.")
        let output = try #require(environment["WEB_EXPORT_RESULT"])
        try #require(!home.isEmpty)
        let store = FileLibraryStore()
        try #require(try await store.load().documents.isEmpty)

        let report = try await WebLibraryImporter(store: store, secrets: NoSecrets()).importLibrary(from: folder)
        // A second store, so that everything below was read back from disk.
        let library = try await FileLibraryStore().load()
        #expect(library.damagedRecords.isEmpty)

        let result = Result(
            counts: [
                "projects": report.projects, "documentsWithFile": report.documents, "annotations": report.annotations,
                "chats": report.chats, "tutorSessions": report.tutorSessions,
            ],
            isGeminiKeyImported: report.importedGeminiKey,
            areSettingsImported: report.importedSettings,
            skipped: report.skipped.map { "\($0.item): \($0.reason)" },
            documents: library.documents.map {
                .init(id: $0.id, name: $0.name, kind: $0.kind.rawValue, path: store.fileURL(for: $0).path(percentEncoded: false))
            },
            notes: library.annotations.mapValues { $0.map { $0.text + "|" + $0.note } },
            chats: library.chats.map { key, messages in .init(key: "\(key)", texts: messages.map(\.content)) },
            positions: library.readingPositions,
            endpointModel: library.settings.endpointModel
        )
        try JSONEncoder().encode(result).write(to: URL(filePath: output))
    }
}
