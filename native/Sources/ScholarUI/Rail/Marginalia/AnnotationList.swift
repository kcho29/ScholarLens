import ScholarCore
import SwiftUI

/// Groups a document's annotations into a page-ordered notebook without changing how they are stored.
struct AnnotationNotebook: Equatable {
    struct PageGroup: Identifiable, Equatable {
        /// Nil for nonpaged documents, whose notes form one continuous list.
        let page: Int?
        let annotations: [Annotation]

        var id: Int { page ?? 0 }
    }

    enum RowID: Hashable {
        case page(Int)
        case annotation(String)

        var isAnnotation: Bool {
            if case .annotation = self { true } else { false }
        }
    }

    enum Row: Identifiable, Equatable {
        case pageHeader(page: Int, isFirst: Bool)
        case entry(Annotation)

        var id: RowID {
            switch self {
            case .pageHeader(let page, _): .page(page)
            case .entry(let annotation): .annotation(annotation.id)
            }
        }
    }

    let groups: [PageGroup]
    let rows: [Row]
    let isPaged: Bool
    private let pages: Set<Int>

    init(annotations: [Annotation], isPaged: Bool) {
        self.isPaged = isPaged
        if isPaged {
            let byPage = Dictionary(grouping: annotations, by: \.page)
            let sortedPages = byPage.keys.sorted()
            pages = Set(sortedPages)
            groups = sortedPages.map { PageGroup(page: $0, annotations: byPage[$0] ?? []) }
            var flat: [Row] = []
            flat.reserveCapacity(sortedPages.count + annotations.count)
            for (index, group) in groups.enumerated() {
                if let page = group.page {
                    flat.append(.pageHeader(page: page, isFirst: index == 0))
                }
                for annotation in group.annotations {
                    flat.append(.entry(annotation))
                }
            }
            rows = flat
        } else {
            pages = []
            groups = annotations.isEmpty ? [] : [PageGroup(page: nil, annotations: annotations)]
            rows = annotations.map(Row.entry)
        }
    }

    func containsPage(_ page: Int) -> Bool {
        pages.contains(page)
    }

    /// Where to return after closing or deleting an open annotation.
    func restorationTarget(id: String?, page: Int?) -> RowID? {
        if let id, groups.contains(where: { $0.annotations.contains { $0.id == id } }) {
            return .annotation(id)
        }
        guard isPaged, let page else { return nil }
        if pages.contains(page) { return .page(page) }
        guard let nearest = groups.compactMap(\.page).min(by: { abs($0 - page) < abs($1 - page) }) else { return nil }
        return .page(nearest)
    }

    /// PDFs and presentations have pages; articles, Markdown, HTML and plain text do not unless imported with page numbers.
    static func isPaged(kind: DocumentKind, annotations: [Annotation]) -> Bool {
        kind == .pdf || kind == .pptx || annotations.contains { $0.page > 1 }
    }
}

/// What one notebook entry says and how assistive software reads it.
struct AnnotationEntry: Equatable {
    /// The reader's own words: a note, or the question asked with Explain. Shown first when present.
    let comment: String
    /// Words quoted from the document, shown in serif.
    let passage: String
    let kindTitle: String
    let symbol: String
    /// Shown only when a paged excerpt runs onto a later page.
    let pageSpan: String?
    let pageSpanAccessibility: String?
    let status: String?
    let accessibilitySummary: String

    init(annotation: Annotation, replyState: StreamingReply.State?, isPaged: Bool) {
        let note = annotation.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = annotation.prompt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let question = annotation.messages.first { $0.role == .user && !$0.isHidden }?.content.trimmingCharacters(in: .whitespacesAndNewlines)
        comment = !note.isEmpty ? note : !prompt.isEmpty ? prompt : question ?? ""
        passage = annotation.passage
        kindTitle = annotation.colorTitle
        symbol = annotation.kind.symbol

        if isPaged, let endPage = annotation.continuation?.map(\.page).max(), endPage > annotation.page {
            pageSpan = "pp. \(annotation.page)–\(endPage)"
            pageSpanAccessibility = "pages \(annotation.page) to \(endPage)"
        } else {
            pageSpan = nil
            pageSpanAccessibility = nil
        }

        if annotation.kind.isAssistant {
            if replyState == .waiting || replyState == .streaming {
                status = "Answering…"
            } else if case .failed = replyState {
                status = "Not answered"
            } else if annotation.messages.last?.role == .user {
                status = "Not answered"
            } else {
                let count = annotation.messages.count { !$0.isHidden }
                status = count == 0 ? nil : (count == 1 ? "1 message" : "\(count) messages")
            }
        } else {
            status = nil
        }

        var parts: [String] = []
        if !comment.isEmpty { parts.append(comment) }
        if !passage.isEmpty { parts.append(passage) }
        parts.append(kindTitle)
        if let status { parts.append(status) }
        if let pageSpanAccessibility {
            parts.append(pageSpanAccessibility)
        } else if isPaged {
            parts.append("page \(annotation.page)")
        }
        accessibilitySummary = parts.joined(separator: ", ")
    }
}

