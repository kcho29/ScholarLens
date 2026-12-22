import Foundation

/// Collects the text and picture references of one slide or notes page.
final class SlideReader: NSObject, XMLParserDelegate {
    private(set) var paragraphs: [String] = []
    private(set) var imageIDs: [String] = []
    private(set) var titleParts: [String] = []

    /// Notes pages repeat the slide number, date, header and footer. None of that is a note.
    private let skipsPageFurniture: Bool
    private var placeholder: String?
    private var paragraph: String?
    private var isInText = false
    /// Counts of what was found before each open `AlternateContent`.
    private var alternates: [Int] = []
    /// Depth inside an element being skipped. 0 when reading.
    private var skipDepth = 0

    private var foundCount: Int { paragraphs.count + imageIDs.count }

    init(isNotes: Bool = false) { skipsPageFurniture = isNotes }

    /// False when nothing could be read because the XML is broken.
    func read(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = self
        return parser.parse() || foundCount > 0
    }

    private static func isDrawing(_ uri: String?) -> Bool {
        guard let uri else { return false }
        return uri.contains("/drawingml/") && uri.hasSuffix("/main")
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI uri: String?, qualifiedName: String?, attributes: [String: String]) {
        if skipDepth > 0 {
            skipDepth += 1
            return
        }
        switch name {
        case "sp", "pic", "graphicFrame", "cxnSp": placeholder = nil
        case "ph": placeholder = attributes["type"] ?? "body"
        case "AlternateContent": alternates.append(foundCount)
        case "Fallback":
            // The fallback repeats the preferred content for older apps, so use it only when that had nothing for us.
            if let before = alternates.last, foundCount > before || paragraph?.isEmpty == false { skipDepth = 1 }
        case "p" where Self.isDrawing(uri): paragraph = ""
        case "fld" where Self.isDrawing(uri) && attributes["type"] == "slidenum": skipDepth = 1
        case "br" where Self.isDrawing(uri), "tab" where Self.isDrawing(uri): paragraph?.append(" ")
        // `m:t` is the text of an equation.
        case "t" where Self.isDrawing(uri) || uri?.hasSuffix("/math") == true: isInText = true
        case "blip" where Self.isDrawing(uri):
            if let id = attributes.first(where: { $0.key == "embed" || $0.key.hasSuffix(":embed") })?.value, !id.isEmpty, !imageIDs.contains(id) {
                imageIDs.append(id)
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if isInText, skipDepth == 0 { paragraph?.append(string) }
    }

    func parser(_ parser: XMLParser, foundCDATA block: Data) {
        self.parser(parser, foundCharacters: String(decoding: block, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI uri: String?, qualifiedName: String?) {
        if skipDepth > 0 {
            skipDepth -= 1
            return
        }
        switch name {
        case "t": isInText = false
        case "AlternateContent": _ = alternates.popLast()
        case "p" where Self.isDrawing(uri): finishParagraph()
        default: break
        }
    }

    private func finishParagraph() {
        defer { paragraph = nil }
        let text = (paragraph ?? "").collapsingWhitespace
        guard !text.isEmpty else { return }
        if skipsPageFurniture, let placeholder, ["sldNum", "dt", "hdr", "ftr"].contains(placeholder) { return }
        paragraphs.append(text)
        if placeholder == "title" || placeholder == "ctrTitle" { titleParts.append(text) }
    }
}

/// The slide order in `presentation.xml`, as relationship ids.
final class SlideOrderReader: NSObject, XMLParserDelegate {
    private var ids: [String] = []

    static func ids(in data: Data) -> [String] {
        let reader = SlideOrderReader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.delegate = reader
        parser.parse()
        return reader.ids
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String]) {
        // A plain `id` is PowerPoint's own number; the prefixed one is the relationship.
        guard name == "sldId", let id = attributes.first(where: { $0.key.hasSuffix(":id") })?.value else { return }
        ids.append(id)
    }
}

extension String {
    var collapsingWhitespace: String { split(whereSeparator: \.isWhitespace).joined(separator: " ") }
}
