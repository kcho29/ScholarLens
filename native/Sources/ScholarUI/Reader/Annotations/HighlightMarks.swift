import AppKit
import ScholarCore

extension HighlightColor {
    var label: String { rawValue.capitalized }
}

/// The web app's highlight colours. They are multiplied with the page, so text stays black on them.
enum HighlightPalette {
    static func fill(_ color: HighlightColor, active: Bool = false) -> NSColor {
        switch (color, active) {
        case (.yellow, false): rgb(255, 235, 59)
        case (.yellow, true): rgb(255, 215, 0)
        case (.green, false): rgb(129, 199, 132)
        case (.green, true): rgb(76, 175, 80)
        case (.blue, false): rgb(100, 181, 246)
        case (.blue, true): rgb(66, 165, 245)
        case (.pink, false): rgb(244, 143, 177)
        // The web app's rgb(233, 30, 99) leaves black text hard to read.
        case (.pink, true): rgb(240, 98, 146)
        }
    }

    /// Passages with an assistant thread have no colour of their own.
    static func threadFill(active: Bool) -> NSColor { active ? rgb(255, 200, 120) : rgb(255, 215, 150) }

    static func outline(_ fill: NSColor) -> NSColor { fill.blended(withFraction: 0.45, of: .black) ?? fill }

    private static func rgb(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat) -> NSColor {
        NSColor(srgbRed: red / 255, green: green / 255, blue: blue / 255, alpha: 1)
    }
}

/// One annotation's marks on one page, ready to draw.
struct HighlightMark: Equatable {
    var id: String
    /// nil for an assistant thread.
    var color: HighlightColor?
    var rects: [PercentRect]
    /// Set on the page where the passage starts.
    var showsNoteBadge: Bool
    var label: String

    func fill(active: Bool) -> NSColor {
        color.map { HighlightPalette.fill($0, active: active) } ?? HighlightPalette.threadFill(active: active)
    }
}

struct PageAnnotations: Equatable {
    var marks: [HighlightMark] = []
    var notes: [Annotation] = []

    /// Built once per change, so showing a page while scrolling is a dictionary lookup.
    static func index(_ annotations: [Annotation]) -> [Int: PageAnnotations] {
        var pages: [Int: PageAnnotations] = [:]
        for annotation in annotations {
            if annotation.kind == .textBox {
                if annotation.frame != nil { pages[annotation.page, default: .init()].notes.append(annotation) }
                continue
            }
            let parts = [PageRects(page: annotation.page, rects: annotation.rects)] + (annotation.continuation ?? [])
            for (offset, part) in parts.enumerated() {
                let rects = mergedLines(part.rects)
                guard !rects.isEmpty else { continue }
                pages[part.page, default: .init()].marks.append(HighlightMark(
                    id: annotation.id,
                    color: annotation.kind.isAssistant ? nil : annotation.color,
                    rects: rects,
                    showsNoteBadge: offset == 0 && !annotation.note.isEmpty,
                    label: annotation.accessibilityLabel
                ))
            }
        }
        return pages
    }

    /// Joins touching rectangles on a line. The web app stores one per word or span.
    static func mergedLines(_ rects: [PercentRect]) -> [PercentRect] {
        let solid = rects.filter { $0.width > 0 && $0.height > 0 }.sorted { ($0.midY, $0.x) < ($1.midY, $1.x) }
        var rows: [[PercentRect]] = []
        for rect in solid {
            if let row = rows.last?.first, abs(row.midY - rect.midY) < 0.5 {
                rows[rows.count - 1].append(rect)
            } else {
                rows.append([rect])
            }
        }
        return rows.flatMap { row in
            row.sorted { $0.x < $1.x }.reduce(into: [PercentRect]()) { merged, rect in
                if let last = merged.last, rect.x <= last.x + last.width + 0.3 {
                    merged[merged.count - 1] = last.union(rect)
                } else {
                    merged.append(rect)
                }
            }
        }
    }
}

extension Annotation.Kind {
    var isAssistant: Bool { if case .assistant = self { true } else { false } }
}

extension Annotation {
    var accessibilityLabel: String {
        let name = switch kind {
        case .highlight: "\(color.label) highlight"
        case .comment: "Comment, \(note)"
        case .assistant(.define): "Definition"
        case .assistant(.explain): "Explanation"
        case .assistant(.crossReference): "Cross-reference"
        case .textBox: "Note, \(note)"
        }
        return text.isEmpty ? name : "\(name): \(text)"
    }
}

extension PercentRect {
    var midY: Double { y + height / 2 }
    var area: Double { width * height }

    func contains(_ point: CGPoint) -> Bool {
        point.x >= x && point.x <= x + width && point.y >= y && point.y <= y + height
    }

    func union(_ other: PercentRect) -> PercentRect {
        let left = min(x, other.x), top = min(y, other.y)
        return PercentRect(x: left, y: top, width: max(x + width, other.x + other.width) - left, height: max(y + height, other.y + other.height) - top)
    }
}
