import Foundation
import Synchronization

/// Finds words in the text of every document.
///
/// Give it the library with `follow` whenever documents change. It works out what is new, changed or gone and reads
/// one document at a time in the background, saving each, so it continues where it stopped after a restart.
/// The index is only a cache in `<library>/search-index`. When it is damaged or outdated it is made again.
public actor LibraryIndex {
    private struct Library: Sendable {
        var documents: [Document]
        var store: any LibraryStore
        var extractor: any TextExtracting
    }

    private struct Inbox {
        var library: Library?
        var mustReset = false
        var worker: Task<Void, Never>?
        var isWorking = false
    }

    private struct Broadcast {
        var current = IndexProgress()
        var listeners: [UUID: AsyncStream<IndexProgress>.Continuation] = [:]
    }

    private struct Job {
        var document: Document
        var url: URL
        var fileVersion: String
    }

    private let folder: URL
    private let reader: IndexReader
    private let inbox = Mutex(Inbox())
    private let broadcast = Mutex(Broadcast())

    // Only the worker uses these.
    private var database: IndexDatabase?
    private var tokenizer = SearchTokenizer()
    private var library: Library?
    private var jobs: [Job] = []
    private var savedCount = 0
    private var interrupted: Set<String> = []
    /// Unreadable documents get another chance after each launch.
    private var hasRetriedUnreadable = false

    /// `root` is the library's folder.
    public init(root: URL = FileLibraryStore.defaultRoot()) {
        folder = root.appending(path: "search-index", directoryHint: .isDirectory)
        reader = IndexReader(folder: folder)
    }

    // MARK: Following the library

    /// Returns at once. Only the latest call counts, so it is cheap to call often.
    public nonisolated func follow(_ documents: [Document], in store: any LibraryStore, using extractor: any TextExtracting) {
        wake { $0.library = Library(documents: documents, store: store, extractor: extractor) }
    }

    /// Throws the index away and reads every document again.
    public nonisolated func rebuild() { wake { $0.mustReset = true } }

    /// The current state at once, then every change.
    public nonisolated func progress() -> AsyncStream<IndexProgress> {
        let (stream, continuation) = AsyncStream.makeStream(of: IndexProgress.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID()
        continuation.onTermination = { [weak self] _ in self?.broadcast.withLock { $0.listeners[id] = nil } }
        broadcast.withLock {
            $0.listeners[id] = continuation
            continuation.yield($0.current)
        }
        return stream
    }

    /// Waits until everything given to `follow` has been read.
    func waitUntilIdle() async {
        while let worker = inbox.withLock({ $0.isWorking ? $0.worker : nil }) { await worker.value }
    }

    /// Stops after the current step, as quitting would.
    func stop() async {
        let worker = inbox.withLock { $0.worker }
        worker?.cancel()
        await worker?.value
    }

    private nonisolated func wake(_ change: (inout Inbox) -> Void) {
        inbox.withLock { inbox in
            change(&inbox)
            guard !inbox.isWorking else { return }
            inbox.isWorking = true
            inbox.worker = Task.detached(priority: .utility) { [weak self] in await self?.work() }
        }
    }

    private func report(_ change: (inout IndexProgress) -> Void) {
        broadcast.withLock { broadcast in
            let old = broadcast.current
            change(&broadcast.current)
            guard broadcast.current != old else { return }
            for listener in broadcast.listeners.values { listener.yield(broadcast.current) }
        }
    }

    // MARK: Searching

    /// Words can be in any order on the page and may be unfinished; text in quotes must match exactly.
    /// Throws `CancellationError` when the task is cancelled, and otherwise does not fail: a damaged index is
    /// replaced and gives no results until then.
    public nonisolated func search(_ text: String, limit: Int = 20) async throws -> SearchResults {
        do {
            return try await reader.search(text, limit: limit)
        } catch let error as SQLiteError {
            if !error.isOutsideTrouble { rebuild() }
            return SearchResults()
        }
    }

    // MARK: Work

    private func work() async {
        while true {
            let (newLibrary, mustReset) = inbox.withLock { inbox in
                defer { (inbox.library, inbox.mustReset) = (nil, false) }
                return (inbox.library, inbox.mustReset)
            }
            if let newLibrary { library = newLibrary }
            if mustReset { await discard() }
            if newLibrary != nil || mustReset {
                await attempt { try self.compareWithLibrary() }
            }
            report { $0.remaining = jobs.count }

            if !Task.isCancelled, let job = jobs.popLast() {
                await read(job)
            } else {
                if !Task.isCancelled { await attempt { try self.tidy() } }
                let isDone = inbox.withLock { inbox in
                    guard Task.isCancelled || (inbox.library == nil && !inbox.mustReset) else { return false }
                    inbox.isWorking = false
                    return true
                }
                if isDone { return }
            }
        }
    }

    /// Runs a step that uses the database. When the index turns out to be unusable, starts a new one and tries once more.
    private func attempt(_ step: () throws -> Void) async {
        do {
            do {
                try step()
            } catch {
                if let error = error as? SQLiteError, error.isOutsideTrouble { throw error }
                await discard()
                try step()
                // Whatever the step was, the documents read before are gone from the new index.
                try compareWithLibrary()
            }
            if database != nil { report { $0.problem = nil } }
        } catch {
            // The next change to the library, or the next launch, tries again.
            jobs = []
            database = nil
            report { $0.problem = "Search could not be updated. Check that there is free space on the disk." }
        }
    }

    private func openDatabase() throws -> IndexDatabase {
        if let database { return database }
        let opened = try IndexDatabase.openForWriting(in: folder)
        database = opened
        return opened
    }

    private func discard() async {
        database = nil
        jobs = []
        // The reader must let go first, or it would go on reading the deleted file.
        await reader.close()
        try? FileManager.default.removeItem(at: folder)
        await reader.reopen()
    }

    private func compareWithLibrary() throws {
        guard let library else { return }
        let database = try openDatabase()
        let known = try database.entries()
        jobs = []
        var current: Set<String> = []
        for document in library.documents where current.insert(document.id).inserted {
            let url = library.store.fileURL(for: document)
            let fileVersion = Self.fileVersion(of: url, kind: document.kind)
            if let entry = known[document.id], entry.fileVersion == fileVersion, hasRetriedUnreadable || !entry.isUnreadable { continue }
            jobs.append(Job(document: document, url: url, fileVersion: fileVersion))
        }
        // Taken from the end: what was added last is likely wanted first.
        jobs.sort { $0.document.addedAt < $1.document.addedAt }
        hasRetriedUnreadable = true
        try database.remove(known.filter { !current.contains($0.key) }.map(\.value.row))
    }

    private static func fileVersion(of url: URL, kind: DocumentKind) -> String {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)) else { return "\(kind.rawValue) missing" }
        let size = (attributes[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0
        return "\(kind.rawValue) \(size) \(modified)"
    }

    private func read(_ job: Job) async {
        guard let extractor = library?.extractor else { return }
        var pages: [DocumentText.Page] = []
        var failure: String?
        do {
            let text = try await extractor.searchableText(job.document, at: job.url)
            if text.hasText { pages = text.pages }
        } catch is CancellationError {
            // Someone else stopped the extractor. Try once more at the end, unless this task is what was cancelled.
            if !Task.isCancelled, interrupted.insert(job.document.id).inserted { jobs.insert(job, at: 0) }
            return
        } catch {
            failure = error.localizedDescription
        }
        guard !Task.isCancelled else { return }
        interrupted.remove(job.document.id)
        await attempt {
            try self.openDatabase().save(job.document.id, fileVersion: job.fileVersion, pages: pages, failure: failure, tokenizer: &self.tokenizer)
            self.savedCount += 1
        }
    }

    private func tidy() throws {
        guard savedCount > 0, let database else { return }
        try database.tidy(merging: savedCount >= 20)
        savedCount = 0
    }
}

/// Searches on a connection of its own, so typing never waits for indexing.
private actor IndexReader {
    private let folder: URL
    private var database: IndexDatabase?
    private var tokenizer = SearchTokenizer()
    private var isClosed = false

    init(folder: URL) { self.folder = folder }

    func close() {
        database = nil
        isClosed = true
    }

    func reopen() { isClosed = false }

    func search(_ text: String, limit: Int) throws -> SearchResults {
        try Task.checkCancellation()
        let query = SearchQuery(text, tokenizer: &tokenizer)
        guard query.expression != nil, !isClosed else { return SearchResults() }
        if database == nil { database = try IndexDatabase.openForSearching(in: folder) }
        do {
            return try database?.search(query, limit: limit, tokenizer: &tokenizer) ?? SearchResults()
        } catch {
            if !(error is CancellationError) { database = nil }
            throw error
        }
    }
}
