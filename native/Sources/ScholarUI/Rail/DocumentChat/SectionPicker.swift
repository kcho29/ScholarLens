import ScholarCore
import SwiftUI

/// Shows exactly which pages the next question will draw on. A selection keeps its scope when the reader moves.
struct SectionPicker: View {
    let session: ReaderSession
    let chat: DocumentChat
    @State private var isOpen = false

    private var title: String {
        if let page = session.chatPage { return "Page \(page)" }
        let chosen = session.chatSections
        if let section = chosen.first, chosen.count == 1 { return section.title }
        return chosen.isEmpty ? "Whole document" : "\(chosen.count) sections"
    }

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: Space.xs) {
                Text("Source").font(.meta).foregroundStyle(Color.secondaryText)
                Text(title).lineLimit(1).truncationMode(.tail)
                Image(systemName: "chevron.down").font(.meta).accessibilityHidden(true)
            }
            .padding(.horizontal, Space.xs)
        }
        .buttonStyle(ToolButtonStyle())
        .accessibilityLabel("Source, \(title)")
        .keyboardShortcut("l", modifiers: [.command, .option])
        .help("Choose a page or sections to ask about (⌥⌘L)")
        .menuAction(.chooseSections) { isOpen.toggle() }
        .popover(isPresented: $isOpen, arrowEdge: .bottom) { sources }
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                option("Whole document", symbol: "doc.text") { chat.choose([], in: session) }
                if session.document.kind == .pdf, session.hasText(on: session.currentPage) {
                    option("This page · \(session.currentPage)", symbol: "doc.plaintext") { chat.pinPage(in: session) }
                }
                if let index = session.currentSection {
                    option(session.sections[index].title, symbol: "text.alignleft") { chat.choose([index], in: session) }
                }
            }
            .padding(Space.s)
            if !session.sections.isEmpty {
                Hairline()
                SectionList(sections: session.sections, chosen: Binding(
                    get: { session.activeSections }, set: { chat.choose($0, in: session) }
                ))
            }
        }
        .frame(width: 320, alignment: .leading)
    }

    private func option(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            isOpen = false
        } label: {
            Label(title, systemImage: symbol)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, Space.s)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(ToolButtonStyle())
    }
}

/// Both commands only prepare the selected section. Asking a question and starting a lesson are separate actions.
struct SectionActions: View {
    @Environment(AppModel.self) private var app
    let session: ReaderSession
    let index: Int

    var body: some View {
        if session.sections.indices.contains(index) {
            let section = session.sections[index]
            Button("Go to section", systemImage: "arrow.right") { session.go(toSection: index) }
            if session.text?.pages.contains(where: { section.startPage <= $0.number && $0.number <= section.endPage && $0.text.contains { !$0.isWhitespace } }) == true {
                Divider()
                Button("Ask about this section", systemImage: "bubble.left") {
                    DocumentChat.of(session.document.id, in: app).choose([index], in: session)
                    session.reveal(.document)
                }
                let tutor = app.tutorSessions[session.document.id]
                if tutor?.isUnderWay != true && tutor?.isCompleted != true {
                    Button("Study this section", systemImage: "graduationcap") {
                        session.tutorSetup.sections = [index]
                        session.reveal(.tutor)
                    }
                }
            }
        }
    }
}

struct SectionList: View {
    let sections: [DocumentSection]
    @Binding var chosen: Set<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                // Lazy, because an outline can have hundreds of entries.
                LazyVStack(alignment: .leading, spacing: Space.xs) {
                    ForEach(sections.indices, id: \.self) { index in
                        let section = sections[index]
                        Toggle(isOn: Binding(get: { chosen.contains(index) }, set: { if $0 { chosen.insert(index) } else { chosen.remove(index) } })) {
                            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                Text(section.title).lineLimit(2)
                                Spacer(minLength: Space.s)
                                Text(Self.pages(of: section)).foregroundStyle(.secondary).monospacedDigit()
                            }
                        }
                        .toggleStyle(TickStyle())
                        .padding(.leading, CGFloat(min(max(section.level, 0), 5)) * Space.m)
                    }
                }
                .padding(Space.m)
            }
            .frame(width: 320)
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: sections.count < 12)
            Hairline()
            HStack {
                if sections.contains(where: \.isHeuristic) {
                    Text("Detected headings").font(.meta).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear selection") { chosen = [] }
                    .buttonStyle(SecondaryButtonStyle())
                    .disabled(chosen.isEmpty)
                    .controlSize(.small)
            }
            .padding(Space.s)
        }
        .frame(width: 320)
    }

    static func pages(of section: DocumentSection) -> String {
        section.endPage > section.startPage ? "p. \(section.startPage)–\(section.endPage)" : "p. \(section.startPage)"
    }
}
