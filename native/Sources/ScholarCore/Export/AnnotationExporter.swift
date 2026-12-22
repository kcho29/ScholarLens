import Foundation

/// Writes a document's annotations and assistant threads as Markdown, page by page in reading order.
public enum AnnotationExporter {
    /// `text` settles the order on pages with columns, where position alone would interleave them.
    public static func markdown(for document: Document, annotations: [Annotation], text: DocumentText? = nil) -> String {
        var blocks = ["# " + escaped(oneLine(document.name))]
        if let source = document.article?.url { blocks.append("<\(source)>") }

        let sorted = inReadingOrder(annotations, text: text)
        if sorted.isEmpty { blocks.append("No annotations.") }
        var page: Int?
        for annotation in sorted {
            if annotation.page != page {
                page = annotation.page
                blocks.append("## Page \(annotation.page)")
            }
            blocks.append(contentsOf: self.blocks(for: annotation))
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    public static func inReadingOrder(_ annotations: [Annotation], text: DocumentText? = nil) -> [Annotation] {
        let pageText = Dictionary((text?.pages ?? []).map { ($0.number, $0.text) }, uniquingKeysWith: { first, _ in first })
        return Dictionary(grouping: annotations, by: \.page).sorted { $0.key < $1.key }.flatMap { page, items in
            order(items, pageText: pageText[page].map(squashed))
        }
    }

    // MARK: Order within a page

    private static func order(_ items: [Annotation], pageText: String?) -> [Annotation] {
        var placed: [(item: Annotation, offset: Int)] = []
        var loose: [Annotation] = []
        for item in items {
            if let pageText, let offset = offset(of: item, in: pageText) {
                placed.append((item, offset))
            } else {
                loose.append(item)
            }
        }
        placed.sort { ($0.offset, $0.item.createdAt) < ($1.offset, $1.item.createdAt) }
        var result = placed.map(\.item)
        // Anything the text cannot place goes after the last passage that starts above it.
        for item in loose.sorted(by: isAbove) {
            let index = result.lastIndex { !isAbove(item, $0) }.map { $0 + 1 } ?? 0
            result.insert(item, at: index)
        }
        return result
    }

    private static func offset(of item: Annotation, in pageText: String) -> Int? {
        if let offset = uniqueOffset(of: squashed(item.text), in: pageText) { return offset }
        // A word that occurs often is placed by what stands before it.
        guard let before = item.before, !before.isEmpty, !item.text.isEmpty else { return nil }
        return uniqueOffset(of: squashed(before + item.text), in: pageText).map { $0 + squashed(before).count }
    }

    /// nil when the passage is missing or appears more than once, since then the position is a guess.
    private static func uniqueOffset(of passage: String, in text: String) -> Int? {
        guard !passage.isEmpty, let first = text.range(of: passage),
              text.range(of: passage, range: text.index(after: first.lowerBound)..<text.endIndex) == nil
        else { return nil }
        return text.distance(from: text.startIndex, to: first.lowerBound)
    }

    private static func isAbove(_ a: Annotation, _ b: Annotation) -> Bool {
        let (p, q) = (corner(of: a), corner(of: b))
        // Rows are bucketed, not compared with a tolerance, so the ordering stays transitive.
        return (Int(p.y.rounded()), p.x, a.createdAt) < (Int(q.y.rounded()), q.x, b.createdAt)
    }

    private static func corner(of annotation: Annotation) -> (x: Double, y: Double) {
        let first = annotation.rects.min { ($0.y, $0.x) < ($1.y, $1.x) } ?? annotation.frame
        return (first?.x ?? 0, first?.y ?? 0)
    }

    // MARK: Formatting

    private static func blocks(for annotation: Annotation) -> [String] {
        var blocks = ["**\(title(of: annotation))**"]
        let passage = annotation.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !passage.isEmpty { blocks.append(quoted(passage)) }
        let note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !note.isEmpty { blocks.append(lines(of: note).map(escaped).joined(separator: "  \n")) }
        if let prompt = annotation.prompt, !prompt.isEmpty { blocks.append("**Question:** " + escaped(oneLine(prompt))) }
        for message in annotation.messages where !message.isHidden {
            let content = closingFence(message.content.trimmingCharacters(in: .whitespacesAndNewlines))
            guard !content.isEmpty else { continue }
            blocks.append(message.role == .user ? "**You:**" : "**Assistant:**")
            blocks.append(content)
        }
        return blocks
    }

    private static func title(of annotation: Annotation) -> String {
        switch annotation.kind {
        case .highlight: "Highlight (\(annotation.color.rawValue))"
        case .comment: "Comment"
        case .textBox: "Note"
        case .assistant(.define): "Definition"
        case .assistant(.explain): "Explanation"
        case .assistant(.crossReference): "Cross-reference"
        }
    }

    private static func quoted(_ text: String) -> String {
        lines(of: text).map { $0.isEmpty ? ">" : "> " + escaped($0) }.joined(separator: "\n")
    }

    /// Splits on every line ending: PDF text often carries carriage returns.
    private static func lines(of text: String) -> [String] {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func oneLine(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func squashed(_ text: String) -> String { oneLine(text) }

    /// Keeps passages and notes literal: an asterisk in a formula is not emphasis.
    private static func escaped(_ line: String) -> String {
        var result = ""
        for character in line {
            if #"\`*_[]<>|~$"#.contains(character) { result.append("\\") }
            result.append(character)
        }
        guard let first = result.first else { return result }
        if "#+-=".contains(first) { return "\\" + result }
        // "1. " or "1) " at the start would become a list.
        let digits = result.prefix(while: \.isNumber)
        if !digits.isEmpty, let mark = result[digits.endIndex...].first, ".)".contains(mark) {
            return digits + "\\" + result[digits.endIndex...]
        }
        return result
    }

    /// A reply cut off inside a code block would swallow the rest of the file.
    private static func closingFence(_ text: String) -> String {
        var open: String?
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let mark = trimmed.first, mark == "`" || mark == "~" else { continue }
            let run = String(trimmed.prefix { $0 == mark })
            guard run.count >= 3 else { continue }
            if let current = open {
                if run.hasPrefix(current), run.count == trimmed.count { open = nil }
            } else {
                open = run
            }
        }
        return open.map { text + "\n" + $0 } ?? text
    }
}
