import Foundation
import Testing
@testable import ScholarCore

struct LibraryIndexTests {
    @Test func findsPagesInEveryDocument() async throws {
        let library = try SearchLibrary()
        try await library.add("paper", "Attention is all you need", "The Transformer uses self-attention", "References: Bahdanau")
        try await library.add("other", "Convolutional networks")
        await library.settle()

        #expect(try await library.find("transf") == ["paper:2"])
        #expect(try await library.find("BAHDANAU") == ["paper:3"])
        #expect(try await Set(library.find("attention")) == ["paper:1", "paper:2"])
        #expect(try await library.find("need attention") == ["paper:1"])
        #expect(try await library.find("\"need attention\"") == [])
        #expect(try await library.find("\"all you need\"") == ["paper:1"])
        #expect(try await library.find("\"convolution\"") == [])
        #expect(try await library.find("convolution") == ["other:1"])
        #expect(try await library.find("missing attention") == [])
        #expect(try await library.index.search("transf").hits.first?.snippet.marked == ["Transformer"])
    }

    /// With the app's own reader, which leaves references out of what the assistant gets.
    @Test func findsTextAfterTheReferencesOfAPDF() async throws {
        let folder = try TemporaryFolder()
        let store = FileLibraryStore(root: folder.url), index = LibraryIndex(root: folder.url), extractor = DocumentExtractor()
        var pages = (1...10).map { ["Body of page \($0)"] }
        pages[8] = ["Closing words", "References", "Bahdanau, D. Neural machine translation"]
        pages[9] = ["Appendix with proofs"]
        let paper = Document(id: "paper", name: "Paper.pdf", kind: .pdf), scan = Document(id: "scan", name: "Scan.pdf", kind: .pdf), broken = Document(id: "broken", name: "Broken.pdf", kind: .pdf)
        try await store.save(paper, data: Data(contentsOf: PDFMaker.write(pages, to: folder.url)))
        try await store.save(scan, data: Data(contentsOf: PDFMaker.write([[], []], to: folder.url)))
        try await store.save(broken, data: Data("not a PDF".utf8))
        index.follow([paper, scan, broken], in: store, using: extractor)
        await index.waitUntilIdle()

        #expect(try await index.search("bahdanau").hits.map(\.page) == [9])
        #expect(try await index.search("appendix proofs").hits.map(\.page) == [10])
        let unsearchable = try await index.search("body").unsearchable
        #expect(Set(unsearchable.map(\.documentID)) == ["scan", "broken"])
        #expect(unsearchable.first { $0.documentID == "scan" }?.reason == .noText)
        // Reading the library must not fill the reader's memory, and the assistant's text keeps its cut.
        #expect(await extractor.cached("paper") == nil)
        #expect(try await extractor.extract(paper, at: store.fileURL(for: paper)).text.pages.count == 9)
    }

    @Test func findsWordsInScriptsWithoutSpaces() async throws {
        let library = try SearchLibrary()
        try await library.add("ko", "이 논문은 인공신경망을 이용한 자연어 처리를 다룬다")
        try await library.add("ja", "深層学習による画像認識の研究")
        try await library.add("zh", "本文研究神经\n网络模型")
        // As a file name or an older PDF would hold it.
        try await library.add("decomposed", "딥러닝 café".decomposedStringWithCanonicalMapping)
        await library.settle()

        #expect(try await library.find("신경망") == ["ko:1"])
        #expect(try await library.find("처리 신겨") == ["ko:1"])
        #expect(try await library.find("신망") == [])
        #expect(try await library.find("画像認識") == ["ja:1"])
        #expect(try await library.find("がぞう") == [])
        #expect(try await library.find("神经网络") == ["zh:1"])
        #expect(try await Set(library.find("研究")) == ["ja:1", "zh:1"])
        #expect(try await library.find("러닝") == ["decomposed:1"])
        #expect(try await library.find("CAFE") == ["decomposed:1"])
    }

    @Test func noInputIsSyntax() async throws {
        let library = try SearchLibrary()
        try await library.add("a", "OR and not near text column rowid 100% c'est")
        await library.settle()
        let nasty = ["\"", "'", "a\"b", "OR", "AND", "NOT", "a OR", "NEAR(a b, 2)", "text:a", "{text} : a", "^a", "a*", "*", "+", "a + b", "(", "a)", "--", "; DROP TABLE documents; --",
                     "' OR 1=1", "\\", "%", "_", "\0", "a\0b", "\u{E000}", "\u{202E}abc", "👩‍👩‍👧‍👦", "ﷺ", "\u{301}", "﷽", String(repeating: "\"", count: 401), String(repeating: "가 ", count: 300), String(repeating: "(", count: 5000)]
        for text in nasty { _ = try await library.index.search(text) }
        var generator = SystemRandomNumberGenerator()
        let alphabet = Array("ab \"'()*^:+-{}[]\\;%,.~!가각ㄱ한字のéß\0\n\u{301}\u{200D}🙂\u{E000}")
        for _ in 0..<2000 {
            let text = String((0..<Int.random(in: 1...24, using: &generator)).map { _ in alphabet.randomElement(using: &generator) ?? " " })
            _ = try await library.index.search(text)
        }
        // A failing search makes the index start over, which would read the document again.
        await library.index.waitUntilIdle()
        #expect(library.extractor.read == ["a"])
        #expect(try await library.find("or c'est") == ["a:1"])
        #expect(try await library.find("near not") == ["a:1"])
    }

