import Foundation
import Markdown
import ScholarCore

/// Turns a Markdown file into HTML with a place for each formula. Markup in the file itself is never passed on: only
/// its text is shown, which is also what the assistant reads.
struct ArticleMarkdown {
    private(set) var html = ""
    private(set) var formulas: [Formula] = []

    private var source: [Formula] = []
    private var indices: [String: Int] = [:]
    private var anchors: [String: Int] = [:]
    private var depth = 0

    /// Parsing and walking are recursive, and a hostile file can be nested thousands of levels deep, so this runs on a
    /// thread with room for it.
    static func convert(_ markdown: String) async -> (html: String, formulas: [Formula]) {
        await withCheckedContinuation { continuation in
            let thread = Thread {
                continuation.resume(returning: autoreleasepool {
                    let converted = ArticleMarkdown(markdown)
                    return (converted.html, converted.formulas)
                })
            }
            thread.stackSize = 512 << 20
            thread.qualityOfService = .userInitiated
            thread.start()
        }
    }

    private init(_ markdown: String) {
        let bytes = Array(markdown.utf8)
        let (text, found) = FormulaToken.protect(bytes, range: 0..<bytes.count, scan: MarkdownScan(bytes, isComplete: true))
        source = found
        blocks(Document(parsing: QuoteDepth.limited(text), options: [.disableSmartOpts, .disableSourcePosOpts]))
    }

    // MARK: Blocks

    private mutating func blocks(_ parent: any Markup) {
        for child in parent.children { block(child) }
    }

    private mutating func wrap(_ tag: String, _ attributes: String = "", _ content: (inout Self) -> Void) {
        html += "<\(tag)\(attributes)>"
        content(&self)
        html += "</\(tag)>"
    }

    private mutating func block(_ markup: any Markup) {
        depth += 1
        defer { depth -= 1 }
        // The page gives up at 512 levels, and nobody can read half that.
        if depth > 100 { return inlines(markup) }
        switch markup {
        case let heading as Heading:
            let id = anchor(for: heading.plainText)
            wrap("h\(heading.level)", " id=\"\(Self.escaped(id))\"") { $0.inlines(heading) }
        case is Paragraph:
            wrap("p") { $0.inlines(markup) }
        case let list as UnorderedList:
            wrap("ul") { for item in list.listItems { $0.item(item) } }
        case let list as OrderedList:
            wrap("ol", " start=\"\(list.startIndex)\"") { for item in list.listItems { $0.item(item) } }
        case is BlockQuote:
            wrap("blockquote") { $0.blocks(markup) }
        case let code as CodeBlock:
            let text = Self.escaped(FormulaToken.restore(code.code, source))
            wrap("pre") { $0.wrap("code") { $0.html += text } }
        case let table as Table:
            self.table(table)
        case let block as HTMLBlock:
            let text = HTMLText.visibleText(FormulaToken.restore(block.rawHTML, source))
            for paragraph in text.components(separatedBy: "\n\n") where !paragraph.isEmpty {
                wrap("p") { $0.html += Self.escaped(paragraph).replacing("\n", with: "<br>") }
            }
        case is ThematicBreak:
            html += "<hr>"
        default:
            if markup is any InlineMarkup { inline(markup) } else { blocks(markup) }
        }
    }

    private mutating func item(_ item: ListItem) {
        let state = item.checkbox.map { $0 == .checked ? " class=\"done\"" : " class=\"todo\"" } ?? ""
        wrap("li", state) { $0.blocks(item) }
    }

    private mutating func table(_ table: Table) {
        func attributes(_ column: Int, _ cell: Table.Cell) -> String {
            let alignment = table.columnAlignments.indices.contains(column) ? table.columnAlignments[column] : nil
            let look = switch alignment {
            case .center: " class=\"center\""
            case .right: " class=\"right\""
            default: ""
            }
            return look + (cell.colspan > 1 ? " colspan=\"\(cell.colspan)\"" : "")
        }
        func row(_ cells: some Sequence<Table.Cell>, _ tag: String, _ writer: inout Self) {
            writer.wrap("tr") {
                for (column, cell) in cells.enumerated() where cell.colspan > 0 {
                    $0.wrap(tag, attributes(column, cell)) {
                        // The parser reads "^" as a cell merged with the one above. Here it is just text.
                        if cell.rowspan == 0 { $0.html += "^" } else { $0.inlines(cell) }
                    }
                }
            }
        }
        wrap("table") {
            $0.wrap("thead") { row(table.head.cells, "th", &$0) }
            $0.wrap("tbody") { for line in table.body.rows { row(line.cells, "td", &$0) } }
        }
    }

