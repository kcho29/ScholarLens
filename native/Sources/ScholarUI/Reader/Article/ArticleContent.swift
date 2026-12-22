import AppKit
import ScholarCore

enum ArticleError: Error, Equatable {
    case missing, unreadable, empty, stopped

    var title: String {
        switch self {
        case .missing: "This file is missing"
        case .unreadable: "This file can’t be read"
        case .empty: "This document is empty"
        case .stopped: "This document can’t be shown"
        }
    }

    var advice: String {
        switch self {
        case .missing: "It was moved or deleted. Remove the document from your library, then add it again."
        case .unreadable: "Check that you have permission to read it, then try again."
        case .empty: "It has nothing to read. Add a complete copy of it."
        case .stopped: "Something went wrong while drawing it. Other documents are not affected."
        }
    }
}

/// A document's file, decoded and ready for the page.
struct ArticleContent: Sendable {
    var source: String
    /// nil unless the document is Markdown.
    var formulas: [Formula]?

    /// Runs off the main thread.
    static func load(_ kind: DocumentKind, at url: URL) async throws -> ArticleContent {
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { throw ArticleError.missing }
        guard let data = try? Data(contentsOf: url) else { throw ArticleError.unreadable }
        // Without zero bytes, which would end the text early in some places and not in others.
        let text = TextDecoder.decode(data, isHTML: kind == .html || kind == .web).replacing("\0", with: "")
        guard !text.allSatisfy(\.isWhitespace) else { throw ArticleError.empty }
        switch kind {
        case .markdown:
            let (html, formulas) = await ArticleMarkdown.convert(text)
            return ArticleContent(source: html, formulas: formulas)
        case .text:
            return ArticleContent(source: text.replacing("\r\n", with: "\n").replacing("\r", with: "\n"))
        default:
            return ArticleContent(source: text)
        }
    }
}

/// Draws formulas for the page, which uses the pictures as stencils, so their colour does not matter.
@MainActor
enum ArticleFormulas {
    /// Text on the page, in points at 100%.
    private static let textSize: CGFloat = 16

    static func draw(_ formulas: [Formula]) async -> [[String: Any]] {
        let fontSize = (textSize * MarkdownStyle.mathSize / MarkdownStyle.body.pointSize).rounded()
        var result: [[String: Any]] = []
        var started = ContinuousClock.now
        for formula in formulas {
            result.append(draw(formula, fontSize: fontSize))
            // A paper can have thousands. Let the window respond in between.
            if ContinuousClock.now - started > .milliseconds(8) {
                try? await Task.sleep(for: .milliseconds(1))
                if Task.isCancelled { break }
                started = .now
            }
        }
        return result
    }

    private static func draw(_ formula: Formula, fontSize: CGFloat) -> [String: Any] {
        let fallback: [String: Any] = ["source": formula.source]
        guard let light = NSAppearance(named: .aqua),
              let rendered = MathRenderer.render(formula, isDisplay: formula.isDisplay, fontSize: formula.isDisplay ? fontSize + 1 : fontSize),
              let picture = png(rendered.image(for: light))
        else { return fallback }
        let inset = MathRenderer.inset(formula.isDisplay ? fontSize + 1 : fontSize)
        return [
            "source": formula.source, "latex": formula.latex, "picture": "data:image/png;base64," + picture.base64EncodedString(),
            "width": rendered.size.width / textSize, "height": rendered.size.height / textSize, "inset": inset / textSize,
            // From the baseline down to the picture without its padding.
            "shift": -(rendered.baseline - inset) / textSize,
        ]
    }

    private static func png(_ image: NSImage) -> Data? {
        let scale: CGFloat = 3
        let width = Int((image.size.width * scale).rounded(.up)), height = Int((image.size.height * scale).rounded(.up))
        guard width > 0, height > 0, width * height < 40_000_000,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        bitmap.size = image.size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        return bitmap.representation(using: .png, properties: [:])
    }
}
