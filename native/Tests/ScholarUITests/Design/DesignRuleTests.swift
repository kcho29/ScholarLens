import Foundation
import Testing

/// Screens take colours, corners and shadows from Design/, so that a change of look is an edit in one place. This reads
/// the source and counts what they still write themselves. DESIGN.md names the roles to use instead.
@Suite struct DesignRuleTests {
    /// What a file outside Design/ may have.
    private struct Allowance {
        /// Colours that belong to what is shown, not to the app. These stay.
        var content = 0
        var reason = ""
        /// Uses from before the theme. This number only goes down, and the entry goes with the last one.
        var left = 0
    }

    private static let allowances: [String: Allowance] = [
        "App/AppCommand.swift": .init(content: 4, reason: "names of highlight pens"),
        "App/ReaderSplit.swift": .init(left: 1),
        "Chat/ComposerView.swift": .init(left: 6),
        "Chat/MarkdownBuilder.swift": .init(left: 2),
        "Chat/MarkdownView.swift": .init(left: 5),
        "Chat/MathRenderer.swift": .init(content: 3, reason: "a formula is measured in black, and black stands in for a colour that cannot be converted", left: 1),
        "Chat/SelectableText.swift": .init(left: 2),
        "Chat/TranscriptView.swift": .init(left: 7),
        "Library/DocumentCover.swift": .init(content: 9, reason: "a paper's own white, and the cover drawn for a file that has none", left: 4),
        "Library/LibraryView.swift": .init(left: 1),
        "Library/ReadingShelf.swift": .init(left: 1),
        "Library/SidebarView.swift": .init(left: 3),
        "QuickOpen/QuickOpenView.swift": .init(left: 1),
        "Rail/Marginalia/AnnotationList.swift": .init(left: 2),
        "Rail/Marginalia/NoteDetail.swift": .init(left: 1),
        "Rail/MarginaliaPane.swift": .init(left: 2),
        "Rail/Tutor/TutorSessionView.swift": .init(left: 1),
        "Rail/Tutor/TutorSetupView.swift": .init(left: 1),
        "Reader/Annotations/HighlightMarks.swift": .init(content: 21, reason: "the highlight pens, which are multiplied with a white page"),
        "Reader/Annotations/NoteView.swift": .init(left: 12),
        "Reader/Annotations/PageOverlayView.swift": .init(content: 2, reason: "the shape of a mark on the page"),
        "Reader/Annotations/SelectionActionsPresenter.swift": .init(left: 4),
        "Reader/Annotations/SelectionActionsView.swift": .init(content: 1, reason: "the letter on a highlight pen", left: 4),
        "Reader/Article/ArticlePage.swift": .init(content: 5, reason: "the highlight pens and the marks of a search", left: 5),
        "Reader/Article/ArticleWebView.swift": .init(left: 1),
        "Reader/PDF/PDFReaderController.swift": .init(content: 2, reason: "the marks of a search, on a white page"),
        "Reader/PDF/PDFWorker.swift": .init(content: 1, reason: "the white of a page"),
        "Reader/PDF/PageThumbnails.swift": .init(left: 7),
        "Reader/PDF/PeekView.swift": .init(left: 1),
        "Reader/PDFReaderView.swift": .init(left: 4),
        "Reader/Slides/SlideArtist.swift": .init(content: 4, reason: "a slide is a picture with its own paper and ink"),
        "Reader/Slides/SlideControls.swift": .init(left: 2),
        "Reader/Slides/SlideLayout.swift": .init(left: 2),
        "Reader/Slides/SlideStage.swift": .init(left: 5),
        "Reader/Slides/SlideTextView.swift": .init(content: 3, reason: "the marks of a search"),
        "Reader/SlidesView.swift": .init(left: 4),
        "Settings/ModelSettings.swift": .init(left: 4),
    ]