    /// Whatever the index returns must also be marked in the text, so both follow the same rules.
    @Test func everyMatchHasASnippet() async throws {
        let library = try SearchLibrary()
        let words = ["alpha", "alphabet", "beta-", "gamma", "신경망", "신겨", "学習", "Café", "ﬁeld", "x-ray", "co\u{AD}op", "2017"]
        var expected: [String: [String]] = [:]
        for number in 0..<40 {
            let page = (0..<12).map { _ in words.randomElement() ?? "" }
            expected["d\(number)"] = page
            try await library.add("d\(number)", page.joined(separator: " "))
        }
        await library.settle()
        for word in ["alp", "alphabet", "신경", "신겨", "学", "cafe", "fiel", "\"x ray\"", "coop", "20"] {
            let results = try await library.index.search(word, limit: 100)
            #expect(results.documentCount == results.hits.count)
            #expect(results.hits.allSatisfy { !$0.snippet.matches.isEmpty })
        }
        let found = try await Set(library.index.search("alphabet", limit: 100).hits.map(\.documentID))
        #expect(found == Set(expected.filter { $0.value.contains("alphabet") }.keys))
    }

    @Test func followsAdditionsChangesRenamesAndDeletions() async throws {
        let library = try SearchLibrary()
        try await library.add("a", "first draft")
        try await library.add("b", "second")
        await library.settle()
        #expect(library.extractor.read == ["b", "a"])

        try await library.add("c", "third draft")
        await library.settle()
        #expect(library.extractor.read == ["b", "a", "c"])
        #expect(try await Set(library.find("draft")) == ["a:1", "c:1"])

        library.documents[0].name = "Renamed.txt"
        try await library.store.save(library.documents[0], data: nil)
        await library.settle()
        #expect(library.extractor.read.count == 3)

        try await library.store.save(library.documents[0], data: Data("final version".utf8))
        await library.settle()
        #expect(try await library.find("draft") == ["c:1"])
        #expect(try await library.find("final") == ["a:1"])

        library.documents.remove(at: 0)
        await library.settle()
        #expect(try await library.find("final") == [])

        library.documents = []
        await library.settle()
        #expect(try await library.find("second") == [])
    }

    @Test func continuesWhereItStopped() async throws {
        let folder = try TemporaryFolder()
        let first = try SearchLibrary(folder: folder, extractor: PageExtractor(limit: 3))
        for number in 0..<8 { try await first.add("d\(number)", "shared words \(number)") }
        first.follow()
        while try await first.find("shared").count < 3 { try await Task.sleep(for: .milliseconds(2)) }
        await first.index.stop()

        let second = try SearchLibrary(folder: folder)
        second.documents = first.documents
        #expect(try await second.find("shared").count == 3)
        await second.settle()
        #expect(second.extractor.read == ["d4", "d3", "d2", "d1", "d0"])
        #expect(try await second.find("shared").count == 8)
    }

    @Test func namesDocumentsItCannotSearch() async throws {
        let folder = try TemporaryFolder()
        let library = try SearchLibrary(folder: folder)
        try await library.add("good", "words")
        try await library.add("scan", "  ", "")
        try await library.add("broken", "!")
        await library.settle()
        let expected: [UnsearchableDocument] = [.init(documentID: "broken", reason: .unreadable("The file is damaged.")), .init(documentID: "scan", reason: .noText)]
        #expect(try await library.index.search("words").unsearchable == expected)
        #expect(try await library.index.search("nowhere").unsearchable == expected)
        await library.settle()
        #expect(library.extractor.read.count == 3)

        // Another launch tries the unreadable one again, not the empty one.
        let relaunched = try SearchLibrary(folder: folder)
        relaunched.documents = library.documents
        await relaunched.settle()
        #expect(relaunched.extractor.read == ["broken"])

        try await relaunched.store.save(library.documents[2], data: Data("repaired words".utf8))
        await relaunched.settle()
        #expect(try await relaunched.index.search("words").unsearchable == [.init(documentID: "scan", reason: .noText)])
        #expect(try await relaunched.find("repaired") == ["broken:1"])
    }

