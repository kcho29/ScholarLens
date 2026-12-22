import Foundation

/// A rectangle in percent (0–100) of the page box, origin at the top left.
/// This is the web app's coordinate system, kept so imported annotations line up.
/// PDFKit uses points from the bottom left: convert at the view boundary.
public struct PercentRect: Codable, Sendable, Hashable {
    public var x, y, width, height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// The part of a passage that falls on one page.
public struct PageRects: Codable, Sendable, Hashable {
    /// 1-based.
    public var page: Int
    public var rects: [PercentRect]

    public init(page: Int, rects: [PercentRect]) {
        self.page = page
        self.rects = rects
    }
}

public enum HighlightColor: String, Codable, Sendable, CaseIterable {
    case yellow, green, blue, pink
}

public enum AssistantAction: String, Codable, Sendable, CaseIterable {
    case define, explain
    case crossReference = "cross-reference"
}

/// Anything the reader attaches to a document. The web app calls these "marginalia".
public struct Annotation: Identifiable, Codable, Sendable, Hashable {
    public enum Kind: Codable, Sendable, Hashable {
        case highlight
        case comment
        /// A thread with the assistant about the selected passage.
        case assistant(AssistantAction)
        /// A free-floating note; `frame` positions it on the page.
        case textBox
    }

    public var id: String
    public var kind: Kind
    /// 1-based.
    public var page: Int
    public var text: String
    /// About 100 characters of page text just before the passage. Tells repeated words apart, so that
    /// Spoiler Guard stops at the right one.
    public var before: String?
    public var rects: [PercentRect]
    /// The rest of a passage that runs past `page`. nil when it does not, and in older data.
    public var continuation: [PageRects]?
    public var frame: PercentRect?
    public var color: HighlightColor
    public var note: String
    /// The reader's own question, sent with `.explain`.
    public var prompt: String?
    public var messages: [ChatMessage]
    public var createdAt: Date

    public init(id: String = "margin-" + UUID().uuidString, kind: Kind, page: Int, text: String = "", before: String? = nil, rects: [PercentRect] = [], continuation: [PageRects]? = nil, frame: PercentRect? = nil, color: HighlightColor = .yellow, note: String = "", prompt: String? = nil, messages: [ChatMessage] = [], createdAt: Date = .now) {
        self.id = id
        self.kind = kind
        self.page = page
        self.text = text
        self.before = before
        self.rects = rects
        self.continuation = continuation
        self.frame = frame
        self.color = color
        self.note = note
        self.prompt = prompt
        self.messages = messages
        self.createdAt = createdAt
    }
}
