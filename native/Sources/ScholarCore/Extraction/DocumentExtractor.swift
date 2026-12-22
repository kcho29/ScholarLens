import Foundation

/// Reads the text and outline of any supported document, off the main thread, once per version of the file.
public actor DocumentExtractor: TextExtracting {
    public typealias PresentationReader = @Sendable (URL) async throws -> DocumentText

    private struct Version: Equatable {
        var size: Int
        var modified: Date?
    }

    private struct Job {
        var id: UUID
        var version: Version
        var task: Task<ExtractedDocument, Error>
        var waiting: Int
    }

    private let readPresentation: PresentationReader
    private var cache: [String: (version: Version, result: ExtractedDocument)] = [:]
    private var jobs: [String: Job] = [:]

    public init(readPresentation: @escaping PresentationReader = { _ in throw NotImplemented("Reading presentations") }) {
        self.readPresentation = readPresentation
    }

    /// Callers asking for the same document share one read, which stops when every one of them has cancelled.
    /// Failures are thrown, not cached.
    public func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument {
        try Task.checkCancellation()
        let version = try Self.version(of: url)
        if let saved = cache[document.id], saved.version == version { return saved.result }

        if jobs[document.id]?.version != version {
            let read = readPresentation
            let task = Task.detached(priority: .userInitiated) { try await Self.read(document.kind, at: url, isEmpty: version.size == 0, readPresentation: read) }
            jobs[document.id] = Job(id: UUID(), version: version, task: task, waiting: 0)
        }
        guard var job = jobs[document.id] else { throw CancellationError() }
        job.waiting += 1
        jobs[document.id] = job

        let outcome = await withTaskCancellationHandler {
            await job.task.result
        } onCancel: { [id = job.id] in
            Task { await self.stopWaiting(for: document.id, job: id) }
        }
        if jobs[document.id]?.id == job.id {
            jobs[document.id] = nil
            if case .success(let result) = outcome { cache[document.id] = (version, result) }
        }
        try Task.checkCancellation()
        return try outcome.get()
    }

    /// Runs at the caller's priority and keeps nothing, so a whole library can be read this way.
    public nonisolated func searchableText(_ document: Document, at url: URL) async throws -> DocumentText {
        let version = try Self.version(of: url)
        return try await Self.read(document.kind, at: url, isEmpty: version.size == 0, wholeText: true, readPresentation: readPresentation).text
    }

    /// The text if it has already been read.
    public func cached(_ documentID: String) -> ExtractedDocument? { cache[documentID]?.result }

    public func forget(_ documentID: String) {
        cache[documentID] = nil
        jobs.removeValue(forKey: documentID)?.task.cancel()
    }

    public func forgetAll() {
        cache = [:]
        for job in jobs.values { job.task.cancel() }
        jobs = [:]
    }

    /// How many callers are waiting for a document that is being read.
    func waiting(for documentID: String) -> Int { jobs[documentID]?.waiting ?? 0 }

    private func stopWaiting(for documentID: String, job id: UUID) {
        guard var job = jobs[documentID], job.id == id else { return }
        job.waiting -= 1
        jobs[documentID] = job.waiting > 0 ? job : nil
        if job.waiting <= 0 { job.task.cancel() }
    }

    private static func version(of url: URL) throws -> Version {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)) else { throw ExtractionError.missingFile }
        return Version(size: (attributes[.size] as? NSNumber)?.intValue ?? 0, modified: attributes[.modificationDate] as? Date)
    }

    private static func read(_ kind: DocumentKind, at url: URL, isEmpty: Bool, wholeText: Bool = false, readPresentation: PresentationReader) async throws -> ExtractedDocument {
        switch kind {
        case .pdf:
            if isEmpty { throw ExtractionError.emptyFile }
            return try PDFTextReader.read(url, wholeText: wholeText)
        case .pptx:
            if isEmpty { throw ExtractionError.emptyFile }
            return ExtractedDocument(text: try await readPresentation(url))
        case .text:
            return page(TextDecoder.decode(try contents(of: url)))
        case .markdown:
            return page(MarkdownText.visibleText(TextDecoder.decode(try contents(of: url))))
        case .html, .web:
            return page(HTMLText.visibleText(TextDecoder.decode(try contents(of: url), isHTML: true)))
        }
    }

    private static func contents(of url: URL) throws -> Data {
        do { return try Data(contentsOf: url) }
        catch { throw ExtractionError.unreadable(error.localizedDescription) }
    }

    private static func page(_ text: String) -> ExtractedDocument {
        ExtractedDocument(text: DocumentText(pages: [.init(number: 1, text: text)]))
    }
}
