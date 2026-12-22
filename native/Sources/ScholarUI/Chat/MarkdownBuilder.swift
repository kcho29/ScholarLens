import AppKit
import Markdown

/// One part of a rendered answer: a run of prose, or something that needs a view of its own.
struct MarkdownPiece {
    enum Content {
        case prose(NSAttributedString)
        case code(CodeBlockContent)
        case table(TableContent)
        case math(Formula, RenderedFormula)
        case rule
    }

    var content: Content
    var indent: CGFloat = 0
    /// Left edges of the quotation bars beside this piece.
    var quoteBars: [CGFloat] = []
}

struct CodeBlockContent: Equatable {
    var code: String
    var language: String?
}

@MainActor
final class TableContent {
    let header: [NSAttributedString], rows: [[NSAttributedString]], alignments: [NSTextAlignment]
    let source: String
    /// The last layout, kept because views ask for it repeatedly.
    var laidOut: (columns: [CGFloat], text: NSAttributedString)?

    init(header: [NSAttributedString], rows: [[NSAttributedString]], alignments: [NSTextAlignment], source: String) {
        self.header = header
        self.rows = rows
        self.alignments = alignments
        self.source = source
    }
}

/// Pieces with neighbouring prose joined, so that a selection can run across paragraphs.
struct MarkdownDocument {
    struct Segment: Identifiable {
        enum Content {
            case prose([NSAttributedString])
            case code(CodeBlockContent)
            case table(TableContent)
            case math(Formula, RenderedFormula)
            case rule
        }
        var id: Int
        var content: Content
        var indent: CGFloat
        var quoteBars: [CGFloat]
    }

    var segments: [Segment] = []

    init(_ pieces: [MarkdownPiece] = []) {
        for piece in pieces {
            let content: Segment.Content
            switch piece.content {
            case .prose(let string):
                if let last = segments.indices.last, case .prose(let parts) = segments[last].content {
                    segments[last].content = .prose(parts + [string])
                    continue
                }
                content = .prose([string])
            case .code(let code): content = .code(code)
            case .table(let table): content = .table(table)
            case .math(let formula, let rendered): content = .math(formula, rendered)
            case .rule: content = .rule
            }
            segments.append(Segment(id: segments.count, content: content, indent: piece.indent, quoteBars: piece.quoteBars))
        }
    }

    private final class Entry { let document: MarkdownDocument; init(_ document: MarkdownDocument) { self.document = document } }
    @MainActor private static let cache: NSCache<NSString, Entry> = {
        let cache = NSCache<NSString, Entry>()
        cache.countLimit = 300
        return cache
    }()

    @MainActor static func parsed(_ text: String, pageCount: Int, documents: LinkedDocuments = .none) -> MarkdownDocument {
        let key = "\(pageCount)|\(documents.key)|\(text)" as NSString
        if let entry = cache.object(forKey: key) { return entry.document }
        let document = MarkdownStream(pageCount: pageCount, documents: documents).update(text, isComplete: true)
        cache.setObject(Entry(document), forKey: key)
        return document
    }

    @MainActor func remember(as text: String, pageCount: Int, documents: LinkedDocuments = .none) {
        Self.cache.setObject(Entry(self), forKey: "\(pageCount)|\(documents.key)|\(text)" as NSString)
    }
}

extension NSAttributedString.Key {
    /// Text to copy in place of what is drawn, for formulas and list markers.
    static let copyText = NSAttributedString.Key("ScholarLens.copyText")
    static let quoteBars = NSAttributedString.Key("ScholarLens.quoteBars")
    static let inlineCode = NSAttributedString.Key("ScholarLens.inlineCode")
}

enum MarkdownStyle {
    // Fonts never change once made; AppKit just does not say so.
    nonisolated(unsafe) static let body = NSFont.preferredFont(forTextStyle: .body)
    static let mathSize = (body.pointSize * 1.18).rounded()
    nonisolated(unsafe) static let code = NSFont.monospacedSystemFont(ofSize: body.pointSize - 1, weight: .regular)
    static let blockGap: CGFloat = 10, itemGap: CGFloat = 4, lineGap: CGFloat = 3
    static let listIndent: CGFloat = 20, quoteIndent: CGFloat = 12

