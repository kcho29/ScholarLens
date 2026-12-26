import ScholarCore
import SwiftUI

/// One place to resume. The saved page and surrounding marks distinguish this from the first page in the grid.
struct ReadingShelf: View {
    @Environment(LibraryModel.self) private var library
    @State private var shelfWidth: CGFloat = 660

    var body: some View {
        if let latest = library.shelf.first {
            let others = library.shelf.dropFirst()
            let sideBySide = shelfWidth >= 560
            VStack(alignment: .leading, spacing: Space.xs) {
                HStack {
                    Text("Continue reading")
                        .font(.buttonText)
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    if others.count > 2 {
                        Menu {
                            ForEach(others.dropFirst(2)) { row in
                                Button(row.document.shortName) { library.open(row.id) }
                            }
                        } label: {
                            Label("\(others.count - 2) more", systemImage: "chevron.down")
                                .font(.smallButtonText)
                                .foregroundStyle(Color.secondaryText)
                        }
                        .menuStyle(.button).menuIndicator(.hidden)
                        .buttonStyle(ToolButtonStyle())
                        .fixedSize()
                        .help("Other documents in progress")
                    }
                }
                .padding(.horizontal, Space.s)
                if sideBySide {
                    HStack(spacing: Space.l) {
                        ShelfItem(
                            row: latest,
                            savedPage: library.app.readingPositions[latest.id],
                            annotations: library.app.annotations(for: latest.id)
                        )
                        .frame(maxWidth: .infinity)
                        if !others.isEmpty {
                            Color.border.frame(width: 1, height: 84)
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text("Also in progress")
                                    .font(.meta)
                                    .foregroundStyle(Color.secondaryText)
                                    .padding(.horizontal, Space.s)
                                ForEach(others.prefix(2)) { row in
                                    recent(row)
                                }
                            }
                            .frame(width: min(320, max(200, (shelfWidth * 0.36).rounded())))
                        }
                    }
                    .padding(Space.s)
                    .background(Color.panel, in: .rect(cornerRadius: Radius.container, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: Radius.container, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
                } else {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ShelfItem(
                            row: latest,
                            savedPage: library.app.readingPositions[latest.id],
                            annotations: library.app.annotations(for: latest.id)
                        )
                        if !others.isEmpty {
                            Hairline()
                            VStack(spacing: Space.xxs) {
                                ForEach(others.prefix(2)) { row in
                                    recent(row)
                                }
                            }
                        }
                    }
                    .padding(Space.s)
                    .background(Color.panel, in: .rect(cornerRadius: Radius.container, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: Radius.container, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
                }
            }
            .padding(.horizontal, Space.l)
            .padding(.top, Space.xs)
            .padding(.bottom, Space.xs)
            .background(Color.sheet)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { shelfWidth = $0 }
        }
    }

    private func recent(_ row: LibraryRow) -> some View {
        let saved = library.app.readingPositions[row.id]
        let display = ReadingDisplay(row: row, savedPage: saved)
        return Button { library.open(row.id) } label: {
            HStack(spacing: Space.s) {
                Image(systemName: row.document.kind.symbol)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
                    .frame(width: 16)
                Text(row.document.shortName)
                    .font(.documentTitle)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if let label = display.tableText {
                    Text(label).font(.meta).monospacedDigit().foregroundStyle(Color.secondaryText).fixedSize()
                }
            }
            .padding(.horizontal, Space.s)
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle())
        .contextMenu { DocumentActions(documents: [row.document]) }
        .accessibilityLabel("Continue \(row.document.shortName)")
        .accessibilityValue(display.shelfText)
        .help([row.name, display.shelfText].filter { !$0.isEmpty }.joined(separator: "\n"))
    }
}

private struct ShelfItem: View {
    @Environment(LibraryModel.self) private var library
    let row: LibraryRow
    let savedPage: Int?
    let annotations: [Annotation]

    var body: some View {
        let display = ReadingDisplay(row: row, savedPage: savedPage)
        let context = ShelfContext.resolve(for: row.document, savedPage: savedPage, annotations: annotations)
        return Button { library.open(row.id) } label: {
            HStack(spacing: Space.l) {
                DocumentCover(document: row.document, width: 70, page: savedPage ?? 1)
                    .elevation(.low)
                VStack(alignment: .leading, spacing: Space.s) {
                    Text(row.document.shortName)
                        .font(.screenTitle)
                        .lineLimit(2)
                        .foregroundStyle(Color.primaryText)
                    if let context {
                        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
                            Image(systemName: context.isComment ? "pencil" : "highlighter")
                                .font(.meta).accessibilityHidden(true)
                            contextText(context)
                                .lineLimit(2)
                        }
                        .foregroundStyle(Color.secondaryText)
                    }
                    HStack(spacing: Space.s) {
                        if let page = savedPage, let count = row.pageCount, count > 1, (1...count).contains(page) {
                            let map = ReadingMap(count: count, sections: [], annotations: annotations)
                            ReadingTrack(map: map, spread: page...page)
                                .frame(minWidth: 60, maxWidth: 128)
                        }
                        HStack(spacing: Space.xs) {
                            Text(display.coverText).font(.meta).monospacedDigit().lineLimit(1)
                            Image(systemName: "arrow.right").font(.meta).accessibilityHidden(true)
                        }
                        .foregroundStyle(Color.secondaryText)
                        .layoutPriority(1)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Space.s)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowButtonStyle())
        .contextMenu { DocumentActions(documents: [row.document]) }
        .help(helpText(context: context))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibleLabel(display: display, context: context))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { library.open(row.id) }
    }

    private func contextText(_ context: ShelfContext) -> Text {
        let body = Text(context.isComment ? context.text : "“\(context.text)”")
            .font(context.isComment ? .bodyText : .passage)
        guard let place = context.attribution else { return body }
        return Text("\(body) \(Text("· \(place)").font(.meta).monospacedDigit())")
    }

    private func helpText(context: ShelfContext?) -> String {
        guard let context else { return row.name }
        let quote = context.isComment ? context.text : "“\(context.text)”"
        let suffix = context.attribution.map { " (\($0))" } ?? ""
        return "\(row.name)\n\(quote)\(suffix)"
    }

    private func accessibleLabel(display: ReadingDisplay, context: ShelfContext?) -> String {
        var parts = ["Continue \(row.document.shortName)"]
        if !display.shelfText.isEmpty { parts.append(display.shelfText) }
        if let context {
            let prefix = context.isComment ? "Note" : "Marked passage"
            let place = context.accessibleAttribution.map { ", \($0)" } ?? ""
            parts.append("\(prefix)\(place), \(context.text)")
        }
        return parts.joined(separator: ", ")
    }
}

/// A brief reminder of where the reader's thought stopped: their own comment or a marked passage at or just before
/// the saved page, with honest page or slide attribution when the document is paginated.
struct ShelfContext: Equatable {
    let text: String
    let isComment: Bool
    let attribution: String?
    let accessibleAttribution: String?

    static func resolve(for document: Document, savedPage: Int?, annotations: [Annotation]) -> ShelfContext? {
        guard !annotations.isEmpty else { return nil }
        let items: [(index: Int, page: Int, createdAt: Date, text: String, isComment: Bool)] = annotations.enumerated().compactMap { index, item in
            let note = Self.compact(item.note)
            if !note.isEmpty {
                return (index, item.page, item.createdAt, note, true)
            }
            let passage = Self.compact(item.text)
            if !passage.isEmpty {
                return (index, item.page, item.createdAt, passage, false)
            }
            return nil
        }
        guard !items.isEmpty else { return nil }

        if !document.kind.isPaginated {
            let chosen = items.max { a, b in
                if a.isComment != b.isComment { return !a.isComment && b.isComment }
                if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
                return a.index < b.index
            }
            return chosen.map { ShelfContext(text: $0.text, isComment: $0.isComment, attribution: nil, accessibleAttribution: nil) }
        }

        let limit = max(savedPage ?? 1, 1)
        let floor = max(1, limit - 3)
        let nearby = items.filter { $0.page >= floor && $0.page <= limit }
        guard !nearby.isEmpty else { return nil }

        // A reader's own comment at or right before the saved page carries more meaning than a bare mark on the page.
        let recentComments = nearby.filter { $0.isComment && $0.page >= limit - 1 }
        let pool = recentComments.isEmpty ? nearby : recentComments
        guard let chosen = pool.max(by: { a, b in
            if a.page != b.page { return a.page < b.page }
            if a.isComment != b.isComment { return !a.isComment && b.isComment }
            if a.createdAt != b.createdAt { return a.createdAt < b.createdAt }
            return a.index < b.index
        }) else { return nil }

        let isSlides = document.kind == .pptx
        return ShelfContext(
            text: chosen.text,
            isComment: chosen.isComment,
            attribution: isSlides ? "slide \(chosen.page)" : "p. \(chosen.page)",
            accessibleAttribution: isSlides ? "slide \(chosen.page)" : "page \(chosen.page)"
        )
    }

    private static func compact(_ raw: String) -> String {
        raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

extension DocumentKind {
    /// Only PDFs and presentations have numbered pages or slides.
    var isPaginated: Bool { self == .pdf || self == .pptx }

    var unitTitle: String { self == .pptx ? "Slide" : "Page" }

    func unitCount(_ count: Int) -> String {
        let singular = self == .pptx ? "slide" : "page"
        let plural = self == .pptx ? "slides" : "pages"
        return "\(count) \(count == 1 ? singular : plural)"
    }
}

/// Honest progress and page or slide labels for the shelf, cover grid and table, without repeating counts or
/// inventing page numbers for unpaginated articles.
struct ReadingDisplay: Equatable {
    var fraction: Double?
    var shelfText: String
    var coverText: String
    var tableText: String?
    var accessibleValue: String

    init(row: LibraryRow, savedPage: Int?) {
        let kind = row.document.kind
        guard kind.isPaginated, let rawPage = savedPage else {
            fraction = nil
            shelfText = Self.join(row.origin, row.projectName)
            coverText = row.origin
            tableText = nil
            accessibleValue = ""
            return
        }
        let page = max(rawPage, 1)
        if let count = row.pageCount {
            let shown = min(page, count)
            if shown >= count {
                fraction = count > 1 ? 1 : nil
                let length = kind.unitCount(count)
                shelfText = Self.join("\(length) · Read", row.projectName)
                coverText = "\(length) · Read"
                tableText = "Read"
                accessibleValue = "Read, \(length)"
            } else {
                fraction = Double(shown) / Double(count)
                let position = "\(kind.unitTitle) \(shown) of \(count)"
                shelfText = Self.join(position, row.projectName)
                coverText = position
                // The Name column already states the total page or slide count.
                tableText = "\(kind.unitTitle) \(shown)"
                accessibleValue = position
            }
        } else {
            fraction = nil
            let position = "\(kind.unitTitle) \(page)"
            shelfText = Self.join(position, row.projectName)
            coverText = position
            tableText = position
            accessibleValue = position
        }
    }

    private static func join(_ first: String, _ second: String) -> String {
        [first, second].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// Inline reading progress for a table cell. Blank for unread or unpaginated documents.
struct ReadingProgress: View {
    let row: LibraryRow
    let savedPage: Int?

    var body: some View {
        let display = ReadingDisplay(row: row, savedPage: savedPage)
        if let label = display.tableText {
            HStack(spacing: Space.s) {
                if let fraction = display.fraction {
                    ProgressBar(value: fraction)
                        .frame(minWidth: 16, maxWidth: 44)
                }
                Text(label)
                    .font(.meta)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    // In a narrow column the bar gives way, not the words.
                    .layoutPriority(1)
            }
        }
    }
}
