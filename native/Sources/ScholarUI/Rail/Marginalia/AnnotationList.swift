import ScholarCore
import SwiftUI

/// Every annotation of the document, in the order they were made.
struct AnnotationList: View {
    let annotations: [Annotation]
    /// The entry to return to after closing it.
    let lastOpened: String?
    let conversation: (String) -> Conversation
    let open: (Annotation) -> Void
    let delete: (String) -> Void
    let deleteAll: () -> Void
    @State private var isConfirming = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("^[\(annotations.count) annotation](inflect: true)").font(.meta).foregroundStyle(.secondary)
                Spacer()
                Button("Delete all annotations…", systemImage: "trash") { isConfirming = true }
                    .labelStyle(.iconOnly)
                    .buttonStyle(ToolButtonStyle())
                    .help("Delete all annotations in this document")
            }
            .padding(.leading, Space.l)
            .padding(.trailing, Space.s)
            .frame(height: 36)
            Hairline()
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(annotations) { annotation in
                            AnnotationRow(
                                annotation: annotation, reply: annotation.kind.isAssistant ? conversation(annotation.id).reply : nil,
                                open: { open(annotation) }, delete: { delete(annotation.id) }
                            )
                            .id(annotation.id)
                            Hairline().padding(.leading, Space.l)
                        }
                    }
                }
                .onAppear { if let lastOpened { scroll.scrollTo(lastOpened, anchor: .center) } }
            }
        }
        .confirmationDialog("Delete all annotations in this document?", isPresented: $isConfirming) {
            Button("Delete all", role: .destructive, action: deleteAll)
        } message: {
            Text("Highlights, notes and threads are removed. You can undo this until you close the document.")
        }
    }
}

private struct AnnotationRow: View {
    let annotation: Annotation
    let reply: StreamingReply?
    let open: () -> Void
    let delete: () -> Void
    @State private var isHovering = false
    @FocusState private var isDeleteFocused: Bool

    private var note: String { annotation.note.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var messageCount: Int { annotation.messages.count { !$0.isHidden } }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                if !annotation.passage.isEmpty {
                    Text(annotation.passage).font(.passage).lineLimit(3).lineSpacing(1).padding(.leading, 11).padding(.trailing, 20).overlay(alignment: .leading) {
                        if let color = annotation.markColor { RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 3) }
                    }
                }
                if !note.isEmpty { Text(note).lineLimit(3) }
                HStack(spacing: Space.xs) {
                    Image(systemName: annotation.kind.symbol).accessibilityHidden(true)
                    Text(annotation.colorTitle)
                    Text("p. \(annotation.page)").foregroundStyle(.secondary).accessibilityLabel("page \(annotation.page)")
                    if let status { Text(status).padding(.leading, Space.xs) }
                }
                .font(.meta)
                .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Space.l)
            .padding(.vertical, Space.m)
            .background(isHovering ? AnyShapeStyle(.primary.opacity(0.045)) : AnyShapeStyle(.clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button(action: delete) {
                Label("Delete", systemImage: "trash").labelStyle(.iconOnly).frame(width: 20, height: 20).contentShape(.rect)
            }
            .buttonStyle(.borderless)
            .focused($isDeleteFocused)
            .help("Delete this annotation")
            .accessibilityLabel("Delete \(annotation.colorTitle), page \(annotation.page)")
            .padding(.trailing, Space.s)
            .padding(.top, 7)
            .opacity(isHovering || isDeleteFocused ? 1 : 0.001)
        }
        .onHover { isHovering = $0 }
        .contextMenu {
            Button("Open", action: open)
            Button("Delete", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .contain)
    }

    private var status: AttributedString? {
        guard let reply else { return nil }
        if reply.isActive { return "Answering…" }
        if case .failed = reply.state { return "Not answered" }
        if annotation.messages.last?.role == .user { return "Not answered" }
        return messageCount == 0 ? nil : AttributedString(localized: "^[\(messageCount) message](inflect: true)")
    }
}
