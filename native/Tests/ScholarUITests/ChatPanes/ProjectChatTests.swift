import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Suite struct ProjectChats {
    @Test func eachScopeHasItsOwnDocumentsAndSavedChat() async throws {
        let f = await ChatFixture(), p = f.app.addProject(name: "P"), q = f.app.addProject(name: "Q")
        await f.add("p.md", ["Pea"], project: p)
        await f.add("q.md", ["Queue"], project: q)
        await f.add("loose.md", ["Loose"])
        for (index, id) in [p.id, q.id, nil].enumerated() {
            ProjectChat.of(id, in: f.app).ask("ask \(index)")
            _ = try await f.call(index)
        }
        let contexts = f.chat.calls.map(\.request.context)
        #expect(contexts[0].contains("--- p.md ---\nPea") && !contexts[0].contains("Queue") && !contexts[0].contains("Loose"))
        #expect(contexts[1].contains("Queue") && !contexts[1].contains("Pea"))
        #expect(["Pea", "Queue", "Loose"].allSatisfy(contexts[2].contains))
        // All three are answered at once, last first.
        for index in [2, 0, 1] { try await f.answer(index, "answer \(index)") }
        #expect(await f.eventually { f.app.chats.values.allSatisfy { $0.count == 2 } })
        await f.app.flush()
        let again = await ChatFixture(f.store)
        #expect(again.contents(.project(p.id)) == ["ask 0", "answer 0"] && again.contents(.project(q.id)) == ["ask 1", "answer 1"])
        #expect(again.contents(.wholeLibrary) == ["ask 2", "answer 2"])
        #expect(!f.extractor.usedMainThread)
    }

    @Test func theWholeLibraryChatSurvivesOnDisk() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try await FileLibraryStore(root: root).save([ChatMessage(role: .user, content: "?")], for: .wholeLibrary)
        let loaded = try await FileLibraryStore(root: root).load()
        #expect(loaded.chats[.wholeLibrary]?.count == 1 && loaded.damagedRecords.isEmpty)
    }

    /// BUG-25, with the lead's decision: started documents stop at the saved page, unopened ones are whole.
    @Test func spoilerGuardStopsAtTheLastReadPage() async throws {
        let f = await ChatFixture()
        let started = await f.add("started.md", ["s-one", "s-two", "s-three"]), open = await f.add("open.md", ["o-one", "o-two"])
        await f.add("unopened.md", ["u-one", "u-two"])
        f.app.setReadingPosition(2, for: started.id)
        await f.open(open)
        let chat = ProjectChat.of(nil, in: f.app)
        chat.ask("?")
        let guarded = try await f.call(0).request
        #expect(guarded.context.contains("Spoiler Guard") && guarded.guidance == .open)
        #expect(["s-one", "s-two", "o-one", "u-one", "u-two"].allSatisfy(guarded.context.contains))
        #expect(!guarded.context.contains("s-three") && !guarded.context.contains("o-two"))
        try await f.answer(0, "ok")
        #expect(await f.eventually { !chat.conversation.reply.isActive })
        f.app.updateSettings { $0.spoilerGuardInProjectChat = false }
        chat.ask("?")
        let whole = try await f.call(1).request.context
        #expect(whole.contains("s-three") && whole.contains("o-two") && !whole.contains("Spoiler Guard"))
    }

    @Test func manyPapersShareTheBudgetAndUnreadableOnesAreNamed() async throws {
        let f = await ChatFixture()
        for index in 0..<40 {
            await f.add("paper\(index).md", [String(repeating: "filler ", count: 700), "late zebra\(index) finding"])
        }
        await f.add("scan.pdf", [" "], kind: .pdf)
        await f.add("broken.pdf", nil, kind: .pdf)
        f.app.updateSettings { $0.spoilerGuardInProjectChat = false }
        let chat = ProjectChat.of(nil, in: f.app)
        chat.ask("Where is zebra31?")
        let context = try await f.call(0).request.context
        let missing = (0..<40).filter { !context.contains("--- paper\($0).md (truncated) ---") }
        #expect(missing.isEmpty)
        #expect(context.contains("[Source 1: paper31.md, Page 2]\nlate zebra31 finding"))
        // The budget, five excerpts, and labels.
        #expect(context.utf16.count < 29_000)
        #expect(chat.unreadable == ["scan.pdf", "broken.pdf"] && chat.reading == nil)
        #expect(ProjectChatContent.unreadable(["a", "b", "c", "d"]) == "Not used, because no text could be read: a, b and 2 more")
    }

    @Test func withNothingToReadTheModelIsNotAsked() async throws {
        let f = await ChatFixture(), empty = f.app.addProject(name: "Empty")
        await f.add("scan.pdf", [""], kind: .pdf)
        for id in [empty.id, nil] {
            let chat = ProjectChat.of(id, in: f.app)
            chat.ask("?")
            #expect(await f.eventually { chat.conversation.reply.hasFailed })
            #expect(f.app.chats[chat.key]?.count == 1)
        }
        #expect(f.chat.calls.isEmpty)
    }

    /// The real reader, with real files.
    @Test func realPDFsAreReadGuardedAndLinked() async throws {
        let store = InMemoryStore()
        let services = AppServices(store: store, secrets: store, extractor: DocumentExtractor(), importer: StubImporter(), chat: ScriptedChat(), engine: StubEngine(), tunnel: StubTunnel())
        let app = AppModel(services: services), chat = try #require(services.chat as? ScriptedChat)
        await app.load()
        let document = Document(name: "Paper.pdf", kind: .pdf)
        let file = try TestPDF.make(["Opening words", "Middle words", "Closing surprise"])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(try await app.addDocument(document, data: Data(contentsOf: file)))
        app.setReadingPosition(2, for: document.id)
        let project = ProjectChat.of(nil, in: app)
        project.ask("words?")
        for _ in 0..<600 where chat.calls.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        let context = try #require(chat.calls.first).request.context
        #expect(context.contains("Opening words") && context.contains("Middle words") && !context.contains("surprise"))
        await project.updateLinks()
        #expect(project.links.items.map(\.pageCount) == [3])
    }

    @Test func anAnswerLandsWhereItBeganAndDiesWithItsProject() async throws {
        let f = await ChatFixture(), p = f.app.addProject(name: "P"), q = f.app.addProject(name: "Q")
        let a = await f.add("a.md", ["A"], project: p), b = await f.add("b.md", ["B"], project: q)
        await f.open(a)
        ProjectChat.of(p.id, in: f.app).ask("in P")
        _ = try await f.call(0)
        await f.open(b)
        try await f.answer(0, "for P")
        #expect(await f.eventually { f.contents(.project(p.id)) == ["in P", "for P"] })
        #expect(f.contents(.project(q.id)).isEmpty)

        ProjectChat.of(q.id, in: f.app).ask("in Q")
        try await f.call(1).feed.yield(.text("half"))
        f.app.deleteProject(q.id)
        #expect(await f.eventually { f.chat.ended == 2 })
        #expect(f.app.chats[.project(q.id)] == nil)
    }
}