    @Test(arguments: ["garbage", "truncated", "pages", "version", "folder"])
    func replacesAnIndexItCannotUse(_ damage: String) async throws {
        let folder = try TemporaryFolder()
        let first = try SearchLibrary(folder: folder)
        for number in 0..<30 { try await first.add("d\(number)", String(repeating: "word\(number) shared ", count: 200)) }
        await first.settle()

        let file = first.indexFile
        var bytes = try Data(contentsOf: file)
        #expect(bytes.count > 20_000)
        switch damage {
        case "garbage": bytes = Data("not a database at all".utf8)
        case "truncated": bytes = bytes.prefix(bytes.count / 2)
        case "pages": bytes.replaceSubrange(8192..<bytes.count - 4096, with: Data(repeating: 0x5A, count: bytes.count - 12288))
        case "version": bytes.replaceSubrange(60..<64, with: [0, 0, 0, 99])
        default: break
        }
        await first.index.stop()
        try FileManager.default.removeItem(at: file.deletingLastPathComponent())
        if damage == "folder" {
            try Data().write(to: URL(filePath: file.deletingLastPathComponent().path(percentEncoded: false).trimmingSuffix("/")))
        } else {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file)
        }

        let second = try SearchLibrary(folder: folder)
        second.documents = first.documents
        _ = try await second.index.search("shared")
        await second.settle()
        #expect(try await second.find("shared").count == 30)
        #expect(try await second.find("word7") == ["d7:1"])
        #expect(second.extractor.read.count == 30)
    }

    /// The search notices the damage first, while the app is running.
    @Test func aSearchThatFindsDamageRepairsTheIndex() async throws {
        let library = try SearchLibrary()
        for number in 0..<30 { try await library.add("d\(number)", String(repeating: "word\(number) shared ", count: 200)) }
        await library.settle()
        let handle = try FileHandle(forWritingTo: library.indexFile)
        let size = try handle.seekToEnd()
        try handle.seek(toOffset: 4096)
        try handle.write(contentsOf: Data(repeating: 0x5A, count: Int(size) - 4096))
        try handle.close()

        _ = try await library.index.search("shared")
        await library.index.waitUntilIdle()
        #expect(try await library.find("shared").count == 30)
    }

    @Test func rebuildingReadsEverythingAgain() async throws {
        let library = try SearchLibrary()
        try await library.add("a", "words")
        await library.settle()
        #expect(try await library.find("words") == ["a:1"])
        library.index.rebuild()
        await library.index.waitUntilIdle()
        #expect(library.extractor.read == ["a", "a"])
        #expect(try await library.find("words") == ["a:1"])
    }

    private func progress(of index: LibraryIndex) async -> IndexProgress? {
        for await progress in index.progress() { return progress }
        return nil
    }

    @Test func reportsAFolderItCannotWriteToAndRecovers() async throws {
        let library = try SearchLibrary()
        try await library.add("a", "words")
        let path = library.folder.url.path(percentEncoded: false)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: path)
        await library.settle()
        let blocked = await progress(of: library.index)
        #expect(blocked?.problem != nil && blocked?.remaining == 0)
        #expect(try await library.find("words") == [])

        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path)
        await library.settle()
        #expect(try await library.find("words") == ["a:1"])
        #expect(await progress(of: library.index) == IndexProgress())
    }

    @Test func aCancelledSearchStops() async throws {
        let library = try SearchLibrary()
        try await library.add("a", "words")
        await library.settle()
        let index = library.index
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await index.search("words")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(try await library.find("words") == ["a:1"])
    }

    @Test func veryLongTextWithoutPagesIsFoundWhole() async throws {
        let library = try SearchLibrary()
        let long = (0..<30_000).map { "token\($0)" }.joined(separator: " ")
        try await library.add("long", long)
        try await library.add("cjk", String(repeating: "漢字", count: 70_000) + "終末")
        await library.settle()
        for number in stride(from: 0, to: 29_999, by: 701) {
            #expect(try await library.find("\"token\(number) token\(number + 1)\"") == ["long:1"])
        }
        #expect(try await library.find("token5") == ["long:1"])
        #expect(try await library.find("終末") == ["cjk:1"])
    }

    @Test func manyChangesInARowEndInTheLastState() async throws {
        let library = try SearchLibrary()
        for number in 0..<60 {
            try await library.add("d\(number)", "shared")
            library.follow()
            if number % 7 == 6 {
                library.documents.removeFirst(3)
                library.follow()
            }
        }
        await library.index.waitUntilIdle()
        #expect(try await Set(library.find("shared")) == Set(library.documents.map { $0.id + ":1" }))
        #expect(Set(library.extractor.read).count == library.extractor.read.count)
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}
