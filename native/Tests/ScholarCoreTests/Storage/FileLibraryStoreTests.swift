import Foundation
import Testing
@testable import ScholarCore

@Suite struct FileLibraryStoreTests {
    let folder: TemporaryFolder
    let store: FileLibraryStore

    init() throws {
        folder = try TemporaryFolder()
        store = FileLibraryStore(root: folder.url)
    }

    /// Loads from disk through a new store, as a relaunch would.
    private func reload() async throws -> LibrarySnapshot { try await FileLibraryStore(root: folder.url).load() }

    private let date = Date(timeIntervalSince1970: 1_700_000_000.123)

    @Test func everythingSurvivesARelaunch() async throws {
        let project = Project(name: "Thesis — Λ", createdAt: date, folderPath: "/tmp/x")
        let document = Document(name: "a/b: “paper”.pdf", kind: .pdf, projectID: project.id, addedAt: date, sourceName: "paper.pdf")
        let article = Document(name: "Article", kind: .web, addedAt: date.addingTimeInterval(1), article: ArticleInfo(url: "https://example.com", byline: "B", siteName: "S", excerpt: "E"))
        let messages = [
            ChatMessage(role: .user, content: "Why?\n🧪", createdAt: date),
            ChatMessage(role: .assistant, content: "Because.", isHidden: true, createdAt: date),
        ]
        let annotations = [
            Annotation(kind: .highlight, page: 2, text: "t", rects: [PercentRect(x: 1.1, y: 2.2, width: 3.3, height: 4.4)], color: .pink, createdAt: date),
            Annotation(kind: .comment, page: 3, note: "n", createdAt: date),
            Annotation(kind: .assistant(.crossReference), page: 4, prompt: "p", messages: messages, createdAt: date),
            Annotation(kind: .textBox, page: 5, frame: PercentRect(x: 5, y: 6, width: 7, height: 8), createdAt: date),
        ]
        let session = TutorSession(phase: .evaluating, scope: "Pages 1-3", scopeOutline: "o", depth: .mastery, learningGoal: "g", baselineKnowledge: "b", chunks: ["1", "2"], currentChunk: 1, evaluationState: "e", messages: messages, startedAt: date)
        var settings = AppSettings()
        settings.provider = .gemini
        settings.tunnel.port = 2222

        try await store.save(project)
        try await store.save(document, data: Data("%PDF".utf8))
        try await store.save(article, data: Data("<p>".utf8))
        try await store.save(annotations, for: document.id)
        try await store.save(messages, for: .document(document.id))
        try await store.save(messages, for: .project(project.id))
        try await store.save(session, for: document.id)
        try await store.save(readingPositions: [document.id: 7])
        try await store.save(settings)

        let saved = try await reload()
        #expect(saved.projects == [project])
        #expect(saved.documents == [document, article])
        #expect(saved.annotations == [document.id: annotations])
        #expect(saved.chats == [.document(document.id): messages, .project(project.id): messages])
        #expect(saved.tutorSessions == [document.id: session])
        #expect(saved.readingPositions == [document.id: 7])
        #expect(saved.settings == settings)
        #expect(saved.damagedRecords.isEmpty)
        #expect(try Data(contentsOf: store.fileURL(for: document)) == Data("%PDF".utf8))
        #expect(store.fileURL(for: document).pathExtension == "pdf")
        #expect(store.fileURL(for: article).pathExtension == "html")
    }

