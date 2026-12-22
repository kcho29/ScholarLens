import Foundation

extension TextExtracting {
    /// Reads every document a project question covers, opened before or not, a few at a time and in order.
    /// A document that cannot be read comes back without text, so that it can be named instead of ignored.
    /// - Parameter progress: Called with the number read so far and the total.
    public func sources(
        for documents: [Document],
        at url: @escaping @Sendable (Document) -> URL,
        lastReadPages: [String: Int] = [:],
        progress: @Sendable (Int, Int) async -> Void = { _, _ in }
    ) async throws -> [DocumentSearch.Source] {
        var texts: [Int: DocumentText] = [:]
        try await withThrowingTaskGroup(of: (Int, DocumentText).self) { group in
            func read(_ index: Int) {
                let document = documents[index]
                group.addTask {
                    do { return (index, try await extract(document, at: url(document)).text) } catch {
                        try Task.checkCancellation()
                        return (index, DocumentText(pages: []))
                    }
                }
            }
            let atOnce = min(4, documents.count)
            for index in 0..<atOnce { read(index) }
            var next = atOnce
            while let (index, text) = try await group.next() {
                texts[index] = text
                await progress(texts.count, documents.count)
                if next < documents.count { read(next) }
                next += 1
            }
        }
        return documents.enumerated().map { index, document in
            DocumentSearch.Source(id: document.id, name: document.name, text: texts[index] ?? DocumentText(pages: []), lastReadPage: lastReadPages[document.id])
        }
    }
}
