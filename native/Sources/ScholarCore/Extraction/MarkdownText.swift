import Foundation

/// Markdown as it reads on screen: without marks and link addresses, one blank line between blocks.
/// Formulas keep their LaTeX.
public enum MarkdownText {
    public static func visibleText(_ markdown: String) -> String {
        let (protected, formulas) = protectFormulas(in: markdown)
        let options = AttributedString.MarkdownParsingOptions(allowsExtendedAttributes: false, interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: protected, options: options) else { return markdown }

        var text = ""
        var previous: PresentationIntent?
        for run in parsed.runs {
            let content = String(parsed[run.range].characters)
            let isBreak = run.inlinePresentationIntent.map { $0.contains(.lineBreak) || $0.contains(.softBreak) } ?? false
            if !text.isEmpty, run.presentationIntent != previous {
                if text.hasSuffix("\n") { text.removeLast() } // Code blocks end with a line break of their own.
                text += separator(from: previous, to: run.presentationIntent)
            }
            // Raw HTML is not shown, as in the reader.
            if let inline = run.inlinePresentationIntent, inline.contains(.blockHTML) || inline.contains(.inlineHTML) {
                text += inline.contains(.blockHTML) ? HTMLText.visibleText(content) : ""
            } else {
                text += isBreak && run.inlinePresentationIntent?.contains(.softBreak) == true ? " " : content
            }
            previous = run.presentationIntent
        }
        for (index, formula) in formulas.enumerated().reversed() { text = text.replacingOccurrences(of: placeholder(index), with: formula) }
        return text.trimmedLikeWeb
    }

    private static func separator(from previous: PresentationIntent?, to next: PresentationIntent?) -> String {
        guard let previous, let next else { return "\n\n" }
        let shared = Set(previous.components.map(\.identity)).intersection(next.components.map(\.identity))
        for component in next.components where shared.contains(component.identity) {
            switch component.kind {
            case .tableRow, .tableHeaderRow: return " | "
            case .table, .orderedList, .unorderedList: return "\n"
            default: continue
            }
        }
        return "\n\n"
    }

    /// Markdown would read "_" and "\" inside formulas as its own marks.
    private static func protectFormulas(in markdown: String) -> (text: String, formulas: [String]) {
        let pattern = #"```[\s\S]*?(?:```|\z)|`[^`\n]+`|(\$\$[\s\S]+?\$\$|\\\[[\s\S]+?\\\]|\\\([\s\S]+?\\\)|\$(?!\s)[^$\n]+?(?<!\s)\$(?![0-9]))"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return (markdown, []) }
        var formulas: [String] = []
        var result = ""
        var position = markdown.startIndex
        for match in expression.matches(in: markdown, range: NSRange(markdown.startIndex..., in: markdown)) {
            guard let range = Range(match.range(at: 1), in: markdown) else { continue }
            result += markdown[position..<range.lowerBound] + placeholder(formulas.count)
            formulas.append(String(markdown[range]))
            position = range.upperBound
        }
        return (result + markdown[position...], formulas)
    }

    /// Private-use characters, which no document contains, so the parser leaves them alone.
    private static func placeholder(_ index: Int) -> String { "\u{F8F0}\(index)\u{F8F1}" }
}
