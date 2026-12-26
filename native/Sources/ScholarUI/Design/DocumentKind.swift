import ScholarCore
import UniformTypeIdentifiers

extension DocumentKind {
    var symbol: String {
        switch self {
        case .pdf: "doc.richtext"
        case .text: "doc.plaintext"
        case .markdown: "text.document"
        case .html: "chevron.left.forwardslash.chevron.right"
        case .pptx: "rectangle.on.rectangle"
        case .web: "globe"
        }
    }

    var label: String {
        switch self {
        case .pdf: "PDF document"
        case .text: "Plain text"
        case .markdown: "Markdown"
        case .html: "HTML document"
        case .pptx: "Presentation"
        case .web: "Web article"
        }
    }

    /// Short tag shown on non-PDF covers and search filters.
    var shortBadge: String {
        switch self {
        case .pdf: "PDF"
        case .text: "TXT"
        case .markdown: "MD"
        case .html: "HTML"
        case .pptx: "PPTX"
        case .web: "Web"
        }
    }

    var fileExtension: String {
        switch self {
        case .pdf: "pdf"
        case .text: "txt"
        case .markdown: "md"
        case .html, .web: "html"
        case .pptx: "pptx"
        }
    }

    /// What the file picker offers. Kept in step with `DocumentKind.init(filename:)`.
    static let importableTypes: [UTType] = ["pdf", "txt", "md", "markdown", "html", "htm", "pptx"]
        .compactMap { UTType(filenameExtension: $0) }
    static let importableDescription = "PDF, PowerPoint (.pptx), Markdown, HTML and plain text"
}
