import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Suite struct LibrarySettingsTests {
    @Test func clearingRemovesEverythingButSettings() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = FakeSecrets("AIza-kept")
        let app = await makeApp(secrets: secrets, store: FileLibraryStore(root: root))
        app.updateSettings { $0.endpointModel = "kept" }
        let project = app.addProject(name: "Thesis")
        let document = Document(name: "a.txt", kind: .text, projectID: project.id)
        #expect(await app.addDocument(document, data: Data("hi".utf8)))
        app.setChat([ChatMessage(role: .user, content: "?")], for: .document(document.id))
        app.setChat([ChatMessage(role: .user, content: "?")], for: .project(project.id))
        // A chat whose project is already gone.
        app.setChat([ChatMessage(role: .user, content: "?")], for: .project("orphan"))
        app.addAnnotation(Annotation(kind: .assistant(.explain), page: 1, messages: [ChatMessage(role: .assistant, content: "!")]), to: document.id)
        app.setTutorSession(TutorSession(scope: "All", depth: .recall, chunks: []), for: document.id)
        app.setReadingPosition(4, for: document.id)
        app.open(document)
        #expect(app.messageCount == 4 && !app.isLibraryEmpty)

        await app.clearLibrary()
        #expect(app.isLibraryEmpty && app.messageCount == 0 && app.reader == nil && app.errorMessage == nil)
        let saved = try await FileLibraryStore(root: root).load()
        #expect(saved.projects.isEmpty && saved.documents.isEmpty && saved.annotations.isEmpty && saved.chats.isEmpty)
        #expect(saved.tutorSessions.isEmpty && saved.readingPositions.isEmpty)
        #expect(saved.settings.endpointModel == "kept" && secrets.geminiKey() == "AIza-kept")
    }

    /// Notes can outlive their document's record: a damaged one is set aside when the library opens.
    @Test func clearingAlsoRemovesWhatADamagedRecordLeftBehind() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let first = await makeApp(store: FileLibraryStore(root: root))
        first.updateSettings { $0.endpointModel = "kept" }
        #expect(await first.addDocument(Document(id: "doc-1", name: "a.txt", kind: .text), data: Data("private".utf8)))
        first.addAnnotation(Annotation(kind: .assistant(.explain), page: 1, messages: [ChatMessage(role: .assistant, content: "!")]), to: "doc-1")
        first.setTutorSession(TutorSession(scope: "All", depth: .recall, chunks: []), for: "doc-1")
        first.setReadingPosition(4, for: "doc-1")
        await first.flush()
        #expect(await first.addDocument(Document(id: "doc-2", name: "b.txt", kind: .text), data: Data("private".utf8)))
        for id in ["doc-1", "doc-2"] { try Data("{private, broken".utf8).write(to: root.appending(path: "documents/\(id).json")) }

        let app = await makeApp(store: FileLibraryStore(root: root))
        #expect(app.documents.isEmpty && app.messageCount == 1)
        #expect(!app.isLibraryEmpty, "there is something to clear")
        await app.clearLibrary()
        #expect(app.messageCount == 0)
        let saved = try await FileLibraryStore(root: root).load()
        #expect(saved.annotations.isEmpty && saved.tutorSessions.isEmpty && saved.readingPositions.isEmpty)
        for folder in ["files", "damaged"] {
            #expect(try FileManager.default.contentsOfDirectory(atPath: root.appending(path: folder).path).isEmpty, "\(folder)")
        }
        #expect(saved.settings.endpointModel == "kept")
    }

    @Test func importReportsWhatArrivedWhatDidNotAndTheNewProvider() async throws {
        let web = try makeWebLibrary()
        defer { try? FileManager.default.removeItem(at: web) }
        let app = await makeApp()
        let job = WebLibraryImport()
        await job.start(web, into: app)
        guard case .finished(let outcome) = job.state else { Issue.record("\(job.state)"); return }
        #expect(outcome.summary == "Imported 1 project, 1 document, and your settings.")
        #expect(outcome.missingFiles.map(\.item) == ["Document “gone.pdf”"] && outcome.otherSkipped.isEmpty && outcome.newProvider == .endpoint)
        #expect(app.documents.map(\.name) == ["a.txt"] && app.settings.provider == .endpoint)

        app.settingsEditor.provider = .builtIn
        await job.start(web, into: app)
        guard case .finished(let again) = job.state else { Issue.record("\(job.state)"); return }
        // With nothing else changed the settings still count as untouched, so they arrive again and are announced again.
        #expect(again.report.documents == 0 && again.newProvider == .endpoint)
        #expect(app.documents.count == 1)
    }

    @Test func anExportedFolderWithAnyNameIsAccepted() async throws {
        let web = try makeWebLibrary()
        let exported = web.deletingLastPathComponent().appending(path: "Exported library " + UUID().uuidString)
        try FileManager.default.moveItem(at: web.appending(path: ".scholarlens-data"), to: exported)
        defer { for url in [web, exported] { try? FileManager.default.removeItem(at: url) } }
        let app = await makeApp()
        let job = WebLibraryImport()
        await job.start(exported, into: app)
        #expect(app.documents.map(\.name) == ["a.txt"])
    }

    @Test func changesMadeWhileReloadingSurvive() async {
        let app = await makeApp()
        let document = Document(name: "a.txt", kind: .text)
        await app.addDocument(document, data: Data())
        for round in 1...20 {
            let reload = Task { await app.load() }
            for _ in 0..<round { await Task.yield() }
            app.addAnnotation(Annotation(kind: .comment, page: round), to: document.id)
            await reload.value
            #expect(app.annotations(for: document.id).count == round)
        }
    }

    @Test func importKeepsSettingsThatWereAlreadyChanged() async throws {
        let web = try makeWebLibrary()
        defer { try? FileManager.default.removeItem(at: web) }
        let app = await makeApp { $0.builtInModelPath = "/m.gguf" }
        let job = WebLibraryImport()
        await job.start(web, into: app)
        guard case .finished(let outcome) = job.state else { Issue.record("\(job.state)"); return }
        #expect(outcome.newProvider == nil && app.settings.provider == .builtIn)
        #expect(outcome.report.skipped.contains { $0.item == "Settings" })
    }

    @Test func importBringsTheKeyIntoTheOpenEditor() async throws {
        let web = try makeWebLibrary(settings: #"{"llmProvider":"gemini","geminiApiKey":"AIza-web"}"#)
        defer { try? FileManager.default.removeItem(at: web) }
        let app = await makeApp()
        app.settingsEditor.loadKey()
        let job = WebLibraryImport()
        await job.start(web, into: app)
        guard case .finished(let outcome) = job.state else { Issue.record("\(job.state)"); return }
        #expect(outcome.newProvider == .gemini && outcome.report.importedGeminiKey)
        #expect(await eventually { app.settingsEditor[.geminiKey] == "AIza-web" })
    }

    @Test func aFolderWithoutWebDataIsExplained() async throws {
        let empty = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: empty) }
        let app = await makeApp()
        let job = WebLibraryImport()
        await job.start(empty, into: app)
        guard case .failed(let message) = job.state else { Issue.record("\(job.state)"); return }
        #expect(message.contains("no ScholarLens web library"))
    }
}
