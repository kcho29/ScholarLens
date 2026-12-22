import ScholarCore
import SwiftUI

/// The messages of one chat, with the answer in progress at the end. Give it an `.id` per
/// conversation, so that every chat opens at its end.
public struct TranscriptView<Empty: View>: View {
    private let messages: [ChatMessage]
    private let reply: StreamingReply
    private let pageCount: Int
    private let onPage: ((Int) -> Void)?
    private let documents: LinkedDocuments
    private let onDocumentPage: ((String, Int) -> Void)?
    private let onQuote: ((String) -> Void)?
    private let onRetry: ((ChatMessage) -> Void)?
    private let empty: Empty

    @State private var selection = ChatSelection()
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var isFollowing = true
    @State private var isAway = false
    @State private var width: CGFloat?
    /// The first of the messages that are always laid out. See `transcript`.
    @State private var firstRecent: String?

    /// - Parameters:
    ///   - onPage: Goes to a page of the document. References outside `pageCount` are not links.
    ///   - documents: For a chat about several documents, in place of `pageCount` and `onPage`.
    ///   - onDocumentPage: Gets the document's id and the page.
    ///   - onQuote: Puts selected text into the composer. Leave out to offer no quoting.
    ///   - onRetry: Asks again for the last answer. The caller removes that message first.
    public init(
        messages: [ChatMessage], reply: StreamingReply, pageCount: Int = 0, onPage: ((Int) -> Void)? = nil,
        documents: LinkedDocuments = .none, onDocumentPage: ((String, Int) -> Void)? = nil,
        onQuote: ((String) -> Void)? = nil, onRetry: ((ChatMessage) -> Void)? = nil, @ViewBuilder empty: () -> Empty
    ) {
        let shown = messages.filter { !$0.isHidden }
        self.messages = shown
        _firstRecent = State(initialValue: shown.count > 8 ? shown[shown.count - 8].id : nil)
        self.reply = reply
        self.pageCount = pageCount
        self.onPage = onPage
        self.documents = documents
        self.onDocumentPage = onDocumentPage
        self.onQuote = onQuote
        self.onRetry = onRetry
        self.empty = empty()
    }

    private struct Row: Identifiable {
        var id: String
        /// Nil for the answer that is not saved yet.
        var message: ChatMessage?
    }

    private var rows: [Row] {
        var rows = messages.map { Row(id: $0.id, message: $0) }
        if showsReply { rows.append(Row(id: reply.messageID, message: nil)) }
        return rows
    }

    private var showsReply: Bool {
        switch reply.state {
        case .waiting, .streaming, .failed: !messages.contains { $0.id == reply.messageID }
        case .idle, .finished, .stopped: false
        }
    }

    public var body: some View {
        if messages.isEmpty, !showsReply {
            empty.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            transcript
        }
    }

    private var transcript: some View {
        ScrollView {
            // A lazy stack guesses the height of rows it has not shown. After one long answer the guess for a new
            // question was so far off that the end of the chat was empty space, so only older messages are lazy.
            let rows = rows, split = rows.firstIndex { $0.id == firstRecent } ?? 0
            VStack(alignment: .leading, spacing: 20) {
                if split > 0 {
                    LazyVStack(alignment: .leading, spacing: 20) { ForEach(rows[..<split]) { view(of: $0) } }
                }
                ForEach(rows[split...]) { view(of: $0) }
            }
            .padding(Space.m)
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 - 2 * Space.m }
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
        .defaultScrollAnchor(isFollowing ? .bottom : .top, for: .sizeChanges)
        .onScrollGeometryChange(for: ScrollState.self, of: ScrollState.init) { old, new in scrolled(from: old, to: new) }
        .onChange(of: messages.last?.id) { _, _ in
            if messages.last?.role == .user { goToEnd() }
        }
        .onChange(of: reply.state == .waiting) { _, isWaiting in if isWaiting { goToEnd() } }
        .environment(\.chatSelection, selection)
        .environment(\.messageWidth, width)
        .environment(\.chatActions, ChatActions(openPage: onPage, quote: onQuote.map { quote in { quote($0); selection.clear() } }, openDocumentPage: onDocumentPage))
        .overlay { QuoteButton(selection: selection, onQuote: onQuote) }
        .overlay(alignment: .bottom) {
            if isAway {
                Button { goToEnd() } label: {
                    Label("Go to latest message", systemImage: "arrow.down").labelStyle(.iconOnly).frame(width: 14, height: 14)
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.circle)
                .background(.background, in: .circle)
                .help("Go to latest message")
                .padding(Space.s)
            }
        }
    }

    @ViewBuilder private func view(of row: Row) -> some View {
        if let message = row.message, message.role == .user {
            UserRow(message: message, pageCount: pageCount, documents: documents)
        } else {
            AnswerRow(
                message: row.message, reply: row.id == reply.messageID ? reply : nil, pageCount: pageCount, documents: documents,
                onRetry: row.id == messages.last?.id && !reply.isActive ? onRetry : nil
            )
        }
    }