/// Every annotation of the document, organized as a quiet page-ordered notebook.
struct AnnotationList: View {
    let annotations: [Annotation]
    var isPaged = true
    var currentPage: Int?
    /// The entry to return to after closing it.
    var lastOpened: String?
    var lastOpenedPage: Int?
    var onRestoreScroll: () -> Void = {}
    let conversation: (String) -> Conversation
    let open: (Annotation) -> Void
    var goToPage: ((Int) -> Void)?
    let delete: (String) -> Void
    let deleteAll: () -> Void
    @State private var isConfirming = false

    var body: some View {
        let notebook = AnnotationNotebook(annotations: annotations, isPaged: isPaged)
        ScrollViewReader { scroll in
            VStack(spacing: 0) {
                header(notebook: notebook, scroll: scroll)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Space.s) {
                        ForEach(notebook.rows) { row in
                            switch row {
                            case .pageHeader(let page, let isFirst):
                                PageGroupHeader(page: page, isCurrent: page == currentPage, isFirst: isFirst)
                                    .id(row.id)
                            case .entry(let annotation):
                                AnnotationRow(
                                    annotation: annotation,
                                    isPaged: isPaged,
                                    reply: annotation.kind.isAssistant ? conversation(annotation.id).reply : nil,
                                    open: { open(annotation) },
                                    goToPage: isPaged ? goToPage.map { go in { go(annotation.page) } } : nil,
                                    delete: { delete(annotation.id) }
                                )
                                .padding(.horizontal, Space.m)
                                .id(row.id)
                            }
                        }
                    }
                    .padding(.top, isPaged ? Space.xxs : Space.xs)
                    .padding(.bottom, Space.m)
                }
                .onAppear {
                    if let target = notebook.restorationTarget(id: lastOpened, page: lastOpenedPage) {
                        scroll.scrollTo(target, anchor: target.isAnnotation ? .center : .top)
                        onRestoreScroll()
                    }
                }
            }
        }
        .menuAction(.deleteAllAnnotations, isEnabled: !annotations.isEmpty) { isConfirming = true }
        .confirmationDialog("Delete all annotations in this document?", isPresented: $isConfirming) {
            Button("Delete all", role: .destructive, action: deleteAll)
        } message: {
            Text("Highlights, notes and threads are removed. You can undo this until you close the document.")
        }
    }

    private func header(notebook: AnnotationNotebook, scroll: ScrollViewProxy) -> some View {
        HStack(spacing: Space.xs) {
            Text("^[\(annotations.count) annotation](inflect: true)")
                .font(.meta)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(Color.secondaryText)
            Spacer(minLength: 0)
            if let currentPage, notebook.groups.count > 1, notebook.containsPage(currentPage) {
                Button {
                    withMotion(.standard) {
                        scroll.scrollTo(AnnotationNotebook.RowID.page(currentPage), anchor: .top)
                    }
                } label: {
                    HStack(spacing: Space.xs) {
                        Circle()
                            .fill(Color.primaryText)
                            .frame(width: 5, height: 5)
                            .accessibilityHidden(true)
                        Text("Page \(currentPage)")
                            .font(.smallButtonText)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                    .padding(.horizontal, Space.s)
                }
                .buttonStyle(ToolButtonStyle())
                .fixedSize()
                .help("Scroll to notes on page \(currentPage)")
                .accessibilityLabel("Scroll to page \(currentPage) notes")
            }
            Menu {
                Button("Delete all annotations…", systemImage: "trash", role: .destructive) {
                    isConfirming = true
                }
            } label: {
                Label("More", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(ToolButtonStyle())
            .fixedSize()
            .accessibilityLabel("Notebook options")
            .help("Notebook options")
        }
        .padding(.leading, Space.l)
        .padding(.trailing, Space.s)
        .frame(height: 38)
    }
}

private struct PageGroupHeader: View {
    let page: Int
    let isCurrent: Bool
    let isFirst: Bool

    var body: some View {
        HStack(spacing: Space.xs + Space.xxs) {
            if isCurrent {
                Circle()
                    .fill(Color.primaryText)
                    .frame(width: 5, height: 5)
                    .accessibilityHidden(true)
            }
            Text("Page \(page)")
                .font(isCurrent ? .smallButtonText.weight(.semibold) : .smallButtonText)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(isCurrent ? Color.primaryText : .secondaryText)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.l)
        .padding(.top, isFirst ? Space.xs : Space.m + Space.xs)
        .padding(.bottom, Space.xxs)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityLabel(isCurrent ? "Page \(page), current page" : "Page \(page)")
    }
}

private struct AnnotationRow: View {
    let annotation: Annotation
    let isPaged: Bool
    let reply: StreamingReply?
    let open: () -> Void
    let goToPage: (() -> Void)?
    let delete: () -> Void

    var body: some View {
        let entry = AnnotationEntry(
            annotation: annotation,
            replyState: annotation.kind.isAssistant ? reply?.state : nil,
            isPaged: isPaged
        )
        Button(action: open) {
            VStack(alignment: .leading, spacing: Space.xs + Space.xxs) {
                if !entry.comment.isEmpty {
                    Text(entry.comment)
                        .font(.bodyText)
                        .lineSpacing(1.5)
                        .lineLimit(4)
                        .foregroundStyle(PrimaryText())
                }
                if !entry.passage.isEmpty {
                    Text(entry.passage)
                        .font(.passage)
                        .lineSpacing(1.5)
                        .lineLimit(entry.comment.isEmpty ? 4 : 3)
                        .foregroundStyle(entry.comment.isEmpty ? Color.primaryText : .secondaryText)
                        .padding(.leading, Space.s + 3)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(annotation.markColor ?? Color.faintMark)
                                .frame(width: 3)
                                .padding(.vertical, 1)
                                .accessibilityHidden(true)
                        }
                }
                HStack(spacing: Space.xs) {
                    if entry.passage.isEmpty, let color = annotation.markColor {
                        Circle()
                            .fill(color)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                    }
                    Image(systemName: entry.symbol)
                        .accessibilityHidden(true)
                    Text(entry.kindTitle)
                    if let pageSpan = entry.pageSpan, let spanLabel = entry.pageSpanAccessibility {
                        Text("·").accessibilityHidden(true)
                        Text(pageSpan)
                            .monospacedDigit()
                            .accessibilityLabel(spanLabel)
                    }
                    if let status = entry.status {
                        Text("·").accessibilityHidden(true)
                        Text(status)
                            .monospacedDigit()
                    }
                }
                .font(.meta)
                .lineLimit(1)
                .foregroundStyle(SecondaryText())
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(NotebookEntryStyle())
        .contextMenu {
            Button("Open", action: open)
            if let goToPage {
                Button("Go to page", action: goToPage)
            }
            Divider()
            Button("Delete", role: .destructive, action: delete)
        }
        .accessibilityLabel(entry.accessibilitySummary)
        .pageAction(goToPage)
        .accessibilityAction(named: "Delete", delete)
    }
}

private struct NotebookEntryStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration)
    }

    private struct Face: View {
        let configuration: Configuration
        @State private var isHovering = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Radius.container, style: .continuous)
            configuration.label
                .padding(Space.m)
                .background(Color.raised, in: shape)
                .overlay {
                    shape.fill(configuration.isPressed ? Color.pressedFill : isHovering ? Color.hoverFill : .clear)
                        .allowsHitTesting(false)
                }
                .overlay {
                    shape.strokeBorder(isHovering ? Color.controlBorder : Color.border)
                        .allowsHitTesting(false)
                }
                .elevation(.low)
                .contentShape(shape)
                .contentShape(.focusEffect, shape)
                .onHover { isHovering = $0 }
        }
    }
}

private extension View {
    @ViewBuilder
    func pageAction(_ action: (() -> Void)?) -> some View {
        if let action {
            accessibilityAction(named: "Go to page", action)
        } else {
            self
        }
    }
}
