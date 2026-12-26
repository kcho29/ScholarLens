import Foundation

public enum DocumentKind: String, Codable, Sendable, CaseIterable {
    case pdf, text, markdown, html, pptx, web

    /// Raw values match the web app's type ids, so imported libraries decode unchanged.
    public init?(filename: String) {
        switch (filename as NSString).pathExtension.lowercased() {
        case "pdf": self = .pdf
        case "txt": self = .text
        case "md", "markdown": self = .markdown
        case "html", "htm": self = .html
        case "pptx": self = .pptx
        default: return nil
        }
    }
}

public struct Project: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var createdAt: Date
    /// Set when the project mirrors a folder on disk and can be rescanned.
    public var folderPath: String?
    /// Files of the folder whose documents were moved out or deleted. A rescan leaves them alone until they change.
    /// nil in libraries from before there was such a list.
    public var dismissedFiles: [DismissedFile]?

    public init(id: String = "proj-" + UUID().uuidString, name: String, createdAt: Date = .now, folderPath: String? = nil, dismissedFiles: [DismissedFile]? = nil) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.folderPath = folderPath
        self.dismissedFiles = dismissedFiles
    }
}

/// A file as it was when its document left the project.
public struct DismissedFile: Codable, Sendable, Hashable {
    public var name: String
    public var modifiedAt: Date
    public var byteCount: Int64?

    public init(name: String, modifiedAt: Date, byteCount: Int64? = nil) {
        self.name = name
        self.modifiedAt = modifiedAt
        self.byteCount = byteCount
    }
}

public struct ArticleInfo: Codable, Sendable, Hashable {
    public var url: String?
    public var byline: String?
    public var siteName: String?
    public var excerpt: String?

    public init(url: String? = nil, byline: String? = nil, siteName: String? = nil, excerpt: String? = nil) {
        self.url = url
        self.byline = byline
        self.siteName = siteName
        self.excerpt = excerpt
    }
}

/// Metadata only. The file's bytes live in the store; ask `LibraryStore.fileURL(for:)`.
public struct Document: Identifiable, Codable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var kind: DocumentKind
    public var projectID: String?
    public var addedAt: Date
    public var article: ArticleInfo?
    /// The file's name in the project's folder. nil when the document was added another way, so that rescanning
    /// the folder never removes it.
    public var sourceName: String?

    public init(id: String = "doc-" + UUID().uuidString, name: String, kind: DocumentKind, projectID: String? = nil, addedAt: Date = .now, article: ArticleInfo? = nil, sourceName: String? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.projectID = projectID
        self.addedAt = addedAt
        self.article = article
        self.sourceName = sourceName
    }
}