    private func scrolled(from old: ScrollState, to new: ScrollState) {
        // Growing text also moves the end away. Only the reader's own scrolling changes following.
        if old.content == new.content, old.viewport == new.viewport, old.offset != new.offset {
            selection.hide()
            // A step up lets go; coming within reach of the end takes hold again. SwiftUI itself corrects the
            // position by a point or two when it measures older rows.
            isFollowing = new.distance < 150 && (new.offset > old.offset || new.distance < 6)
        } else if isFollowing, new.distance > 1 {
            // Rows are measured only once they show, so the end can turn out to be further down than the anchor put it.
            goToEnd()
        } else if new.distance < 2 {
            // Scrolled to the end while rows on the way there were being measured.
            isFollowing = true
        }
        let isAway = !isFollowing && new.distance > 150
        if isAway != self.isAway { self.isAway = isAway }
    }

    private func goToEnd() {
        isFollowing = true
        position.scrollTo(edge: .bottom)
    }
}

private struct ScrollState: Equatable {
    var offset: CGFloat, content: CGFloat, viewport: CGFloat
    init(_ geometry: ScrollGeometry) {
        offset = geometry.contentOffset.y
        content = geometry.contentSize.height
        viewport = geometry.containerSize.height
    }
    var distance: CGFloat { content - viewport - offset }
}

/// The button that appears over selected text.
private struct QuoteButton: View {
    let selection: ChatSelection
    let onQuote: ((String) -> Void)?

    var body: some View {
        GeometryReader { geometry in
            SelectionAnchor(selection: selection)
            if let onQuote, let text = selection.text {
                let above = selection.rect.minY - 18
                Button("Quote", systemImage: "text.quote") {
                    onQuote(text)
                    selection.clear()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .background(.background, in: .rect(cornerRadius: 6))
                .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
                .keyboardShortcut("'", modifiers: .command)
                .help("Quote in your reply (⌘')")
                .menuAction(.quoteInReply) {
                    onQuote(text)
                    selection.clear()
                }
                .fixedSize()
                .position(
                    x: min(max(selection.rect.midX, 44), max(44, geometry.size.width - 44)),
                    y: above > 14 ? above : min(selection.rect.maxY + 18, geometry.size.height - 18)
                )
            }
        }
    }

    private struct SelectionAnchor: NSViewRepresentable {
        let selection: ChatSelection

        final class Anchor: NSView {
            override var isFlipped: Bool { true }
            override func hitTest(_ point: NSPoint) -> NSView? { nil }
        }

        func makeNSView(context: Context) -> Anchor { Anchor() }
        func updateNSView(_ view: Anchor, context: Context) { selection.anchor = view }
    }
}

/// Offers its content at most `maximum` and takes only the width it uses.
private struct CappedWidth: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: min(proposal.width ?? maximum, maximum), height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct UserRow: View {
    let message: ChatMessage
    let pageCount: Int
    let documents: LinkedDocuments
    @Environment(\.messageWidth) private var width

    var body: some View {
        let available = max(80, (width ?? 320) * 0.9 - 2 * Space.m)
        CappedWidth(maximum: available) {
            MarkdownView(document: .parsed(message.content, pageCount: pageCount, documents: documents), hugsWidth: true)
        }
        .environment(\.messageWidth, available)
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 12, style: .continuous))
        .contextMenu { CopyMessageButton(text: message.content) }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("You")
    }
}

private struct CopyMessageButton: View {
    let text: String

    var body: some View {
        Button("Copy Message") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
    }
}

private struct AnswerRow: View {
    let message: ChatMessage?
    /// Set while this row is, or has just been, the answer in progress.
    let reply: StreamingReply?
    let pageCount: Int
    let documents: LinkedDocuments
    let onRetry: ((ChatMessage) -> Void)?
    @State private var isHovering = false
    @FocusState private var isButtonFocused: Bool

    private var document: MarkdownDocument {
        message.map { .parsed($0.content, pageCount: pageCount, documents: documents) } ?? reply?.document ?? MarkdownDocument()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            MarkdownView(document: document)
            if let message {
                if reply?.isCutOff == true {
                    Label("This answer reached the model’s length limit and is incomplete.", systemImage: "scissors")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                // Earlier answers show theirs in the gap below them, so that nothing is set aside for it.
                if onRetry != nil { actions(message) }
            } else if let reply {
                progress(reply)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .overlay(alignment: .bottomLeading) {
            if let message, onRetry == nil {
                actions(message)
                    .onHover { isHovering = $0 }
                    .opacity(isHovering || isButtonFocused ? 1 : 0.001)
                    .offset(y: 20)
            }
        }
        .contextMenu {
            if let message {
                CopyMessageButton(text: message.content)
                if let onRetry { Button("Answer Again") { onRetry(message) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Assistant")
    }

    private func actions(_ message: ChatMessage) -> some View {
        HStack(spacing: Space.xs) {
            CopyButton(text: message.content, label: "Copy answer")
            if let onRetry {
                Button { onRetry(message) } label: {
                    Label("Answer again", systemImage: "arrow.clockwise").labelStyle(.iconOnly).frame(width: 20, height: 20).contentShape(.rect)
                }
                .buttonStyle(.borderless)
                .help("Answer again")
            }
        }
        .focused($isButtonFocused)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder private func progress(_ reply: StreamingReply) -> some View {
        switch reply.state {
        case .waiting, .streaming:
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small)
                if reply.state == .waiting { Text("Thinking…").foregroundStyle(.secondary) }
            }
            .frame(height: 20)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Answering")
        case .failed(let reason):
            VStack(alignment: .leading, spacing: Space.s) {
                Label(reason, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { reply.retry() }.buttonStyle(SecondaryButtonStyle())
            }
        case .idle, .finished, .stopped:
            EmptyView()
        }
    }
}
