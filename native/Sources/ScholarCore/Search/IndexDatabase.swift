import Foundation

/// The tables behind the index.
///
///     documents   one row per document that has been read, also those without text
///     passages    the text of each page; very long pages take several rows
///     terms       the words of each passage, for searching
///
/// A passage's rowid is its document's row times `passagesPerDocument` plus its position.
struct IndexDatabase {
    /// Raise this when the tables, the splitting into words or the text extraction change. Older indexes are rebuilt.
    static let version: Int64 = 1
    static let filename = "index.sqlite"
    private static let passagesPerDocument: Int64 = 1 << 24
    /// Long enough for any printed page, so only documents without pages are split.
    private static let passageLength = 60_000
    /// Shared by neighbouring passages, so a phrase on the border is still found.
    private static let passageOverlap = 400
    private static let pagesPerDocumentShown = 3

    struct Entry {
        var row: Int64
        /// Tells whether the file has changed since.
        var fileVersion: String
        var isUnreadable: Bool
    }

    enum State {
        case text
        case noText
        case unreadable(String)
    }

    private struct Outdated: Error {}

    let connection: SQLiteConnection

    static func openForWriting(in folder: URL) throws -> IndexDatabase {
        var folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)

        let database = IndexDatabase(connection: try SQLiteConnection(folder.appending(path: filename), create: true))
        let connection = database.connection
        try connection.run("PRAGMA journal_mode = WAL")
        try connection.run("PRAGMA synchronous = NORMAL")
        switch try database.integer("PRAGMA user_version") {
        case version:
            var report = ""
            try connection.query("PRAGMA quick_check(1)") { report = $0.text(0) }
            guard report == "ok" else { throw Outdated() }
        case 0 where try database.integer("SELECT count(*) FROM sqlite_schema") == 0:
            try connection.transaction {
                try connection.run("CREATE TABLE documents(row INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE, fileVersion TEXT NOT NULL, state INTEGER NOT NULL, message TEXT)")
                try connection.run("CREATE TABLE passages(id INTEGER PRIMARY KEY, page INTEGER NOT NULL, text TEXT NOT NULL)")
                // The text is already split and folded, so the simplest tokenizer does. Prefixes keep short words fast.
                try connection.run("CREATE VIRTUAL TABLE terms USING fts5(text, content='', contentless_delete=1, tokenize='ascii', prefix='1 2 3')")
                try connection.run("PRAGMA user_version = \(version)")
            }
        default:
            throw Outdated()
        }
        return database
    }

    /// Does not create anything: until the writer has made the index there is nothing to search.
    static func openForSearching(in folder: URL) throws -> IndexDatabase? {
        let url = folder.appending(path: filename)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        let database = IndexDatabase(connection: try SQLiteConnection(url, create: false))
        guard try database.integer("PRAGMA user_version") == version else { return nil }
        try database.connection.run("PRAGMA query_only = 1")
        database.connection.stopWhenCancelled()
        return database
    }

    private func integer(_ sql: String, _ values: [SQLiteConnection.Value] = []) throws -> Int64 {
        var result: Int64 = 0
        try connection.query(sql, values) { result = $0.integer(0) }
        return result
    }

    // MARK: Writing

    func entries() throws -> [String: Entry] {
        var entries: [String: Entry] = [:]
        try connection.query("SELECT id, row, fileVersion, state FROM documents") {
            entries[$0.text(0)] = Entry(row: $0.integer(1), fileVersion: $0.text(2), isUnreadable: $0.integer(3) == 2)
        }
        return entries
    }

    func remove(_ rows: [Int64]) throws {
        guard !rows.isEmpty else { return }
        try connection.transaction { for row in rows { try removeContents(row) } }
    }

    private func removeContents(_ row: Int64) throws {
        let first = row * Self.passagesPerDocument, last = first + Self.passagesPerDocument - 1
        try connection.run("DELETE FROM terms WHERE rowid BETWEEN ? AND ?", .integer(first), .integer(last))
        try connection.run("DELETE FROM passages WHERE id BETWEEN ? AND ?", .integer(first), .integer(last))
        try connection.run("DELETE FROM documents WHERE row = ?", .integer(row))
    }

    /// Replaces everything known about a document, or nothing if it fails.
    func save(_ id: String, fileVersion: String, pages: [DocumentText.Page], failure: String?, tokenizer: inout SearchTokenizer) throws {
        var passages: [(page: Int, text: String, words: [UInt8])] = []
        for page in pages {
            for text in Self.passages(of: autoreleasepool { SearchTokenizer.normalized(page.text) }) {
                let split = tokenizer.tokenize(text)
                if !split.tokens.isEmpty { passages.append((page.number, text, split.bytes)) }
            }
        }
        let state: Int64 = failure != nil ? 2 : passages.isEmpty ? 1 : 0
        try connection.transaction {
            try connection.query("SELECT row FROM documents WHERE id = ?", [.text(id)]) { try removeContents($0.integer(0)) }
            try connection.run("INSERT INTO documents(id, fileVersion, state, message) VALUES (?, ?, ?, ?)",
                               .text(id), .text(fileVersion), .integer(state), failure.map { .text($0) } ?? .null)
            let first = try integer("SELECT last_insert_rowid()") * Self.passagesPerDocument
            for (offset, passage) in passages.enumerated() {
                let row = first + Int64(offset)
                try connection.run("INSERT INTO passages(id, page, text) VALUES (?, ?, ?)", .integer(row), .integer(Int64(passage.page)), .text(passage.text))
                try connection.run("INSERT INTO terms(rowid, text) VALUES (?, ?)", .integer(row), .bytes(passage.words))
            }
        }
    }

    /// Merges the pieces written so far, which makes searches faster, and shrinks the write-ahead log.
    func tidy(merging: Bool) throws {
        if merging { try connection.run("INSERT INTO terms(terms) VALUES ('optimize')") }
        try connection.run("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    static func passages(of text: String) -> [String] {
        guard text.utf8.count > passageLength else { return [text] }
        var result: [String] = []
        var start = text.startIndex
        while true {
            guard let limit = text.index(start, offsetBy: passageLength, limitedBy: text.endIndex), limit < text.endIndex else {
                result.append(String(text[start...]))
                return result
            }
            // Cut at a space when there is one nearby. Chinese and Japanese can be cut anywhere.
            let near = text.index(limit, offsetBy: -passageOverlap)
            let end = text[near..<limit].lastIndex(where: \.isWhitespace) ?? limit
            result.append(String(text[start..<end]))
            let back = text.index(end, offsetBy: -passageOverlap)
            start = text[back..<end].firstIndex(where: \.isWhitespace) ?? back
        }
    }

    // MARK: Searching

    func search(_ query: SearchQuery, limit: Int, tokenizer: inout SearchTokenizer) throws -> SearchResults {
        struct Match { var row: Int64; var rank: Double }
        var results = SearchResults()
        guard let expression = query.expression else { return results }

        // Matches arrive in the order of their rows, so those of one document follow each other.
        var documents: [(row: Int64, matches: [Match])] = []
        try connection.query("SELECT rowid, bm25(terms) FROM terms WHERE terms MATCH ?", [.text(expression)]) { row in
            // Lower ranks are better.
            let match = Match(row: row.integer(0), rank: row.double(1)), document = match.row / Self.passagesPerDocument
            guard let last = documents.indices.last, documents[last].row == document else {
                documents.append((document, [match]))
                return
            }
            let count = documents[last].matches.count
            if count == Self.pagesPerDocumentShown, match.rank >= documents[last].matches[count - 1].rank { return }
            let position = documents[last].matches.firstIndex { match.rank < $0.rank } ?? count
            documents[last].matches.insert(match, at: position)
            if count == Self.pagesPerDocumentShown { documents[last].matches.removeLast() }
        }
        results.documentCount = documents.count

        documents.sort { ($0.matches[0].rank, $0.row) < ($1.matches[0].rank, $1.row) }
        hits: for (row, matches) in documents {
            var documentID = ""
            try connection.query("SELECT id FROM documents WHERE row = ?", [.integer(row)]) { documentID = $0.text(0) }
            var pages: Set<Int> = []
            for match in matches {
                if results.hits.count == limit { break hits }
                try Task.checkCancellation()
                var page = 0, text = ""
                try connection.query("SELECT page, text FROM passages WHERE id = ?", [.integer(match.row)]) { (page, text) = (Int($0.integer(0)), $0.text(1)) }
                guard !documentID.isEmpty, !pages.contains(page), let snippet = SearchSnippet(page: text, query: query, tokenizer: &tokenizer) else { continue }
                pages.insert(page)
                results.hits.append(SearchHit(documentID: documentID, page: page, snippet: snippet))
            }
        }
        try connection.query("SELECT id, state, message FROM documents WHERE state <> 0 ORDER BY row") {
            results.unsearchable.append(.init(documentID: $0.text(0), reason: $0.integer(1) == 1 ? .noText : .unreadable($0.text(2))))
        }
        return results
    }
}
