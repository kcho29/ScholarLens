import Foundation

public protocol TextExtracting: Sendable {
    func extract(_ document: Document, at url: URL) async throws -> ExtractedDocument
}

/// What a URL import produced, ready to be saved as a document.
public struct ImportedResource: Sendable {
    public var name: String
    public var kind: DocumentKind
    public var data: Data
    public var article: ArticleInfo?
    public init(name: String, kind: DocumentKind, data: Data, article: ArticleInfo? = nil) {
        self.name = name
        self.kind = kind
        self.data = data
        self.article = article
    }
}

public protocol URLImporting: Sendable {
    func fetch(_ url: URL) async throws -> ImportedResource
}
