import ScholarCore
import SwiftUI

/// The form that begins a session.
struct TutorSetupView: View {
    let reader: ReaderSession
    @Bindable var setup: TutorSetup
    let onStart: (TutorSession) -> Void

    @State private var problem: String?

    var body: some View {
        if case .failed(let reason) = reader.loading {
            EmptyPane("The text could not be read", symbol: "exclamationmark.triangle", detail: reason)
        } else if let text = reader.text, !text.hasText {
            EmptyPane("No text to ask about", symbol: "text.page.slash", detail: "The tutor needs readable text. This document may be a scan or empty.")
        } else {
            ScrollView { form.padding(Space.l) }
        }
    }

    private var pageCount: Int { reader.text?.pages.count ?? 0 }

    private var form: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Socratic tutor").font(.screenTitle)
                Text("Answer questions on “\(reader.document.shortName)”, one section at a time.")
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            // An article is a single page, so there is nothing to choose.
            if pageCount != 1 { scope }
            depth
            goal
            VStack(alignment: .leading, spacing: Space.s) {
                if let problem { InlineError(message: problem) }
                VStack(alignment: .leading, spacing: Space.s) {
                    Button(action: start) { Text("Start session").frame(maxWidth: .infinity) }
                        .controlSize(.large)
                        .buttonStyle(PrimaryButtonStyle())
                        .keyboardShortcut(.return, modifiers: .command)
                        .help("Start session (⌘Return)")
                        .disabled(reader.text == nil)
                    if reader.text == nil {
                        HStack(spacing: Space.s) {
                            ProgressView().controlSize(.small)
                            Text("Waiting for the document’s text…").font(.meta).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: 480, alignment: .leading)
        .frame(maxWidth: .infinity)
        .onChange(of: setup.scope) { problem = nil }
        .onChange(of: setup.sections) { problem = nil }
    }

    private var scope: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Field("Pages", note: scopeNote) {
                TextField("Pages", text: $setup.scope, prompt: Text(chosenPages ?? (pageCount > 1 ? "Pages 1-\(pageCount)" : "All pages")))
                    .labelsHidden()
                    .plainField()
                    .accessibilityLabel("Pages")
                    .disabled(!setup.sections.isEmpty)
                    .onSubmit(start)
            }
            if !reader.sections.isEmpty {
                HStack {
                    Text("Or choose sections").font(.body.weight(.medium))
                    Spacer()
                    if !setup.sections.isEmpty {
                        Button("Clear") { setup.sections = [] }.linkStyle().help("Clear the chosen sections")
                    }
                }
                sectionList
            }
        }
    }

    /// What the ticked sections cover.
    private var chosenPages: String? {
        guard !setup.sections.isEmpty, let text = reader.text, let pages = try? setup.pages(in: text, sections: reader.sections) else { return nil }
        return PageScope.description(of: pages)
    }

    private var scopeNote: String {
        guard !setup.sections.isEmpty else { return "Leave blank for the entire document." }
        guard let chosenPages else { return "The chosen sections have no text." }
        return "The chosen sections cover \(chosenPages.lowercased())."
    }

    private var sectionList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(reader.sections.enumerated()), id: \.offset) { index, section in
                    Toggle(isOn: isChosen(index)) {
                        HStack(spacing: Space.s) {
                            Text(section.title).lineLimit(1).help(section.title)
                            Spacer(minLength: 0)
                            Text(section.startPage == section.endPage ? "\(section.startPage)" : "\(section.startPage)-\(section.endPage)")
                                .font(.meta)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .accessibilityLabel("Pages \(section.startPage) to \(section.endPage)")
                        }
                    }
                    .frame(height: 24)
                    .padding(.leading, CGFloat(min(max(section.level, 0), 5)) * 14)
                }
            }
            .toggleStyle(.checkbox)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        // Whole rows, so that none is cut in half.
        .frame(height: CGFloat(min(reader.sections.count, 8)) * 24 + (reader.sections.count > 8 ? 6 : 12))
        .clipShape(.rect(cornerRadius: 8, style: .continuous))
        .fieldFrame()
    }

    private func isChosen(_ index: Int) -> Binding<Bool> {
        Binding { setup.sections.contains(index) } set: { isOn in
            if isOn { setup.sections.insert(index) } else { setup.sections.remove(index) }
        }
    }

    private var depth: some View {
        Field("Depth", note: setup.depth.explanation) {
            PaneTabs(label: "Depth", items: TutorDepth.allCases.map { .init($0.rawValue, $0) }, selection: $setup.depth)
        }
    }

    private var goal: some View {
        Field("Learning goal (optional)", note: "Helps the tutor choose questions that suit you.") {
            TextField("Learning goal", text: $setup.goal, prompt: Text("Studying for a final exam"), axis: .vertical)
                .labelsHidden()
                .lineLimit(2...6)
                .plainField()
                .accessibilityLabel("Learning goal")
        }
    }

    private func start() {
        guard let text = reader.text else { return }
        do {
            onStart(try setup.makeSession(text: text, sections: reader.sections))
        } catch {
            problem = error.localizedDescription
        }
    }
}

/// A control with its name above and a hint below.
private struct Field<Content: View>: View {
    let name: String
    let note: String
    let content: Content

    init(_ name: String, note: String, @ViewBuilder content: () -> Content) {
        self.name = name
        self.note = note
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(name).font(.body.weight(.medium)).accessibilityHidden(true)
            content
            Text(note).font(.meta).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension TutorDepth {
    var explanation: String {
        switch self {
        case .recall: "Tests basic facts: definitions, key terms and direct recall."
        case .comprehension: "Tests understanding: relationships, reasoning and “why” questions."
        case .mastery: "Tests deep mastery: analysis, synthesis and applying ideas to new situations."
        }
    }
}
