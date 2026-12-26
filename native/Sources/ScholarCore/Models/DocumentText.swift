import Foundation

/// Every format is normalised to pages, so context building never depends on the format.
public struct DocumentText: Codable, Sendable, Hashable {
    public struct Page: Codable, Sendable, Hashable {
        /// 1-based.
        public var number: Int
        public var text: String
        public init(number: Int, text: String) {
            self.number = number
            self.text = text
        }
    }

    public var pages: [Page]
    public init(pages: [Page]) { self.pages = pages }
    public var fullText: String { pages.map(\.text).joined(separator: "\n\n") }
}

public struct DocumentSection: Codable, Sendable, Hashable {
    public var title: String
    public var startPage: Int
    public var endPage: Int
    public var level: Int
    /// True when guessed from headings rather than read from the PDF outline.
    public var isHeuristic: Bool
    /// Distance from the top of the displayed page, in percent. Only present for a precise PDF destination.
    public var startOffset: Double?
    public init(title: String, startPage: Int, endPage: Int, level: Int, isHeuristic: Bool = false) {
        self.title = title
        self.startPage = startPage
        self.endPage = endPage
        self.level = level
        self.isHeuristic = isHeuristic
    }

    /// Text of the section before this one is above it on the same page. A heading at the top of a page
    /// still sits below the margin, so a small offset does not count.
    public var startsPartwayDownPage: Bool { (startOffset ?? 0) > 20 }
}

public struct ExtractedDocument: Sendable {
    public var text: DocumentText
    public var sections: [DocumentSection]
    public init(text: DocumentText, sections: [DocumentSection] = []) {
        self.text = text
        self.sections = sections
    }
}
