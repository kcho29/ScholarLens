import ScholarCore
import SwiftUI

/// Limits document chat to chosen sections.
struct SectionPicker: View {
    let sections: [DocumentSection]
    @Binding var chosen: Set<Int>
    @State private var isOpen = false

    static func title(_ count: Int) -> String {
        switch count {
        case 0: "Filter by section"
        case 1: "1 section selected"
        default: "\(count) sections selected"
        }
    }

    var body: some View {
        Button { isOpen.toggle() } label: {
            HStack(spacing: Space.xs) {
                Label(Self.title(chosen.count), systemImage: "line.3.horizontal.decrease")
                    .foregroundStyle(chosen.isEmpty ? Color.secondaryText : .linkText)
                if sections.contains(where: \.isHeuristic) { Text("(detected)").foregroundStyle(SecondaryText()) }
            }
            .font(.meta)
            .lineLimit(1)
            // In line with the text above it.
            .padding(.horizontal, Space.s - Space.xxs)
        }
        .buttonStyle(ToolButtonStyle(isOn: !chosen.isEmpty))
        .keyboardShortcut("l", modifiers: [.command, .option])
        .help("Choose the sections to ask about (⌥⌘L)")
        .menuAction(.chooseSections) { isOpen.toggle() }
        .popover(isPresented: $isOpen, arrowEdge: .top) { SectionList(sections: sections, chosen: $chosen) }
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
                        .toggleStyle(.checkbox)
                        .padding(.leading, CGFloat(min(max(section.level, 0), 5)) * Space.m)
                    }
                }
                .padding(Space.m)
            }
            .frame(width: 320)
            .frame(maxHeight: 320)
            .fixedSize(horizontal: false, vertical: sections.count < 12)
            Hairline()
            Button("Clear selection") { chosen = [] }
                .buttonStyle(SecondaryButtonStyle())
                .disabled(chosen.isEmpty)
                .controlSize(.small)
                .padding(Space.s)
        }
        .frame(width: 320)
    }

    static func pages(of section: DocumentSection) -> String {
        section.endPage > section.startPage ? "p. \(section.startPage)–\(section.endPage)" : "p. \(section.startPage)"
    }
}
