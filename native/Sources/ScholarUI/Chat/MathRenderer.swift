import AppKit
import SwiftMath

/// A typeset formula. The image follows the given appearance.
@MainActor
final class RenderedFormula {
    let size: CGSize
    /// Distance from the bottom of the image to the text baseline.
    let baseline: CGFloat
    private let latex: String, isDisplay: Bool, fontSize: CGFloat
    private var images: [NSAppearance.Name: NSImage] = [:]

    init?(latex: String, isDisplay: Bool, fontSize: CGFloat) {
        guard MathRenderer.isSafe(latex), MathRenderer.hasFonts else { return nil }
        self.latex = MathRenderer.normalized(latex)
        self.isDisplay = isDisplay
        self.fontSize = fontSize
        guard let (image, layout) = Self.typeset(self.latex, isDisplay, fontSize, .black) else { return nil }
        size = image.size
        let inset = MathRenderer.inset(fontSize)
        // Mirrors how SwiftMath centres short formulas inside the image.
        let content = layout.ascent + layout.descent
        baseline = (size.height - 2 * inset - max(content, fontSize / 2)) / 2 + layout.descent + inset
    }

    func image(for appearance: NSAppearance) -> NSImage {
        if let image = images[appearance.name] { return image }
        var color = NSColor.black
        appearance.performAsCurrentDrawingAppearance { color = NSColor.primaryText.usingColorSpace(.sRGB) ?? .black }
        let image = Self.typeset(latex, isDisplay, fontSize, color)?.0 ?? NSImage(size: size)
        images[appearance.name] = image
        return image
    }

    private static func typeset(_ latex: String, _ isDisplay: Bool, _ fontSize: CGFloat, _ color: NSColor) -> (NSImage, MathImage.LayoutInfo)? {
        var math = MathImage(latex: latex, fontSize: fontSize, textColor: color, labelMode: isDisplay ? .display : .text, textAlignment: .left)
        // Slanted glyphs reach outside their measured box, and short formulas are drawn off centre.
        let inset = MathRenderer.inset(fontSize)
        math.contentInsets = NSEdgeInsets(top: inset, left: 1, bottom: inset, right: 1)
        let (error, image, layout) = math.asImage()
        guard error == nil, let image, let layout, image.size.width > 2 else { return nil }
        return (image, layout)
    }
}

@MainActor
enum MathRenderer {
    private final class Entry { let formula: RenderedFormula?; init(_ formula: RenderedFormula?) { self.formula = formula } }
    private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 2000
        return cache
    }()

    /// Nil when the formula cannot be typeset; show its source instead.
    static func render(_ formula: Formula, isDisplay: Bool, fontSize: CGFloat) -> RenderedFormula? {
        let key = "\(isDisplay)|\(fontSize)|\(formula.latex)" as NSString
        if let entry = cache.object(forKey: key) { return entry.formula }
        let rendered = RenderedFormula(latex: formula.latex, isDisplay: isDisplay, fontSize: fontSize)
        cache.setObject(Entry(rendered), forKey: key)
        return rendered
    }

    /// Loads the fonts away from the main thread, so the first formula does not cause a pause.
    static func warmUp() {
        guard hasFonts else { return }
        Task.detached(priority: .utility) { _ = MathFont.latinModernFont.ctFont(withSize: 15) }
    }

    nonisolated static func inset(_ fontSize: CGFloat) -> CGFloat { (fontSize / 4).rounded(.up) }

    /// SwiftMath stops the whole app when its fonts are missing. Look first, so that a badly
    /// assembled app shows formulas as source instead.
    static let hasFonts: Bool = {
        #if DEBUG
        // Debug builds may also use the copy in the build folder.
        return true
        #else
        let places = [Bundle.main.resourceURL, Bundle.main.bundleURL, Bundle(for: MTFont.self).bundleURL.deletingLastPathComponent()]
        return places.contains { place in
            place.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("SwiftMath_SwiftMath.bundle").path) } ?? false
        }
        #endif
    }()

    /// SwiftMath is recursive, so a formula nested hundreds of levels deep overflows the stack.
    nonisolated static func isSafe(_ latex: String) -> Bool {
        guard latex.utf8.count <= 6000 else { return false }
        var depth = 0, run = 0
        for token in latex.matches(of: #/\\(?:[A-Za-z]+|.)|[{}]|\s+|[^\\{}\s]/#) {
            let text = token.output
            if text == "{" || text == "\\left" || text == "\\begin" { depth += 1 }
            if text == "}" || text == "\\right" || text == "\\end" { depth = max(0, depth - 1) }
            // Commands and scripts take what follows as an argument: \hat\hat\hat or x^x^x.
            if text.first == "\\" || text == "^" || text == "_" { run += 1 } else if text.first?.isWhitespace == false, text != "{" { run = max(0, run - 1) }
            if depth > 40 || run > 150 { return false }
        }
        return true
    }

    /// Rewrites common LaTeX that SwiftMath lacks into something close that it has.
    nonisolated static func normalized(_ latex: String) -> String {
        guard latex.contains("\\") else { return latex }
        var text = latex
        text.replace(#/\\begin\{array\}\s*(?:\[[a-z]\])?\s*\{[^{}]*\}/#, with: "\\begin{matrix}")
        text.replace("\\end{array}", with: "\\end{matrix}")
        text.replace(#/\\(?:hline|nonumber|notag|allowbreak)(?![A-Za-z])/#, with: "")
        text.replace(#/\\(?:label|vspace)\*?\{[^{}]*\}/#, with: "")
        text.replace(#/\\tag\{([^{}]*)\}/#) { "\\qquad (\\text{\($0.1)})" }
        text.replace(#/\\tag\*\{([^{}]*)\}/#) { "\\qquad \\text{\($0.1)}" }
        text.replace(#/\\h?phantom\{[^{}]*\}|\\hspace\*?\{[^{}]*\}/#, with: "\\quad ")
        text.replace(#/\\href\{[^{}]*\}/#, with: "")
        text.replace(#/\\mathbbm(?![A-Za-z])/#, with: "\\mathbb")
        text.replace(#/\\coloneqq(?![A-Za-z])/#, with: ":=")
        return text
    }
}
