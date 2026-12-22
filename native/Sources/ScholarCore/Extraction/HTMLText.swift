import Foundation
import libxml2

/// The text a reader sees in an HTML page: no scripts, styles, hidden elements or markup.
public enum HTMLText {
    public static func visibleText(_ html: String) -> String {
        let options = HTML_PARSE_RECOVER.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue | HTML_PARSE_NONET.rawValue | HTML_PARSE_COMPACT.rawValue | XML_PARSE_HUGE.rawValue
        // A zero byte would end the C string early.
        let bytes = Array(html.utf8.lazy.filter { $0 != 0 })
        guard !bytes.isEmpty, bytes.count <= Int(Int32.max) else { return "" }
        let document = bytes.withUnsafeBytes { buffer in
            htmlReadMemory(buffer.bindMemory(to: CChar.self).baseAddress, Int32(buffer.count), nil, "UTF-8", Int32(options))
        }
        guard let document else { return "" }
        defer { xmlFreeDoc(document) }
        var writer = Writer()
        write(xmlDocGetRootElement(document), to: &writer)
        return writer.text.trimmedLikeWeb
    }

    /// Walks the tree with links rather than recursion, so deeply nested pages cannot exhaust the stack.
    private static func write(_ root: xmlNodePtr?, to writer: inout Writer) {
        guard let root else { return }
        var node = root
        while true {
            var descend = false
            switch node.pointee.type {
            case XML_TEXT_NODE, XML_CDATA_SECTION_NODE:
                if let content = node.pointee.content { writer.add(String(cString: content)) }
            case XML_ELEMENT_NODE:
                descend = open(node, &writer)
            default: break
            }
            if descend, let child = node.pointee.children {
                node = child
                continue
            }
            if descend { close(node, &writer) }
            while node.pointee.next == nil || node == root {
                guard node != root, let parent = node.pointee.parent else { return }
                node = parent
                close(node, &writer)
            }
            node = node.pointee.next
        }
    }

    /// Returns false when the element and everything in it is invisible.
    private static func open(_ node: xmlNodePtr, _ writer: inout Writer) -> Bool {
        let name = String(cString: node.pointee.name)
        // Some pages hide everything until their script has run.
        let isPage = name == "body" || name == "html"
        if skipped.contains(name) || (!isPage && attribute("hidden", of: node) != nil) { return false }
        if !isPage, let style = attribute("style", of: node)?.lowercased().filter({ !$0.isWhitespace }),
           style.contains("display:none") || style.contains("visibility:hidden") { return false }
        switch name {
        case "br": writer.lineBreak()
        case "pre": writer.block(); writer.preformatted += 1
        case "td", "th": writer.space()
        case "li", "tr", "dt", "dd": writer.newLine()
        case _ where blocks.contains(name): writer.block()
        default: break
        }
        return true
    }

    private static func close(_ node: xmlNodePtr, _ writer: inout Writer) {
        let name = String(cString: node.pointee.name)
        if name == "pre" { writer.preformatted -= 1 }
        if blocks.contains(name) { writer.block() }
    }

    private static func attribute(_ name: String, of node: xmlNodePtr) -> String? {
        guard let value = xmlGetProp(node, name) else { return nil }
        defer { free(value) } // libxml2's `xmlFree` is `free` unless a program replaces it, and Swift 6 cannot call that global.
        return String(cString: value)
    }

    private static let skipped: Set = ["head", "script", "style", "template", "noscript", "svg", "iframe", "object", "audio", "video", "canvas"]
    private static let blocks: Set = [
        "address", "article", "aside", "blockquote", "body", "details", "dialog", "div", "dl", "fieldset", "figcaption", "figure", "footer",
        "form", "h1", "h2", "h3", "h4", "h5", "h6", "header", "hr", "main", "nav", "ol", "p", "pre", "section", "summary", "table", "ul",
    ]

    /// Collapses whitespace the way a browser does.
    private struct Writer {
        private(set) var text = ""
        var preformatted = 0
        private var needsSpace = false
        private var newlines = 0

        mutating func add(_ string: String) {
            if preformatted > 0 {
                flush()
                text += string
                return
            }
            for scalar in string.unicodeScalars {
                if scalar == " " || ("\t"..."\r").contains(scalar) {
                    needsSpace = true
                } else {
                    flush()
                    text.unicodeScalars.append(scalar)
                }
            }
        }
        mutating func space() { needsSpace = true }
        mutating func lineBreak() { newlines += 1 }
        mutating func newLine() { newlines = max(newlines, 1) }
        mutating func block() { newlines = max(newlines, 2) }

        private mutating func flush() {
            if !text.isEmpty {
                if newlines > 0 {
                    text += newlines == 1 ? "\n" : "\n\n"
                } else if needsSpace {
                    text += " "
                }
            }
            newlines = 0
            needsSpace = false
        }
    }
}
