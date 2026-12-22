import ScholarCore
import SwiftUI
import UniformTypeIdentifiers

/// Spacing steps. Prefer these to literal numbers so panels line up.
public enum Space {
    public static let xs: CGFloat = 4
    public static let s: CGFloat = 8
    public static let m: CGFloat = 12
    public static let l: CGFloat = 20
    public static let xl: CGFloat = 32
}

/// Text roles. Everything is the system font at a system size, so it follows accessibility settings.
extension Font {
    /// Names a pane or a group of content.
    static let paneTitle = Font.headline
    /// Dates, counts and other facts beside the main text.
    static let meta = Font.callout
}

extension Color {
    /// Behind something being read or written.
    static let contentBackground = Color(nsColor: .textBackgroundColor)
    /// Behind bars and panels around that content.
    static let panelBackground = Color(nsColor: .windowBackgroundColor)
}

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