    static func heading(_ level: Int) -> NSFont {
        .systemFont(ofSize: body.pointSize + [4, 2, 1][min(level, 3) - 1], weight: .semibold)
    }
}

/// Every `>` at the start of a line nests a quotation, and thousands of them would use up the stack.
enum QuoteDepth {
    static func limited(_ text: String, to depth: Int = 50) -> String {
        guard text.utf8.count(where: { $0 == UInt8(ascii: ">") }) > depth else { return text }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> String in
            var result = "", found = 0, rest = line
            while let next = rest.first, next == ">" || next.isWhitespace || "-+*.)".contains(next) || next.isNumber {
                if next == ">" { found += 1 }
                result += next == ">" && found > depth ? "\\>" : String(next)
                rest = rest.dropFirst()
            }
            return found > depth ? result + rest : String(line)
        }.joined(separator: "\n")
    }
}

/// Builds pieces from Markdown whose formulas have been replaced by tokens.
@MainActor
struct MarkdownBuilder {
    private struct Context {
        var indent: CGFloat = 0
        var quoteBars: [CGFloat] = []
        /// Drawn to the left of the next paragraph.
        var marker: (drawn: String, copied: String)?
        var gap = MarkdownStyle.blockGap
        var color = NSColor.labelColor
    }

    private let formulas: [Formula]
    private var linker: PageLinker
    private var pieces: [MarkdownPiece] = []
    private var context = Context()

    static func build(_ text: String, formulas: [Formula], pageCount: Int) -> [MarkdownPiece] {
        var linker = PageLinker(pageCount: pageCount)
        return build(text, formulas: formulas, linker: &linker)
    }

    static func build(_ text: String, formulas: [Formula], linker: inout PageLinker) -> [MarkdownPiece] {
        var builder = MarkdownBuilder(formulas: formulas, linker: linker)
        let document = Document(parsing: QuoteDepth.limited(text), options: [.disableSmartOpts, .disableSourcePosOpts])
        builder.blocks(document.children)
        linker = builder.linker
        return builder.pieces
    }

    private init(formulas: [Formula], linker: PageLinker) {
        self.formulas = formulas
        self.linker = linker
    }

    // MARK: Blocks

    private mutating func blocks(_ children: some Sequence<any Markup>) {
        for child in children { block(child) }
    }

    private mutating func block(_ markup: any Markup) {
        switch markup {
        case let heading as Heading:
            var gap = context
            gap.gap = MarkdownStyle.blockGap + 4
            paragraph(heading, font: MarkdownStyle.heading(heading.level), in: gap)
        case is Paragraph:
            paragraph(markup, font: MarkdownStyle.body, in: context)
        case let list as UnorderedList:
            items(list.listItems) { _, depth in ["•", "◦", "▪"][min(depth, 2)] + "\t" }
        case let list as OrderedList:
            items(list.listItems) { index, _ in "\(Int(list.startIndex) + index).\t" }
        case let quote as BlockQuote:
            let outer = context
            context.quoteBars.append(context.indent)
            context.indent += MarkdownStyle.quoteIndent
            context.color = .secondaryText
            blocks(quote.children)
            context = outer
            context.marker = nil
        case let code as CodeBlock:
            flushMarker()
            var text = FormulaToken.restore(code.code, formulas)
            if text.hasSuffix("\n") { text.removeLast() }
            let language = code.language?.split(whereSeparator: \.isWhitespace).first.map(String.init)
            append(.code(CodeBlockContent(code: text, language: language)))
        case let table as Table:
            flushMarker()
            self.table(table)
        case let html as HTMLBlock:
            var text = FormulaToken.restore(html.rawHTML, formulas)
            while text.last?.isNewline == true { text.removeLast() }
            prose(styled(text.replacing("\n", with: "\u{2028}"), font: MarkdownStyle.body), in: context)
        case is ThematicBreak:
            flushMarker()
            append(.rule)
        default:
            if markup.childCount > 0 { blocks(markup.children) }
        }
    }