    // MARK: Inline

    private mutating func inlines(_ parent: any Markup) {
        var pending = ""
        for child in parent.children {
            if let text = child as? Markdown.Text { pending += text.string; continue }
            text(pending)
            pending = ""
            inline(child)
        }
        text(pending)
    }

    private mutating func inline(_ markup: any Markup) {
        depth += 1
        defer { depth -= 1 }
        if depth > 200 {
            if let plain = markup as? any PlainTextConvertibleMarkup { text(plain.plainText) }
            return
        }
        switch markup {
        case let text as Markdown.Text: self.text(text.string)
        case is SoftBreak: html += "\n"
        case is LineBreak: html += "<br>"
        case is Emphasis: wrap("em") { $0.inlines(markup) }
        case is Strong: wrap("strong") { $0.inlines(markup) }
        case is Strikethrough: wrap("s") { $0.inlines(markup) }
        case let code as InlineCode:
            let text = Self.escaped(FormulaToken.restore(code.code, source))
            wrap("code") { $0.html += text }
        case let tag as InlineHTML:
            if tag.rawHTML.lowercased().hasPrefix("<br") { html += "<br>" }
        case let link as Markdown.Link:
            guard let address = Self.address(FormulaToken.restore(link.destination ?? "", source)) else { return inlines(link) }
            wrap("a", " href=\"\(Self.escaped(address))\"") { $0.inlines(link) }
        case let image as Markdown.Image:
            picture(image)
        default:
            inlines(markup)
        }
    }

    /// Pictures inside the file are shown. Others are links, as in chat: loading them would tell their host what is
    /// being read, and the web app never did.
    private mutating func picture(_ image: Markdown.Image) {
        let address = FormulaToken.restore(image.source ?? "", source), label = FormulaToken.restore(image.plainText, source)
        if address.lowercased().hasPrefix("data:image/") {
            html += "<img src=\"\(Self.escaped(address))\" alt=\"\(Self.escaped(label))\">"
            return
        }
        let name = Self.escaped(label.isEmpty ? address : label)
        if let link = Self.address(address), !link.hasPrefix("#") { html += "<a href=\"\(Self.escaped(link))\">\(name)</a>" } else { html += name }
    }

    private mutating func text(_ text: String) {
        guard !text.isEmpty else { return }
        for part in FormulaToken.split(text, source) {
            switch part {
            case .text(let text): linked(text)
            case .formula(let formula):
                let key = "\(formula.isDisplay)|\(formula.source)"
                let index = indices[key] ?? formulas.count
                if index == formulas.count {
                    indices[key] = index
                    formulas.append(formula)
                }
                html += "<span class=\"math\(formula.isDisplay ? " display" : "")\" data-formula=\"\(index)\"></span>"
            }
        }
    }

    /// Addresses written out in the text work as links.
    private mutating func linked(_ text: String) {
        guard text.contains("://") else { return html += Self.escaped(text) }
        var position = text.startIndex
        for match in text.matches(of: #/\bhttps?:\/\/[^\s<>]+/#.ignoresCase()) {
            var address = text[match.range]
            while let last = address.last, ".,;:!?'\"*_~]}".contains(last) || (last == ")" && address.count(where: { $0 == ")" }) > address.count(where: { $0 == "(" })) {
                address.removeLast()
            }
            guard let link = Self.address(String(address)) else { continue }
            html += Self.escaped(String(text[position..<address.startIndex])) + "<a href=\"\(Self.escaped(link))\">\(Self.escaped(String(address)))</a>"
            position = address.endIndex
        }
        html += Self.escaped(String(text[position...]))
    }

    /// Web and mail addresses, and places in this file. The page checks them again.
    private static func address(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { return text }
        guard let scheme = URL(string: text)?.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return nil }
        return text
    }

    /// The names that GitHub gives to headings, which is what links in Markdown files refer to.
    private mutating func anchor(for title: String) -> String {
        let kept = title.lowercased().unicodeScalars.filter { $0.properties.isAlphabetic || $0.properties.numericType != nil || "-_ ".unicodeScalars.contains($0) }
        let name = String(String.UnicodeScalarView(kept)).replacing(" ", with: "-")
        let count = anchors[name, default: 0]
        anchors[name] = count + 1
        return count == 0 ? name : "\(name)-\(count)"
    }

    private static func escaped(_ text: String) -> String {
        guard text.utf8.contains(where: { $0 == UInt8(ascii: "&") || $0 == UInt8(ascii: "<") || $0 == UInt8(ascii: ">") || $0 == UInt8(ascii: "\"") }) else { return text }
        return text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
    }
}
