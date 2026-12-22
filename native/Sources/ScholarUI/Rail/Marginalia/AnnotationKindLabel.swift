import ScholarCore
import SwiftUI

extension Annotation.Kind {
    var title: String {
        switch self {
        case .highlight: "Highlight"
        case .comment: "Note"
        case .textBox: "Margin note"
        case .assistant(.define): "Define"
        case .assistant(.explain): "Explain"
        case .assistant(.crossReference): "Cross-reference"
        }
    }

    var symbol: String {
        switch self {
        case .highlight: "highlighter"
        case .comment: "pencil"
        case .textBox: "note.text"
        case .assistant: "bubble.left"
        }
    }
}

extension Annotation {
    var passage: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The colour of the mark on the page. Nil for a note, which has none.
    var markColor: Color? {
        switch kind {
        case .highlight, .comment: Color(nsColor: HighlightPalette.fill(color))
        case .assistant: Color(nsColor: HighlightPalette.threadFill(active: true))
        case .textBox: nil
        }
    }
}
