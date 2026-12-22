import Foundation
import Synchronization
import Testing
@testable import ScholarCore

private final class ImporterSecrets: SecretStore {
    private let key: Mutex<String?>
    init(_ key: String? = nil) { self.key = Mutex(key) }
    func geminiKey() -> String? { key.withLock { $0 } }
    func setGeminiKey(_ new: String?) throws { key.withLock { $0 = new } }
}

/// Shaped like the files the web app's sync plugin writes.
private let documentsJSON = #"""
{
  "doc-1700000000001-pdf": {"id":"doc-1700000000001-pdf","name":"paper.pdf","type":"pdf","projectId":"proj-1690000000000-abc","uploadedAt":1700000000001},
  "doc-1700000000002-web": {"id":"doc-1700000000002-web","name":"An article","type":"web","projectId":null,"uploadedAt":1700000000002,
    "meta":{"url":"https://example.com/a","byline":"Ann","siteName":"Example","excerpt":null,"textContent":"Body"}},
  "old_pdf": {"id":"old_pdf","name":"scan","projectId":"proj-deleted","uploadedAt":1600000000000},
  "doc-md": {"name":"readme.md","type":"unknown"},
  "doc-sniffed": {"name":"no extension","type":"unknown"},
  "doc-zip": {"name":"archive.zip","type":"unknown"},
  "doc-noblob": {"name":"lost.pdf","type":"pdf"},
  "doc-broken": 5,
  "../../state": {"name":"evil.pdf","type":"pdf"}
}
"""#

private let stateJSON = #"""
{
  "projects": {"proj-1690000000000-abc":{"id":"proj-1690000000000-abc","name":"Thesis","createdAt":1690000000000,"isDirectory":true,"dirPath":null,"updatedAt":1690000000009}},
  "chats": {
    "project-proj-1690000000000-abc": [{"id":1700000000100,"role":"user","content":"Compare"},{"id":1700000000100,"role":"assistant","content":"Done"}],
    "doc-1700000000001-pdf": [{"id":1700000000200,"role":"user","content":"Summarise"},{"id":3,"role":"tool","content":"x"},{"id":4,"role":"assistant"}],
    "project-proj-deleted": [{"id":1,"role":"user","content":"gone"}]
  },
  "marginalia": {
    "doc-1700000000001-pdf": [
      {"id":"margin-1700000001000-flat","messages":[],"createdAt":1700000001000,
       "selection":{"text":"flat","context":"c","page":3,"totalPages":9,"action":"highlight","type":"highlight","color":"green","rects":[{"left":10,"top":20,"width":30,"height":2}]},
       "text":"flat","context":"c","page":3,"totalPages":9,"action":"highlight","type":"highlight","color":"green","rects":[{"left":10,"top":20,"width":30,"height":2}]},
      {"id":"margin-1700000002000-nested","messages":[{"id":1700000002001,"role":"user","content":"Define it"},{"id":1700000002002,"role":"assistant","content":"It is"}],"createdAt":1700000002000,
       "selection":{"text":"nested","page":4,"action":"explain","type":"ai","customPrompt":"why","rects":[{"left":0,"top":0,"width":0,"height":0}]}},
      {"id":"margin-1700000003000-comment","messages":[],"createdAt":1700000003000,"note":"edited","type":"comment","color":"yellow",
       "selection":{"text":"c","page":5,"action":"comment","type":"comment","note":"edited","color":"yellow","rects":[]}},
      {"type":"textbox","page":6,"position":{"x":12.5,"y":99},"note":"box","color":"yellow","id":"margin-1700000004000-box","messages":[]},
      {"id":"margin-1600000000000-legacy","messages":[],"text":"legacy","page":2,"action":"cross-reference"},
      {"id":"margin-1600000000000-legacy","messages":[],"text":"same id","page":"2","color":"chartreuse","type":"highlight"},
      {"id":"margin-empty"}, null
    ],
    "doc-noblob": [{"id":"m","text":"x","type":"highlight","page":1}],
    "doc-md": []
  },
  "tutorSessions": {
    "doc-1700000000001-pdf": {"isActive":false,"completed":true,"scope":"Pages 1-4","depth":"Mastery","learningGoal":"g","sessionPhase":"COMPLETED","baselineKnowledge":"b",
      "messages":[{"id":1700000005000,"role":"user","content":"[Session started]","hidden":true},{"id":1700000005001,"role":"assistant","content":"Q1","raw":"<x>Q1"}],
      "chunks":["one","two"],"currentChunkIndex":2,"evaluationState":"s","startedAt":1700000005000},
    "old_pdf": {"isActive":true,"scope":"Pages 1-2","depth":"Recall","messages":[{"id":1,"role":"assistant","content":"Hi"}]},
    "doc-md": {"isActive":false,"completed":false,"scope":"","depth":"","learningGoal":"","sessionPhase":"DIAGNOSTIC","baselineKnowledge":"","messages":[],"chunks":[],"currentChunkIndex":0,"evaluationState":"","startedAt":1700000005000}
  },
  "readingPositions": {"doc-1700000000001-pdf": 12, "old_pdf": 0, "doc-gone": 4},
  "settings": {"llmProvider":"local","llmEndpoint":"http://10.0.0.2:8000/v1","llmModel":"qwen","geminiApiKey":" test-key ","geminiModel":"gemini-x","spoilerMode":false,
    "theme":"dark","sshEnabled":true,"sshHost":"box","sshUser":"me","sshPort":2200,"sshKeyPath":"~/.ssh/k","sshRemotePort":0,"sshLocalPort":9000}
}
"""#

private let pdfID = "doc-1700000000001-pdf"
private let projectID = "proj-1690000000000-abc"

@Suite struct WebLibraryImporterTests {
    let folder: TemporaryFolder
    let store: FileLibraryStore
    private let secrets = ImporterSecrets()

    init() throws {
        folder = try TemporaryFolder()
        store = FileLibraryStore(root: folder.url.appending(path: "native"))
        try folder.write(documentsJSON, to: "web/.scholarlens-data/documents.json")
        try folder.write(stateJSON, to: "web/.scholarlens-data/state.json")
        for (id, text) in [pdfID: "%PDF-1.7 a", "doc-1700000000002-web": "<p>Body</p>", "old_pdf": "%PDF-1.4 b", "doc-md": "# Hi", "doc-sniffed": "%PDF-1.4 c", "doc-zip": "PK"] {
            try folder.write(text, to: "web/.scholarlens-data/blobs/\(id).bin")
        }
    }

    private var web: URL { folder.url.appending(path: "web/.scholarlens-data") }
    private func run() async throws -> WebImportReport { try await WebLibraryImporter(store: store, secrets: secrets).importLibrary(from: web) }

    @Test func importsDocumentsAndProjects() async throws {
        let report = try await run()
        let saved = try await store.load()
        #expect(report.projects == 1 && report.documents == 5)
        #expect(saved.projects == [Project(id: projectID, name: "Thesis", createdAt: Date(timeIntervalSince1970: 1_690_000_000))])

        let documents = Dictionary(uniqueKeysWithValues: saved.documents.map { ($0.id, $0) })
        let pdf = try #require(documents[pdfID])
        #expect(pdf.kind == .pdf && pdf.projectID == projectID)
        #expect(abs(pdf.addedAt.timeIntervalSince1970 - 1_700_000_000.001) < 0.0001)
        #expect(try String(contentsOf: store.fileURL(for: pdf), encoding: .utf8) == "%PDF-1.7 a")
        #expect(documents["doc-1700000000002-web"]?.article == ArticleInfo(url: "https://example.com/a", byline: "Ann", siteName: "Example"))
        #expect(documents["old_pdf"]?.kind == .pdf && documents["old_pdf"]?.projectID == nil)
        #expect(documents["doc-md"]?.kind == .markdown)
        #expect(documents["doc-sniffed"]?.kind == .pdf)
    }

    @Test func convertsEveryAnnotationShape() async throws {
        let report = try await run()
        let list = try #require(try await store.load().annotations[pdfID])
        #expect(report.annotations == 6)
        #expect(list.map(\.kind) == [.highlight, .assistant(.explain), .comment, .textBox, .assistant(.crossReference), .highlight])
        #expect(list.map(\.page) == [3, 4, 5, 6, 2, 2])
        #expect(list.map(\.text) == ["flat", "nested", "c", "", "legacy", "same id"])
        #expect(list[0].color == .green && list[0].rects == [PercentRect(x: 10, y: 20, width: 30, height: 2)])
        #expect(list[0].createdAt == Date(timeIntervalSince1970: 1_700_000_001))
        #expect(list[1].prompt == "why" && list[1].rects.isEmpty)
        #expect(list[1].messages.map(\.role) == [.user, .assistant])
        #expect(list[2].note == "edited")
        #expect(list[3].note == "box" && list[3].frame?.x == 12.5 && list[3].frame?.y == 95)
        #expect(list[3].createdAt == Date(timeIntervalSince1970: 1_700_000_004))
        #expect(Set(list.map(\.id)).count == 6)
    }

    @Test func convertsConversationsPositionsAndSettings() async throws {
        let report = try await run()
        let saved = try await store.load()
        let projectChat = try #require(saved.chats[.project(projectID)])
        #expect(projectChat.map(\.content) == ["Compare", "Done"])
        #expect(Set(projectChat.map(\.id)).count == 2)
        #expect(projectChat[0].createdAt == Date(timeIntervalSince1970: 1_700_000_000.1))
        #expect(saved.chats[.document(pdfID)]?.map(\.content) == ["Summarise"])
        #expect(saved.chats.count == 2)

        let finished = try #require(saved.tutorSessions[pdfID])
        #expect(finished.phase == .completed && !finished.isActive && finished.depth == .mastery && finished.currentChunk == 2)
        #expect(finished.messages.map(\.isHidden) == [true, false])
        #expect(finished.messages.map(\.raw) == [nil, "<x>Q1"])
        let legacy = try #require(saved.tutorSessions["old_pdf"])
        #expect(legacy.phase == .evaluating && legacy.isActive && legacy.chunks.isEmpty && legacy.currentChunk == 0)
        #expect(saved.tutorSessions.count == 2)
        #expect(saved.readingPositions == [pdfID: 12])

        var expected = AppSettings()
        expected.provider = .endpoint
        expected.endpoint = "http://10.0.0.2:8000/v1"
        expected.endpointModel = "qwen"
        expected.geminiModel = "gemini-x"
        expected.spoilerGuardInProjectChat = false
        expected.appearance = .dark
        expected.tunnel.isEnabled = true
        expected.tunnel.host = "box"
        expected.tunnel.user = "me"
        expected.tunnel.port = 2200
        expected.tunnel.keyPath = "~/.ssh/k"
        expected.tunnel.localPort = 9000
        #expect(saved.settings == expected && report.importedSettings)
    }

    @Test func theGeminiKeyGoesToTheSecretStoreAndNowhereElse() async throws {
        let report = try await run()
        #expect(secrets.geminiKey() == "test-key" && report.importedGeminiKey)
        for file in folder.files() where file.hasPrefix("native/") {
            let data = try Data(contentsOf: folder.url.appending(path: file))
            #expect(data.range(of: Data("test-key".utf8)) == nil, "\(file)")
        }
    }

    @Test func reportsWhatWasSkipped() async throws {
        let items = try await run().skipped.map(\.item)
        #expect(items.sorted() == [
            "1 annotation", "A chat with 1 message", "An annotation in “paper.pdf”", "An annotation in “paper.pdf”",
            "Document “Untitled”", "Document “archive.zip”", "Document “evil.pdf”", "Document “lost.pdf”",
        ].sorted())
    }

    @Test func importingAgainChangesNothing() async throws {
        _ = try await run()
        let first = try await store.load()
        let report = try await run()
        let second = try await store.load()
        #expect(report.projects + report.documents + report.annotations + report.chats + report.tutorSessions == 0)
        #expect(!report.importedSettings && !report.importedGeminiKey)
        #expect(second.documents == first.documents && second.projects == first.projects)
        #expect(second.annotations == first.annotations && second.chats == first.chats)
        #expect(second.tutorSessions == first.tutorSessions && second.settings == first.settings)
    }

    @Test func importingAgainKeepsNativeChangesAndAddsNewWebOnes() async throws {
        _ = try await run()
        var annotations = try #require(try await store.load().annotations[pdfID])
        annotations[0].note = "native edit"
        try await store.save(annotations, for: pdfID)
        try await store.save(readingPositions: [pdfID: 40])
        let native = [ChatMessage(role: .user, content: "native")]
        try await store.save(native, for: .project(projectID))
        var settings = try await store.load().settings
        settings.endpointModel = "other"
        try await store.save(settings)
        try secrets.setGeminiKey("native-key")

        var state = stateJSON.replacingOccurrences(of: #"{"id":"margin-empty"}, null"#, with: #"{"id":"margin-new","type":"highlight","text":"new","page":1}"#)
        state = state.replacingOccurrences(of: #"{"id":3,"role":"tool","content":"x"}"#, with: #"{"id":3,"role":"assistant","content":"more"}"#)
        try folder.write(state, to: "web/.scholarlens-data/state.json")

        let report = try await run()
        let saved = try await store.load()
        #expect(report.annotations == 1 && report.chats == 1)
        #expect(saved.annotations[pdfID]?.first?.note == "native edit" && saved.annotations[pdfID]?.last?.text == "new")
        #expect(saved.chats[.project(projectID)] == native)
        #expect(saved.chats[.document(pdfID)]?.map(\.content) == ["Summarise", "more"])
        #expect(saved.readingPositions[pdfID] == 40)
        #expect(saved.settings.endpointModel == "other" && secrets.geminiKey() == "native-key")
        #expect(Set(["Settings", "Gemini key", "A chat with 2 messages"]).isSubset(of: report.skipped.map(\.item)))
    }

    @Test func acceptsTheFolderThatContainsTheData() async throws {
        let library = try WebLibrary(folder: folder.url.appending(path: "web"))
        #expect(library.contents.documents.count == 5)
    }

    @Test func rejectsOtherFoldersAndDamagedFiles() async throws {
        try folder.write("x", to: "photos/a.txt")
        #expect(throws: WebLibraryError.notALibrary("photos")) { try WebLibrary(folder: folder.url.appending(path: "photos")) }

        try folder.write("{", to: "web/.scholarlens-data/state.json")
        let partial = try WebLibrary(folder: web)
        #expect(partial.contents.documents.count == 5 && !partial.hasSettings)
        #expect(partial.skipped.contains { $0.reason.contains("state.json") })

        try folder.write("{", to: "web/.scholarlens-data/documents.json")
        #expect(throws: WebLibraryError.damaged("documents.json")) { try WebLibrary(folder: web) }
    }

    @Test func doesNotFollowALinkOutOfTheBlobsFolder() async throws {
        let secret = try folder.write("private", to: "outside.txt")
        let blob = web.appending(path: "blobs/doc-md.bin")
        try FileManager.default.removeItem(at: blob)
        try FileManager.default.createSymbolicLink(at: blob, withDestinationURL: secret)
        let library = try WebLibrary(folder: web)
        #expect(library.files["doc-md"] == nil)
    }

    @Test func extremeNumbersDoNotCrash() async throws {
        try folder.write(#"{"doc-md":{"name":"a.md","type":"markdown","uploadedAt":1e300}}"#, to: "web/.scholarlens-data/documents.json")
        try folder.write(#"{"readingPositions":{"doc-md":1e300},"marginalia":{"doc-md":[{"text":"t","page":-1e300,"createdAt":-5,"rects":[{"left":"a"}]}]},"chats":[],"tutorSessions":{"doc-md":{"scope":"s","currentChunkIndex":1e200}},"settings":{"sshPort":1e99}}"#, to: "web/.scholarlens-data/state.json")
        let library = try WebLibrary(folder: web)
        #expect(library.contents.annotations["doc-md"]?.map(\.page) == [1])
        #expect(library.contents.readingPositions.isEmpty)
        #expect(library.contents.settings.tunnel.port == 22)
    }

    // MARK: Changes made while importing

    /// Writes straight to the store before each record, as another part of the app could.
    @Test func eachRecordIsMergedWithTheStoreAsItIsThen() async throws {
        _ = try await run()
        try folder.write(stateJSON.replacingOccurrences(of: #"{"id":"margin-empty"}, null"#, with: #"{"id":"margin-new","type":"highlight","text":"new","page":1}"#), to: "web/.scholarlens-data/state.json")
        let store = store, secrets = secrets
        let mine = Annotation(id: "mine", kind: .comment, page: 1)
        let report = try await WebLibraryImporter(secrets: secrets) { record in
            if case .annotations = record {
                try await store.save(store.load().annotations[pdfID]! + [mine], for: pdfID)
            }
            return try await store.merge(record)
        }.importLibrary(from: web)
        let ids = try #require(try await store.load().annotations[pdfID]).map(\.id)
        #expect(report.annotations == 1)
        #expect(ids.suffix(2) == ["mine", "margin-new"] && ids.count == 8)
    }

    @Test func simultaneousMergesAllLand() async throws {
        let store = store
        try await store.save(Document(id: "d", name: "d", kind: .text), data: Data())
        try await store.save(Project(id: "p", name: "p"))
        try await withThrowingTaskGroup(of: MergeResult.self) { group in
            for index in 0..<100 {
                group.addTask { try await store.merge(.annotations([Annotation(id: "\(index)", kind: .comment, page: 1)], documentID: "d")) }
                group.addTask { try await store.merge(.tutorSession(TutorSession(scope: "\(index)", depth: .recall, chunks: []), documentID: "d")) }
            }
            var added = 0
            for try await result in group where result == .added(1) { added += 1 }
            #expect(added == 101)
        }
        #expect(try await store.load().annotations["d"]?.count == 100)
    }

    @Test func aDamagedRecordIsSetAsideBeforeMergingIntoIt() async throws {
        try await store.save(Document(id: "d", name: "d", kind: .text), data: Data())
        try folder.write("{", to: "native/annotations/d.json")
        #expect(try await store.merge(.annotations([Annotation(id: "w", kind: .comment, page: 1)], documentID: "d")) == .added(1))
        #expect(try await store.load().annotations["d"]?.map(\.id) == ["w"])
        #expect(folder.files().contains { $0.hasPrefix("native/damaged/annotations-d-") })
    }
}