    private static let patterns: [(what: String, pattern: String)] = [
        ("a colour from numbers", #"\b(?:NS|CG)?Color\((?:red|white|hue|gray|srgbRed|calibrated\w+|device\w+|displayP3\w+|deviceRed|name|\.sRGB|\.displayP3|")|#[0-9A-Fa-f]{6}\b|\brgba?\("#),
        ("a named colour", #"\.(?:black|white|red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|accentColor)\b(?!\()|\.system(?:Red|Orange|Yellow|Green|Mint|Teal|Cyan|Blue|Indigo|Purple|Pink|Brown|Gray)\b"#),
        ("a system colour", #"\.(?:label|secondaryLabel|tertiaryLabel|quaternaryLabel|text(?=Color\b(?! =))|placeholderText|textBackground|windowBackground|controlBackground|underPageBackground|separator|grid|link|controlAccent|selected\w+)Color\b"#),
        ("a tint of its own", #"\.(?:primary|secondary|tertiary|quaternary)\.opacity\(|\.(?:ultraThin|thin|regular|thick|ultraThick)Material\b|(?:fill|stroke|strokeBorder|border|background|foregroundStyle)\(\.(?:separator|quaternary|background|link|selection)\b"#),
        ("a corner", #"\bcornerRadius: (?!Radius\.)|\.cornerRadius = (?!Radius\.)|\bcornerWidth: (?!Radius\.)|border-radius: \d+px"#),
        ("a shadow", #"\.shadow\(|\.shadow(?:Opacity|Radius|Offset|Color|BlurRadius) = "#),
    ]

    private static let sources = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../Sources/ScholarUI").standardizedFileURL

    /// Every file outside Design/, by its path in ScholarUI, without its comments.
    private static func screens() throws -> [(path: String, lines: [String])] {
        let root = sources.path(percentEncoded: false)
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        return try files.filter { $0.pathExtension == "swift" }.compactMap { file in
            let path = String(file.standardizedFileURL.path(percentEncoded: false).dropFirst(root.count).drop { $0 == "/" })
            guard !path.hasPrefix("Design/") else { return nil }
            let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n")
            // Not the slashes of a web address.
            return (path, lines.map { $0.replacing(/(^|\s)\/\/.*/, with: "") })
        }
    }

    private static func uses(in lines: [String]) throws -> [String] {
        let rules = try patterns.map { (what: $0.what, expression: try NSRegularExpression(pattern: $0.pattern)) }
        return lines.enumerated().flatMap { index, line in
            rules.flatMap { rule in
                rule.expression.matches(in: line, range: NSRange(line.startIndex..., in: line)).map { _ in "line \(index + 1), \(rule.what): \(line.trimmingCharacters(in: .whitespaces))" }
            }
        }
    }

    @Test func screensTakeTheirLookFromTheTheme() throws {
        let screens = try Self.screens()
        #expect(screens.count > 50, "the sources were not found")
        for (path, lines) in screens {
            let found = try Self.uses(in: lines), allowance = Self.allowances[path] ?? Allowance(), allowed = allowance.content + allowance.left
            #expect(found.count <= allowed, "\(path) has \(found.count) and may have \(allowed). Use a role from Design/Theme.swift instead.\n\(found.joined(separator: "\n"))")
            #expect(found.count >= allowed, "\(path) has only \(found.count) of its \(allowed) left. Lower its number here, so that they do not come back.")
        }
    }

    @Test func allowancesAreInOrder() throws {
        let paths = Set(try Self.screens().map(\.path))
        for (path, allowance) in Self.allowances {
            #expect(paths.contains(path), "\(path) is gone. Remove its allowance.")
            #expect(allowance.content + allowance.left > 0, "\(path) needs no allowance any more.")
            #expect((allowance.content > 0) == !allowance.reason.isEmpty, "\(path): say why its colours are content.")
        }
    }

    /// Its Text, Button and Card would take the place of SwiftUI's.
    @Test func onlyTheDesignFolderKnowsAstryx() throws {
        for (path, lines) in try Self.screens() { #expect(!lines.contains { $0.contains("import Astryx") }, "\(path)") }
    }

    /// The patterns find what they are for, and leave the roles alone.
    @Test(arguments: [
        (".foregroundStyle(.green)", 1), ("Color(red: 0.1, green: 0.2, blue: 0.3)", 1), ("NSColor.labelColor", 1), (".background(.regularMaterial, in: .rect(cornerRadius: 10))", 2),
        (".fill(.primary.opacity(0.07))", 1), (".shadow(color: .black.opacity(0.2), radius: 3)", 2), ("layer?.shadowOpacity = 0.2", 1), ("a { color: #2B57C9; }", 1),
        (".background(Color.panel, in: .rect(cornerRadius: Radius.control))", 0), (".elevation(.low).foregroundStyle(.secondary)", 0), ("[.foregroundColor: NSColor.primaryText]", 0),
        ("Color(nsColor: .raised)", 0), ("// a .red word", 0),
    ]) func patternsFindWhatTheyShould(line: String, count: Int) throws {
        #expect(try Self.uses(in: [line.replacing(/(^|\s)\/\/.*/, with: "")]).count == count)
    }
}
