import SwiftUI

/// Markdown from a model or a reader, drawn with native text. Text can be selected across paragraphs.
public struct MarkdownView: View {
    private let document: MarkdownDocument
    private let hugsWidth: Bool
    private let onPage: ((Int) -> Void)?
    private let onQuote: ((String) -> Void)?
    @Environment(\.messageWidth) private var messageWidth
    @Environment(\.chatActions) private var inherited
    @State private var ownWidth: CGFloat?

    /// - Parameters:
    ///   - pageCount: Page references up to this number become links. Zero links none.
    ///   - onPage: Called with a 1-based page. Inside a `TranscriptView`, leave both closures out.
    public init(_ text: String, pageCount: Int = 0, onPage: ((Int) -> Void)? = nil, onQuote: ((String) -> Void)? = nil) {
        self.init(document: .parsed(text, pageCount: pageCount), onPage: onPage, onQuote: onQuote)
    }

    init(document: MarkdownDocument, hugsWidth: Bool = false, onPage: ((Int) -> Void)? = nil, onQuote: ((String) -> Void)? = nil) {
        self.document = document
        self.hugsWidth = hugsWidth
        self.onPage = onPage
        self.onQuote = onQuote
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: MarkdownStyle.blockGap) {
            ForEach(document.segments) { segment in
                SegmentView(segment: segment, hugsWidth: hugsWidth, width: max(40, (messageWidth ?? ownWidth ?? 320) - segment.indent))
                    .padding(.leading, segment.indent)
                    .background(alignment: .leading) {
                        ForEach(segment.quoteBars, id: \.self) { bar in
                            Rectangle().fill(.tertiary).frame(width: 2.5).offset(x: bar)
                        }
                    }
            }
        }
        .frame(maxWidth: hugsWidth ? nil : .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { if messageWidth == nil, !hugsWidth { ownWidth = $0 } }
        .environment(\.chatActions, ChatActions(openPage: onPage ?? inherited.openPage, quote: onQuote ?? inherited.quote, openDocumentPage: inherited.openDocumentPage))
    }
}

private struct SegmentView: View {
    let segment: MarkdownDocument.Segment
    let hugsWidth: Bool
    let width: CGFloat

    var body: some View {
        switch segment.content {
        case .prose(let parts): SelectableText(parts: parts, hugsWidth: hugsWidth)
        case .code(let code): CodeBlockView(content: code, width: width)
        case .table(let table): TableView(table: table, width: width)
        case .math(let formula, let rendered): FormulaView(formula: formula, rendered: rendered, width: width)
        case .rule: Divider().frame(width: hugsWidth ? 80 : nil).padding(.vertical, Space.xs)
        }
    }
}

/// Scrolls sideways only when the content is wider than the space for it.
private struct SidewaysScroll<Content: View>: View {
    let contentWidth: CGFloat
    let width: CGFloat
    var alignment: Alignment = .leading
    @ViewBuilder let content: Content

    var body: some View {
        if contentWidth <= width {
            content.frame(maxWidth: alignment == .center ? width : nil, alignment: alignment)
        } else {
            ScrollView(.horizontal) { content.padding(.bottom, Space.xs) }
                .frame(width: width)
        }
    }
}

struct CodeBlockView: View {
    let content: CodeBlockContent
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(content.language ?? "Code").font(.caption).foregroundStyle(.secondary)
                Spacer()
                CopyButton(text: content.code, label: "Copy code")
            }
            .padding(.horizontal, Space.s)
            .padding(.top, Space.xs)
            SidewaysScroll(contentWidth: longestLine + 2 * Space.s, width: width) {
                SelectableText(parts: [text], wraps: false)
                    .padding(.horizontal, Space.s)
                    .padding(.top, Space.xs)
                    .padding(.bottom, Space.s)
            }
        }
        .frame(width: width, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 6))
    }

    private var text: NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 1
        style.tabStops = []
        style.defaultTabInterval = 4 * MarkdownStyle.code.maximumAdvancement.width
        return NSAttributedString(string: content.code, attributes: [.font: MarkdownStyle.code, .foregroundColor: NSColor.labelColor, .paragraphStyle: style])
    }

    private var longestLine: CGFloat {
        var columns = 0, longest = 0
        for scalar in content.code.unicodeScalars {
            switch scalar {
            case "\n": columns = 0
            case "\t": columns = (columns / 4 + 1) * 4
            // Characters outside Latin are at most two columns wide.
            default: columns += scalar.value < 0x2E80 ? 1 : 2
            }
            longest = max(longest, columns)
        }
        return CGFloat(longest) * MarkdownStyle.code.maximumAdvancement.width
    }
}

