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

/// The system's secondary text is too pale in light mode: about 3.9 to 1, where 4.5 to 1 is what most people with
/// weak sight can read. This is the same grey, only darker, and it still follows Increase Contrast and selected rows.
struct SecondaryText: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        let isStrong = environment.colorSchemeContrast == .increased
        if environment.backgroundProminence == .increased { return Color.Resolved(red: 1, green: 1, blue: 1, opacity: isStrong ? 1 : 0.88) }
        let level: Float = environment.colorScheme == .dark ? 1 : 0
        return Color.Resolved(red: level, green: level, blue: level, opacity: isStrong ? 0.8 : 0.62)
    }
}

extension Text {
    /// `Text` takes the system's own grey for `.secondary`, whatever its surroundings set. Through a view it takes
    /// the one from `readableText()`.
    func foregroundStyle(_ style: HierarchicalShapeStyle) -> some View { Group { self }.foregroundStyle(style) }
}

/// Red that can be read as text. The system's red is meant for shapes.
struct ErrorText: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color.Resolved {
        environment.colorScheme == .dark
            ? Color.Resolved(red: 1, green: 0.48, blue: 0.45)
            : Color.Resolved(red: 0.76, green: 0.08, blue: 0.06)
    }
}

extension View {
    /// Makes `.secondary` text readable everywhere inside. `.tertiary` stays pale: it is for shapes, not for text. Put it on the root of every window, sheet and popover.
    func readableText() -> some View { foregroundStyle(.primary, SecondaryText(), .tertiary) }
}

extension View {
    /// Looks like a link. `readableText()` would otherwise take away its colour.
    func linkStyle() -> some View { buttonStyle(.link).foregroundStyle(Color(nsColor: .linkColor)) }
}

extension Color {
    /// `SecondaryText` for places that need a plain colour. It does not turn white on a selected row.
    static let secondaryText = Color(nsColor: .secondaryText)
}

extension NSColor {
    static let secondaryText = NSColor(name: "secondaryText") { appearance in
        let look = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
        let isDark = look == .darkAqua || look == .accessibilityHighContrastDarkAqua
        let isStrong = look == .accessibilityHighContrastAqua || look == .accessibilityHighContrastDarkAqua
        return NSColor(white: isDark ? 1 : 0, alpha: isStrong ? 0.8 : 0.62)
    }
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