    private mutating func items(_ items: some Sequence<ListItem>, marker: (Int, Int) -> String) {
        let outer = context
        flushMarker()
        let depth = Int((outer.indent - CGFloat(outer.quoteBars.count) * MarkdownStyle.quoteIndent) / MarkdownStyle.listIndent)
        context = outer
        context.marker = nil
        for (index, item) in items.enumerated() {
            var inner = context
            inner.indent += MarkdownStyle.listIndent
            inner.gap = index == 0 && depth == 0 ? MarkdownStyle.blockGap - 2 : MarkdownStyle.itemGap
            if let checkbox = item.checkbox {
                let isChecked = checkbox == .checked
                inner.marker = (isChecked ? "\u{2611}\t" : "\u{2610}\t", isChecked ? "[x] " : "[ ] ")
            } else {
                let drawn = marker(index, depth)
                inner.marker = (drawn, drawn.replacing("\t", with: " "))
            }
            let saved = context
            context = inner
            blocks(item.children)
            flushMarker()
            context = saved
        }
        context = outer
        context.marker = nil
    }

    /// Draws a list marker whose item starts with something other than text.
    private mutating func flushMarker() {
        guard context.marker != nil else { return }
        prose(NSMutableAttributedString(), in: context)
    }

    private mutating func append(_ content: MarkdownPiece.Content) {
        pieces.append(MarkdownPiece(content: content, indent: context.indent, quoteBars: context.quoteBars))
    }

    /// Adds a paragraph, setting display formulas apart from the text around them.
    private mutating func paragraph(_ markup: any Markup, font: NSFont, in context: Context) {
        let text = inline(markup, attributes: [.font: font, .foregroundColor: context.color], splitsDisplay: true)
        linker.finish(text, isHeading: markup is Heading)
        var parts: [(range: NSRange, formula: Formula, rendered: RenderedFormula)] = []
        text.enumerateAttribute(Self.displayKey, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let index = value as? Int, let rendered = MathRenderer.render(formulas[index], isDisplay: true, fontSize: MarkdownStyle.mathSize + 1) else { return }
            parts.append((range, formulas[index], rendered))
        }
        guard !parts.isEmpty else { return prose(text, in: context) }
        var position = 0
        for part in parts {
            let before = Self.trimmed(text.attributedSubstring(from: NSRange(location: position, length: part.range.location - position)))
            if before.length > 0 { prose(before, in: self.context) } else { flushMarker() }
            append(.math(part.formula, part.rendered))
            position = NSMaxRange(part.range)
        }
        let after = Self.trimmed(text.attributedSubstring(from: NSRange(location: position, length: text.length - position)))
        if after.length > 0 { prose(after, in: self.context) }
    }