struct CopyButton: View {
    let text: String
    let label: String
    @State private var hasCopied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            hasCopied = true
        } label: {
            Label(hasCopied ? "Copied" : label, systemImage: hasCopied ? "checkmark" : "doc.on.doc")
                .labelStyle(.iconOnly)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 20, height: 20)
                .contentShape(.rect)
        }
        .buttonStyle(.borderless)
        .help(label)
        .task(id: hasCopied) {
            guard hasCopied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            hasCopied = false
        }
    }
}

struct FormulaView: View {
    let formula: Formula
    let rendered: RenderedFormula
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chatActions) private var actions

    var body: some View {
        SidewaysScroll(contentWidth: rendered.size.width, width: width, alignment: .center) {
            Image(nsImage: rendered.image(for: NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) ?? .currentDrawing()))
                .accessibilityLabel(formula.latex)
        }
        .contentShape(.rect)
        .contextMenu {
            if let quote = actions.quote { Button("Quote in Reply") { quote(formula.source) } }
            Button("Copy LaTeX") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(formula.latex, forType: .string)
            }
        }
    }
}

struct TableView: View {
    let table: TableContent
    let width: CGFloat

    var body: some View {
        let columns = table.columnWidths(fitting: width)
        let total = columns.reduce(0, +)
        SidewaysScroll(contentWidth: total, width: width) {
            SelectableText(parts: [table.text(columns: columns)], wraps: true)
                .frame(width: total)
        }
        .contextMenu {
            Button("Copy Table") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(table.source, forType: .string)
            }
        }
    }
}

extension TableContent {
    private static let padding: CGFloat = 6

    /// Natural widths when they fit; otherwise wide columns give way first, down to a readable minimum.
    func columnWidths(fitting available: CGFloat) -> [CGFloat] {
        let natural = header.indices.map { column in
            let cells = [header[column]] + rows.compactMap { $0.indices.contains(column) ? $0[column] : nil }
            return min(280, max(28, cells.map { $0.size().width.rounded(.up) + 2 * Self.padding + 1 }.max() ?? 0))
        }
        guard natural.reduce(0, +) > available else { return natural }
        let least = natural.map { min($0, 96) }
        guard least.reduce(0, +) < available else { return least }
        // Find the cap that makes the columns fill the space exactly.
        var low: CGFloat = 96, high: CGFloat = 280
        for _ in 0..<20 {
            let cap = (low + high) / 2
            if natural.reduce(0, { $0 + min($1, cap) }) > available { high = cap } else { low = cap }
        }
        return natural.map { min($0, low).rounded(.down) }
    }

    func text(columns: [CGFloat]) -> NSAttributedString {
        if let laidOut, laidOut.columns == columns { return laidOut.text }
        let grid = NSTextTable()
        grid.numberOfColumns = columns.count
        grid.layoutAlgorithm = .fixedLayoutAlgorithm
        grid.collapsesBorders = false
        let result = NSMutableAttributedString()
        for (rowIndex, row) in ([header] + rows).enumerated() {
            for column in columns.indices {
                let block = NSTextTableBlock(table: grid, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setContentWidth(columns[column] - 2 * Self.padding, type: .absoluteValueType)
                block.setWidth(Self.padding, type: .absoluteValueType, for: .padding, edge: .minX)
                block.setWidth(Self.padding, type: .absoluteValueType, for: .padding, edge: .maxX)
                block.setWidth(4, type: .absoluteValueType, for: .padding, edge: .minY)
                block.setWidth(4, type: .absoluteValueType, for: .padding, edge: .maxY)
                if rowIndex < rows.count {
                    block.setWidth(rowIndex == 0 ? 1 : 0.5, type: .absoluteValueType, for: .border, edge: .maxY)
                    block.setBorderColor(rowIndex == 0 ? .tertiaryLabelColor : .separatorColor)
                }
                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                style.alignment = alignments.indices.contains(column) ? alignments[column] : .left
                let cell = NSMutableAttributedString(attributedString: row.indices.contains(column) ? row[column] : NSAttributedString())
                cell.append(NSAttributedString(string: "\n", attributes: [.font: NSFont.systemFont(ofSize: MarkdownStyle.body.pointSize - 1)]))
                cell.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: cell.length))
                result.append(cell)
            }
        }
        laidOut = (columns, result)
        return result
    }
}
