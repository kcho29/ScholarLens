import Foundation
import Synchronization
@testable import ScholarCore

struct UnreadableFile: LocalizedError { var errorDescription: String? { "The file is damaged." } }

/// Reads pages separated by form feeds. A file starting with "!" cannot be read.
final class PageExtractor: TextExtracting {
    private let log = Mutex<[String]>([])
    private let allowance: Mutex<Int>
    /// Stops, waiting, once this many documents have been read.
    init(limit: Int = .max) { allowance = Mutex(limit) }

    var read: [String] { log.withLock { $0 } }

    func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
        while allowance.withLock({ $0 <= 0 }) { try await Task.sleep(for: .milliseconds(2)) }
        allowance.withLock { $0 -= 1 }
        log.withLock { $0.append(document.id) }
        let text = try String(contentsOf: url, encoding: .utf8)
        if text.hasPrefix("!") { throw UnreadableFile() }
        let pages = text.components(separatedBy: "\u{C}").enumerated().map { DocumentText.Page(number: $0.offset + 1, text: $0.element) }
        return ExtractedDocument(text: DocumentText(pages: pages))
    }
}

/// A library in a temporary folder with an index that follows it.
final class SearchLibrary {
    let folder: TemporaryFolder
    let store: FileLibraryStore
    let extractor: PageExtractor
    let index: LibraryIndex
    var documents: [Document] = []

    init(folder: TemporaryFolder? = nil, extractor: PageExtractor = PageExtractor()) throws {
        self.folder = try folder ?? TemporaryFolder()
        self.extractor = extractor
        store = FileLibraryStore(root: self.folder.url)
        index = LibraryIndex(root: self.folder.url)
    }

    var indexFile: URL { folder.url.appending(path: "search-index/index.sqlite") }

    func add(_ id: String, _ pages: String...) async throws {
        let document = Document(id: id, name: id + ".txt", kind: .text, addedAt: Date(timeIntervalSinceReferenceDate: Double(documents.count)))
        try await store.save(document, data: Data(pages.joined(separator: "\u{C}").utf8))
        documents.append(document)
    }

    func follow() { index.follow(documents, in: store, using: extractor) }

    func settle() async {
        follow()
        await index.waitUntilIdle()
    }

    /// "id:page" of every hit.
    func find(_ text: String) async throws -> [String] {
        try await index.search(text, limit: 100).hits.map { "\($0.documentID):\($0.page)" }
    }
}

extension SearchSnippet {
    var marked: [String] { matches.map { String(text[$0]) } }
}