@MainActor @Suite struct DocumentLinks {
    private func links(_ text: String, _ items: [LinkedDocuments.Item]) -> [String] {
        var result: [String] = []
        func collect(_ string: NSAttributedString) {
            string.enumerateAttribute(.link, in: NSRange(location: 0, length: string.length)) { value, range, _ in
                guard let url = value as? URL, let page = LinkFinder.page(url) else { return }
                result.append("\(string.attributedSubstring(from: range).string)→\(LinkFinder.document(url) ?? "-"):\(page)")
            }
        }
        for segment in MarkdownDocument.parsed(text, pageCount: 0, documents: .init(items)).segments {
            switch segment.content {
            case .prose(let parts): parts.forEach(collect)
            case .table(let table): (table.header + table.rows.flatMap { $0 }).forEach(collect)
            default: break
            }
        }
        return result
    }

    private let items: [LinkedDocuments.Item] = [
        .init(id: "a", name: "Attention Is All You Need.pdf", pageCount: 15), .init(id: "b", name: "BERT.pdf", pageCount: 16),
        .init(id: "ü/#1", name: "BERT 2.pdf", pageCount: 3), .init(id: "n", name: "notes.md", pageCount: 1),
        .init(id: "k", name: "강의 노트.pdf", pageCount: 9),
    ]