    private mutating func prose(_ text: NSMutableAttributedString, in context: Context) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = MarkdownStyle.lineGap
        style.paragraphSpacingBefore = context.gap
        style.headIndent = context.indent
        style.firstLineHeadIndent = context.indent
        style.tabStops = []
        style.defaultTabInterval = MarkdownStyle.listIndent
        if let marker = context.marker {
            // Wide numbers push the first line rather than overlap it.
            style.firstLineHeadIndent = context.indent - MarkdownStyle.listIndent + 2
            style.tabStops = [NSTextTab(textAlignment: .left, location: context.indent)]
            let font = NSFont.monospacedDigitSystemFont(ofSize: MarkdownStyle.body.pointSize, weight: .regular)
            let drawn = NSMutableAttributedString(string: marker.drawn, attributes: [.font: font, .foregroundColor: NSColor.secondaryText])
            if let first = marker.drawn.first, first == "\u{2611}" || first == "\u{2610}" {
                let attachment = NSTextAttachment()
                attachment.attachmentCell = CheckboxCell(isChecked: first == "\u{2611}")
                drawn.replaceCharacters(in: NSRange(location: 0, length: 1), with: NSAttributedString(attachment: attachment))
            }
            drawn.addAttributes([.copyText: marker.copied, .font: font], range: NSRange(location: 0, length: drawn.length))
            text.insert(drawn, at: 0)
            self.context.marker = nil
            // Later paragraphs in the item keep a normal distance.
            self.context.gap = MarkdownStyle.blockGap - 2
        }
        let all = NSRange(location: 0, length: text.length)
        text.addAttribute(.paragraphStyle, value: style, range: all)
        if !context.quoteBars.isEmpty { text.addAttribute(.quoteBars, value: context.quoteBars, range: all) }
        pieces.append(MarkdownPiece(content: .prose(text)))
    }

    private mutating func table(_ table: Table) {
        let font = NSFont.systemFont(ofSize: MarkdownStyle.body.pointSize - 1)
        let bold = NSFont.systemFont(ofSize: MarkdownStyle.body.pointSize - 1, weight: .semibold)
        func cells(_ row: some Sequence<Table.Cell>, _ font: NSFont) -> [NSAttributedString] {
            Array(row).map { cell in
                // The parser reads "^" as a cell merged with the one above. Here it is just text.
                if cell.rowspan == 0 { return styled("^", font: font) }
                return inline(cell, attributes: [.font: font, .foregroundColor: context.color], splitsDisplay: false)
            }
        }
        let alignments: [NSTextAlignment] = table.columnAlignments.map { alignment in
            switch alignment {
            case .center: .center
            case .right: .right
            default: .left
            }
        }
        let header = cells(table.head.cells, bold)
        let rows = Array(table.body.rows).map { cells($0.cells, font) }
        linker.finish(header: header, rows: rows)
        let source = ([header] + rows).map { $0.map(\.copyText).joined(separator: "\t") }.joined(separator: "\n")
        append(.table(TableContent(header: header, rows: rows, alignments: alignments, source: source)))
    }

    // MARK: Inline

    private static let displayKey = NSAttributedString.Key("ScholarLens.displayFormula")

    private func styled(_ text: String, font: NSFont) -> NSMutableAttributedString {
        NSMutableAttributedString(string: text, attributes: [.font: font, .foregroundColor: context.color])
    }

    private func inline(_ markup: any Markup, attributes: [NSAttributedString.Key: Any], splitsDisplay: Bool) -> NSMutableAttributedString {
        let result = NSMutableAttributedString()
        var pending = ""

        func flush() {
            guard !pending.isEmpty else { return }
            for part in FormulaToken.split(pending, formulas) {
                switch part {
                case .text(let text):
                    result.append(LinkFinder.linked(text, attributes: attributes, pageCount: attributes[.link] == nil ? linker.pageCount : nil))
                case .formula(let formula):
                    if formula.isDisplay, splitsDisplay, let index = formulas.firstIndex(of: formula), MathRenderer.render(formula, isDisplay: true, fontSize: MarkdownStyle.mathSize + 1) != nil {
                        result.append(NSAttributedString(string: "\u{FFFC}", attributes: attributes.merging([Self.displayKey: index]) { $1 }))
                    } else {
                        result.append(inlineFormula(formula, attributes))
                    }
                }
            }
            pending = ""
        }

        for child in markup.children {
            // Neighbouring text is joined first, so "Page" and "12" on two lines still make a link.
            if let text = child as? Markdown.Text { pending += text.string; continue }
            if child is SoftBreak { pending += "\u{2028}"; continue }
            flush()
            var inner = attributes
            let font = attributes[.font] as? NSFont ?? MarkdownStyle.body
            switch child {
            case is LineBreak:
                result.append(NSAttributedString(string: "\u{2028}", attributes: attributes))
            case is Emphasis:
                inner[.font] = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                result.append(inline(child, attributes: inner, splitsDisplay: splitsDisplay))
            case is Strong:
                inner[.font] = NSFont.systemFont(ofSize: font.pointSize, weight: .semibold).keepingItalic(of: font)
                result.append(inline(child, attributes: inner, splitsDisplay: splitsDisplay))
            case is Strikethrough:
                inner[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                result.append(inline(child, attributes: inner, splitsDisplay: splitsDisplay))
            case let code as InlineCode:
                inner[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                inner[.inlineCode] = true
                result.append(NSAttributedString(string: FormulaToken.restore(code.code, formulas), attributes: inner))
            case let html as InlineHTML:
                result.append(NSAttributedString(string: FormulaToken.restore(html.rawHTML, formulas), attributes: attributes))
            case let link as Markdown.Link:
                if let url = LinkFinder.webURL(FormulaToken.restore(link.destination ?? "", formulas)) {
                    inner[.link] = url
                    inner[.toolTip] = url.absoluteString
                }
                result.append(inline(link, attributes: inner, splitsDisplay: splitsDisplay))
            case let image as Markdown.Image:
                // Loading pictures from the web would tell their host what is being read.
                if let url = LinkFinder.webURL(image.source ?? "") {
                    inner[.link] = url
                    inner[.toolTip] = url.absoluteString
                }
                let label = image.plainText.isEmpty ? (image.source ?? "") : image.plainText
                result.append(NSAttributedString(string: FormulaToken.restore(label, formulas), attributes: inner))
            default:
                result.append(inline(child, attributes: attributes, splitsDisplay: splitsDisplay))
            }
        }
        flush()
        return result
    }

    private func inlineFormula(_ formula: Formula, _ attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let font = attributes[.font] as? NSFont ?? MarkdownStyle.body
        let size = (font.pointSize * MarkdownStyle.mathSize / MarkdownStyle.body.pointSize).rounded()
        var attributes = attributes
        guard let rendered = MathRenderer.render(formula, isDisplay: false, fontSize: size) else {
            attributes[.font] = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
            attributes[.inlineCode] = true
            return NSAttributedString(string: formula.source.replacing("\n", with: "\u{2028}"), attributes: attributes)
        }
        let attachment = NSTextAttachment()
        attachment.attachmentCell = FormulaCell(rendered)
        attributes[.attachment] = attachment
        attributes[.copyText] = formula.source
        return NSAttributedString(string: "\u{FFFC}", attributes: attributes)
    }

    private static func trimmed(_ text: NSAttributedString) -> NSMutableAttributedString {
        let string = text.string as NSString, blank = CharacterSet.whitespacesAndNewlines.inverted
        let first = string.rangeOfCharacter(from: blank)
        guard first.location != NSNotFound else { return NSMutableAttributedString() }
        let last = string.rangeOfCharacter(from: blank, options: .backwards)
        return NSMutableAttributedString(attributedString: text.attributedSubstring(from: NSRange(location: first.location, length: NSMaxRange(last) - first.location)))
    }
}

extension NSFont {
    fileprivate func keepingItalic(of font: NSFont) -> NSFont {
        guard font.fontDescriptor.symbolicTraits.contains(.italic) else { return self }
        return NSFontManager.shared.convert(self, toHaveTrait: .italicFontMask)
    }
}

extension NSAttributedString {
    /// The text as it should be copied: formulas as LaTeX, line separators as line breaks.
    var copyText: String {
        var result = ""
        enumerateAttribute(.copyText, in: NSRange(location: 0, length: length)) { value, range, _ in
            result += value as? String ?? attributedSubstring(from: range).string
        }
        return result.replacing("\u{2028}", with: "\n").replacing("\u{FFFC}", with: "")
    }
}

/// Draws a formula on the baseline of the surrounding text, scaled down when it is wider than the line.
final class FormulaCell: NSTextAttachmentCell {
    private let formula: RenderedFormula

    init(_ formula: RenderedFormula) {
        self.formula = formula
        super.init(imageCell: nil)
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("Not supported") }

    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect, glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        let style = textContainer.layoutManager?.textStorage?.attribute(.paragraphStyle, at: charIndex, effectiveRange: nil) as? NSParagraphStyle
        let available = max(20, min(textContainer.size.width, lineFrag.width) - (style?.headIndent ?? 0) - 1)
        let scale = min(1, available / formula.size.width)
        // The padding around the image is for overhanging glyphs and should not push lines apart.
        let inset = MathRenderer.inset(MarkdownStyle.mathSize) * scale
        return NSRect(x: 0, y: inset - formula.baseline * scale, width: formula.size.width * scale, height: formula.size.height * scale - 2 * inset)
    }

    override nonisolated func cellBaselineOffset() -> NSPoint { .zero }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let image = formula.image(for: controlView?.effectiveAppearance ?? NSAppearance.currentDrawing())
        let scale = cellFrame.width / formula.size.width
        let inset = MathRenderer.inset(MarkdownStyle.mathSize) * scale
        image.draw(in: cellFrame.insetBy(dx: 0, dy: -inset), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }
}