    @Test func projectsFromBeforeDismissedFilesStillLoad() async throws {
        let old = try JSONDecoder().decode(Project.self, from: Data(#"{"id":"p","name":"Thesis","createdAt":700000000,"folderPath":"/tmp/x"}"#.utf8))
        #expect(old.folderPath == "/tmp/x" && old.dismissedFiles == nil)
        try await store.save(old)
        try folder.write(#"{"createdAt":700000000,"folderPath":"/tmp/x","id":"p","name":"Thesis"}"#, to: "projects/\(FileLibraryStore.filename(for: "p")).json")
        let loaded = try await reload()
        #expect(loaded.projects == [old] && loaded.damagedRecords.isEmpty)

        var project = old
        project.dismissedFiles = [DismissedFile(name: "a.pdf", modifiedAt: date, byteCount: 3), DismissedFile(name: "b.pdf", modifiedAt: date)]
        try await store.save(project)
        #expect(try await reload().projects == [project])
    }

    @Test func anEmptyFolderIsAnEmptyLibrary() async throws {
        let saved = try await FileLibraryStore(root: folder.url.appending(path: "not/yet/there")).load()
        #expect(saved.projects.isEmpty && saved.documents.isEmpty)
        #expect(saved.settings == AppSettings())
    }

    @Test func savingMetadataKeepsTheFile() async throws {
        var document = Document(name: "a.txt", kind: .text)
        try await store.save(document, data: Data("hello".utf8))
        document.name = "b.txt"
        try await store.save(document, data: nil)
        #expect(try await reload().documents.map(\.name) == ["b.txt"])
        #expect(try String(contentsOf: store.fileURL(for: document), encoding: .utf8) == "hello")
    }

    @Test func changingTheKindMovesTheFile() async throws {
        var document = Document(name: "a", kind: .text)
        try await store.save(document, data: Data("hello".utf8))
        document.kind = .markdown
        try await store.save(document, data: nil)
        #expect(try String(contentsOf: store.fileURL(for: document), encoding: .utf8) == "hello")
        #expect(folder.files().filter { $0.hasPrefix("files/") }.count == 1)
    }

    @Test func deletingRemovesEveryTrace() async throws {
        let project = Project(name: "P")
        let document = Document(name: "a.pdf", kind: .pdf)
        let kept = Document(name: "b.pdf", kind: .pdf)
        let message = [ChatMessage(role: .user, content: "?")]
        try await store.save(project)
        try await store.save(message, for: .project(project.id))
        for item in [document, kept] {
            try await store.save(item, data: Data())
            try await store.save([Annotation(kind: .highlight, page: 1)], for: item.id)
            try await store.save(message, for: .document(item.id))
            try await store.save(TutorSession(scope: "s", depth: .recall, chunks: []), for: item.id)
        }
        try await store.save(readingPositions: [document.id: 2, kept.id: 3])

        try await store.deleteProject(project.id)
        try await store.deleteDocument(document.id)
        try await store.deleteDocument("never-existed")

        let saved = try await reload()
        #expect(saved.projects.isEmpty)
        #expect(saved.documents == [kept])
        #expect(Set(saved.annotations.keys) == [kept.id] && Set(saved.tutorSessions.keys) == [kept.id])
        #expect(Set(saved.chats.keys) == [.document(kept.id)])
        #expect(saved.readingPositions == [kept.id: 3])
        #expect(!folder.files().contains { $0.contains(FileLibraryStore.filename(for: document.id)) })
    }

    @Test func emptyValuesAreRemoved() async throws {
        try await store.save([Annotation(kind: .highlight, page: 1)], for: "d")
        try await store.save([], for: "d")
        try await store.save([ChatMessage(role: .user, content: "?")], for: .document("d"))
        try await store.save([ChatMessage](), for: .document("d"))
        try await store.save(TutorSession(scope: "", depth: .recall, chunks: []), for: "d")
        try await store.save(nil, for: "d")
        #expect(folder.files() == ["library.json"])
    }

    // MARK: Damage

    @Test func aDamagedRecordIsSetAsideAndTheRestLoads() async throws {
        let good = Document(id: "doc-good", name: "good.pdf", kind: .pdf)
        try await store.save(good, data: Data())
        try await store.save([Annotation(kind: .highlight, page: 1)], for: "doc-good")
        try folder.write("{ \"id\": \"doc-bad\", \"na", to: "documents/doc-bad.json")
        try folder.write("", to: "projects/proj-empty.json")
        try folder.write("[]", to: "annotations/doc-bad.json")
        try folder.write("nonsense", to: "reading-positions.json")

        let first = try await reload()
        #expect(first.documents == [good])
        #expect(first.annotations.count == 1)
        #expect(first.damagedRecords.count == 4)
        let damaged = folder.files().filter { $0.hasPrefix("damaged/") }
        #expect(damaged.count == 4)
        let bad = try #require(damaged.first { $0.contains("documents-doc-bad") })
        #expect(try String(contentsOf: folder.url.appending(path: bad), encoding: .utf8) == "{ \"id\": \"doc-bad\", \"na")

        // The damage is reported once, and the copy survives new records under the same id.
        try await store.save(Document(id: "doc-bad", name: "new.pdf", kind: .pdf), data: Data())
        let second = try await reload()
        #expect(second.damagedRecords.isEmpty)
        #expect(second.documents.count == 2)
        #expect(folder.files().contains(bad))
    }

    @Test func aStrayCopyOfARecordDoesNotDuplicateIt() async throws {
        let document = Document(id: "doc-1", name: "a.pdf", kind: .pdf)
        try await store.save(document, data: Data())
        try FileManager.default.copyItem(at: folder.url.appending(path: "documents/doc-1.json"), to: folder.url.appending(path: "documents/doc-1 2.json"))
        #expect(try await reload().documents == [document])
    }

    @Test func anUnreadableRecordFailsTheLoadInsteadOfLookingEmpty() async throws {
        try await store.save([Annotation(kind: .highlight, page: 1)], for: "d")
        let path = folder.url.appending(path: "annotations/d.json").path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        await #expect(throws: (any Error).self) { try await reload() }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        #expect(try await reload().annotations["d"]?.count == 1)
    }

    @Test func aLibraryFromANewerVersionIsLeftAlone() async throws {
        try folder.write("{\"schemaVersion\":99}", to: "library.json")
        try folder.write("from the future", to: "documents/x.json")
        await #expect(throws: LibraryStoreError.newerSchema(99)) { try await store.load() }
        await #expect(throws: LibraryStoreError.newerSchema(99)) { try await store.save(Project(name: "P")) }
        await #expect(throws: LibraryStoreError.newerSchema(99)) { try await store.save(Document(name: "a", kind: .pdf), data: Data()) }
        await #expect(throws: LibraryStoreError.newerSchema(99)) { try await store.deleteDocument("x") }
        #expect(folder.files() == ["documents/x.json", "library.json"])
    }

    // MARK: Older records

    @Test func missingFieldsGetDefaults() async throws {
        try folder.write(#"{"id":"p","name":"P"}"#, to: "projects/p.json")
        try folder.write(#"{"id":"d","kind":"pptx","futureField":{"a":1}}"#, to: "documents/d.json")
        try folder.write(#"{"owner":"d","value":[{"id":"m1","kind":{"assistant":{"_0":"define"}},"rects":[{"x":1,"y":2,"width":3,"height":4}],"messages":[{"id":"c","role":"assistant","content":"hi"}]},{"id":"m2","kind":{"textBox":{}},"color":null}]}"#, to: "annotations/d.json")
        try folder.write(#"{"owner":{"document":{"_0":"d"}},"value":[{"id":"1","role":"user","content":"q"}]}"#, to: "chats/document-d.json")
        try folder.write(#"{"owner":"d","value":{"scope":"Pages 1-2"}}"#, to: "tutor/d.json")
        try folder.write(#"{"provider":"gemini","tunnel":{"host":"h"}}"#, to: "settings.json")

        let saved = try await reload()
        #expect(saved.damagedRecords.isEmpty)
        #expect(saved.projects.map(\.name) == ["P"])
        #expect(saved.documents.map(\.kind) == [.pptx])
        let annotations = try #require(saved.annotations["d"])
        #expect(annotations.map(\.kind) == [.assistant(.define), .textBox])
        #expect(annotations.map(\.color) == [.yellow, .yellow])
        #expect(annotations[0].messages.map(\.isHidden) == [false])
        #expect(annotations[1].rects.isEmpty && annotations[1].messages.isEmpty)
        #expect(saved.chats[.document("d")]?.map(\.content) == ["q"])
        #expect(saved.tutorSessions["d"]?.chunks == [] && saved.tutorSessions["d"]?.scope == "Pages 1-2")
        #expect(saved.settings.provider == .gemini && saved.settings.tunnel.host == "h" && saved.settings.tunnel.port == 22)
    }

    @Test func aRecordWithoutItsIdentityIsDamagedNotInvented() async throws {
        try folder.write(#"{"name":"P"}"#, to: "projects/p.json")
        try folder.write(#"{"id":"d","name":"x"}"#, to: "documents/d.json")
        let saved = try await reload()
        #expect(saved.projects.isEmpty && saved.documents.isEmpty)
        #expect(saved.damagedRecords.count == 2)
    }

    @Test func oneBadSettingKeepsTheOthers() async throws {
        try folder.write(#"{"provider":"telepathy","endpoint":"http://host/v1","tunnel":{"port":"x"}}"#, to: "settings.json")
        var expected = AppSettings()
        expected.endpoint = "http://host/v1"
        let first = try await reload()
        #expect(first.settings == expected && first.damagedRecords.count == 1)
        let second = try await reload()
        #expect(second.settings == expected && second.damagedRecords.isEmpty)
    }

    // MARK: Ids

    @Test(arguments: ["../../escape", "/etc/passwd", "..", ".", "", "a/b", "a\0b", "~", "Doc", "é", String(repeating: "x", count: 5000)])
    func hostileIdsStayInsideTheLibrary(id: String) async throws {
        let inner = FileLibraryStore(root: folder.url.appending(path: "library"))
        let document = Document(id: id, name: "n", kind: .pdf)
        try await inner.save(document, data: Data("x".utf8))
        try await inner.save([Annotation(id: id, kind: .highlight, page: 1)], for: id)
        try await inner.save([ChatMessage(role: .user, content: "?")], for: .project(id))
        #expect(folder.files().allSatisfy { $0.hasPrefix("library/") && $0.split(separator: "/").count <= 3 })
        let saved = try await FileLibraryStore(root: folder.url.appending(path: "library")).load()
        #expect(saved.documents.map(\.id) == [id])
        #expect(saved.annotations[id]?.count == 1 && saved.chats[.project(id)]?.count == 1)
        try await inner.deleteDocument(id)
        try await inner.deleteProject(id)
        #expect(folder.files() == ["library/library.json"])
    }

    @Test func idsThatDifferOnlyInCaseDoNotCollide() async throws {
        for id in ["abc", "ABC", "Abc", "a_bc", "a.bc"] { try await store.save(Project(id: id, name: id)) }
        #expect(try await reload().projects.count == 5)
    }

    // MARK: Concurrency

    @Test func concurrentSavesAllLand() async throws {
        let store = store
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<60 {
                group.addTask {
                    let document = Document(id: "doc-\(index)", name: "\(index)", kind: .text)
                    try await store.save(document, data: Data("\(index)".utf8))
                    try await store.save([ChatMessage(role: .user, content: "\(index)")], for: .document(document.id))
                    try await store.save([Annotation(kind: .comment, page: index + 1)], for: "shared")
                }
            }
            try await group.waitForAll()
        }
        let saved = try await reload()
        #expect(saved.documents.count == 60 && saved.chats.count == 60)
        #expect(saved.annotations["shared"]?.count == 1)
        #expect(saved.damagedRecords.isEmpty)
        for document in saved.documents {
            #expect(try String(contentsOf: store.fileURL(for: document), encoding: .utf8) == document.name)
        }
    }

    @Test func theEnvironmentChoosesTheRoot() {
        #expect(FileLibraryStore.defaultRoot(environment: ["SCHOLARLENS_HOME": "/tmp/lib"]).path(percentEncoded: false).hasPrefix("/tmp/lib"))
        #expect(FileLibraryStore.defaultRoot(environment: [:]) == FileLibraryStore.defaultRoot(environment: ["SCHOLARLENS_HOME": ""]))
        #expect(FileLibraryStore.defaultRoot(environment: [:]).path().hasSuffix("Application%20Support/ScholarLens/"))
        #expect(KeychainSecretStore.defaultService(environment: ["SCHOLARLENS_HOME": "/x"]) != KeychainSecretStore.defaultService(environment: [:]))
    }

    /// Uses the login keychain, so it runs only when asked for: SCHOLARLENS_KEYCHAIN_TESTS=1.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SCHOLARLENS_KEYCHAIN_TESTS"] != nil))
    func theKeychainKeepsAndForgetsTheKey() throws {
        let service = "ScholarLensTests-" + UUID().uuidString
        let secrets = KeychainSecretStore(service: service)
        defer { try? secrets.setGeminiKey(nil) }
        #expect(secrets.geminiKey() == nil)
        try secrets.setGeminiKey("  first ")
        #expect(secrets.geminiKey() == "first")
        try secrets.setGeminiKey("second")
        #expect(KeychainSecretStore(service: service).geminiKey() == "second")
        try secrets.setGeminiKey(" ")
        #expect(KeychainSecretStore(service: service).geminiKey() == nil)
        try secrets.setGeminiKey(nil)
        #expect(try secrets.mergeGeminiKey("web") == .added(1))
        #expect(try secrets.mergeGeminiKey("web") == .unchanged)
        #expect(try secrets.mergeGeminiKey("other") == .conflict)
        #expect(KeychainSecretStore(service: service).geminiKey() == "web")
    }
}