    @Test func leadToTheDocumentNamedBesideThem() {
        #expect(links("[Source 1: BERT.pdf, Page 4]", items) == ["Page 4→b:4"])
        #expect(links("**Attention is all\nyou need** (p. 3) and BERT 2, page 2.", items) == ["p. 3→a:3", "page 2→ü/#1:2"])
        #expect(links("Page 5 of “BERT” agrees with page 6 of Attention Is All You Need.", items) == ["Page 5→b:5", "page 6→a:6"])
        #expect(links("On page 7, BERT is masked.", items) == ["page 7→b:7"])
        #expect(links("강의 노트에서는 p. 8 참고", items) == ["p. 8→k:8"])
        #expect(links("### BERT\n\n- masking (p. 4)\n- training (p. 5)\n\n### Attention Is All You Need\n\nHeads, p. 4.", items) == ["p. 4→b:4", "p. 5→b:5", "p. 4→a:4"])
        #expect(links("| Paper | Where |\n|---|---|\n| BERT | p. 2 |\n| Attention Is All You Need | p. 3 |", items) == ["p. 2→b:2", "p. 3→a:3"])
        #expect(links("| | BERT | Attention Is All You Need |\n|---|---|---|\n| Size | p. 2 | p. 3 |", items) == ["p. 2→b:2", "p. 3→a:3"])
        #expect(links("See page 4.", [items[1]]) == ["page 4→b:4"])
        #expect(links("BERT masks tokens (p. 4). On page 3, Attention Is All You Need describes heads.", items) == ["p. 4→b:4", "page 3→a:3"])
        #expect(links("BERT does this (p. 4). Others disagree (page 6, Attention Is All You Need).", items) == ["p. 4→b:4", "page 6→a:6"])
        #expect(links("BERT is on p. 4 and p. 5, unlike Attention Is All You Need.", items) == ["p. 4→b:4", "p. 5→b:5"])
    }

    @Test func areLeftOutWhenUnclearOrMissing() {
        #expect(links("See page 4.", items).isEmpty)
        #expect(links("My notes say page 1.", items).isEmpty, "an ordinary word is not a document")
        #expect(links("BERT 2, page 4 and BERT, page 17", items).isEmpty)
        #expect(links("### BERT\n\n### Conclusion\n\npage 4", items).isEmpty)
        let twins: [LinkedDocuments.Item] = [.init(id: "1", name: "Paper 1.pdf", pageCount: 5), .init(id: "2", name: "Paper 1.pdf", pageCount: 5)]
        #expect(links("Paper 1.pdf, page 2", twins).isEmpty)
    }

    /// This runs for each paragraph on each frame, on the main thread.
    @Test func costLittleInALargeLibrary() {
        let documents = LinkedDocuments((0..<1000).map { .init(id: "\($0)", name: "A study of subject \($0) and its methods.pdf", pageCount: 9) })
        let text = String(repeating: "The argument of a study of subject 512 and its methods is on page 3. ", count: 30)
        let time = ContinuousClock().measure { for _ in 0..<10 { #expect(documents.mentions(in: text).count == 30) } } / 10
        print("PERF 1000 names in \(text.count) characters: \(time)")
        #expect(time < .milliseconds(60))
    }

    @Test func areTheSameWhileStreaming() async {
        let source = "### BERT\n\n- masking (p. 4)\n- **Attention Is All You Need**, p. 5\n\nThen p. 6.\n\n| BERT | x |\n|---|---|\n| p. 2 | y |\n\nEnd p. 3"
        let documents = LinkedDocuments(items), stream = MarkdownStream(pageCount: 0, documents: documents)
        for end in source.indices { _ = stream.update(String(source[..<end]), isComplete: false) }
        let streamed = stream.update(source, isComplete: true), whole = MarkdownStream(pageCount: 0, documents: documents).update(source, isComplete: true)
        func prose(_ document: MarkdownDocument) -> [NSAttributedString] {
            document.segments.flatMap { if case .prose(let parts) = $0.content { parts } else { [NSAttributedString]() } }
        }
        let one = prose(streamed), other = prose(whole)
        #expect(one.count == other.count)
        for (a, b) in zip(one, other) { #expect(a.isEqual(to: b)) }
    }
}