/// The box in front of a task.
final class CheckboxCell: NSTextAttachmentCell {
    private let isChecked: Bool

    init(isChecked: Bool) {
        self.isChecked = isChecked
        super.init(imageCell: nil)
    }

    @available(*, unavailable) required init(coder: NSCoder) { fatalError("Not supported") }

    override nonisolated func cellSize() -> NSSize { NSSize(width: 13, height: 13) }
    override nonisolated func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -2) }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let style = NSImage.SymbolConfiguration(pointSize: 12, weight: .regular).applying(.init(hierarchicalColor: .secondaryLabelColor))
        guard let image = NSImage(systemSymbolName: isChecked ? "checkmark.square" : "square", accessibilityDescription: nil)?.withSymbolConfiguration(style) else { return }
        let size = image.size
        image.draw(in: NSRect(x: cellFrame.midX - size.width / 2, y: cellFrame.midY - size.height / 2, width: size.width, height: size.height), from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int, layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }
}

/// Finds web addresses and page references in plain text.
@MainActor
enum LinkFinder {
    static let pageScheme = "scholarlens-page"

    private static let pattern = try! NSRegularExpression(pattern: #"""
        (?<url>\b(?:https?://|www\.)[^\s<>\u2028]+)
        | (?<mail>\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b)
        | \[?(?<![\p{L}\p{N}_.])(?:(?:pages?|slides?)\s*|pp?\.\s*)(?<page>\d{1,5})(?![\p{L}\p{N}])(?:\s?[-–—]\s?\d{1,5}(?!\d))?\]?
        """#, options: [.caseInsensitive, .allowCommentsAndWhitespace])

    static func webURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespaces)), let scheme = url.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https": return url.host()?.isEmpty == false ? url : nil
        case "mailto": return url
        default: return nil
        }
    }

    static func page(_ url: URL) -> Int? {
        guard url.scheme == pageScheme else { return nil }
        return Int(url.absoluteString.dropFirst(pageScheme.count + 1).prefix { $0 != "#" })
    }

    /// The document a page link belongs to. Nil for the only one there is.
    static func document(_ url: URL) -> String? {
        // `URL.fragment` is nil for addresses without slashes.
        guard url.scheme == pageScheme, let mark = url.absoluteString.firstIndex(of: "#") else { return nil }
        return url.absoluteString[mark...].dropFirst().removingPercentEncoding
    }

    static func url(page: Int, document: String) -> URL? {
        document.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "\(pageScheme):\(page)#\($0)") }
    }

    /// `pageCount` is nil inside links, where nothing further is linked.
    static func linked(_ text: String, attributes: [NSAttributedString.Key: Any], pageCount: Int?) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: attributes)
        guard let pageCount, text.utf8.contains(where: { $0.isDigit || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "@") || $0 == .colon }) else { return result }
        let string = text as NSString
        for match in pattern.matches(in: text, range: NSRange(location: 0, length: string.length)) {
            var range = match.range, url: URL?
            if match.range(withName: "url").location != NSNotFound {
                range.length = (trimmedAddress(string.substring(with: range)) as NSString).length
                let address = string.substring(with: range)
                url = webURL(address.lowercased().hasPrefix("www.") ? "http://" + address : address)
            } else if match.range(withName: "mail").location != NSNotFound {
                url = webURL("mailto:" + string.substring(with: range))
            } else if let page = Int(string.substring(with: match.range(withName: "page"))), page >= 1, page <= pageCount {
                let isBracketed = (string.substring(with: range).first == "[", string.substring(with: range).last == "]")
                if isBracketed == (true, false) { range.location += 1; range.length -= 1 }
                if isBracketed == (false, true) { range.length -= 1 }
                url = URL(string: "\(pageScheme):\(page)")
                result.addAttribute(.toolTip, value: "Go to page \(page)", range: range)
            }
            if let url { result.addAttribute(.link, value: url, range: range) }
        }
        return result
    }

    /// Leaves out punctuation that ends the sentence rather than the address.
    private static func trimmedAddress(_ text: String) -> String {
        var text = text[...]
        while let last = text.last {
            if ".,;:!?'\"*_~]}".contains(last) { text.removeLast(); continue }
            if last == ")", text.count(where: { $0 == ")" }) > text.count(where: { $0 == "(" }) { text.removeLast(); continue }
            break
        }
        return String(text)
    }
}
