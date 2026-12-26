import ScholarCore
import SwiftUI

/// The form that begins a session.
struct TutorSetupView: View {
    let reader: ReaderSession
    @Bindable var setup: TutorSetup
    let onStart: (TutorSession) -> Void

    @State private var problem: String?
    @State private var choosingSections = false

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
                Text("Test your understanding").font(.screenTitle)
                Text("Answer one question at a time and get feedback as you go.")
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
            if setup.sections.isEmpty {
                Field("Pages", note: "Leave blank for the whole document.") {
                    TextField("Pages", text: $setup.scope, prompt: Text(pageCount > 1 ? "Pages 1–\(pageCount)" : "All pages"))
                        .labelsHidden()
                        .plainField()
                        .accessibilityLabel("Pages")
                        .onSubmit(start)
                }
            } else {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        Text(selectionTitle).font(.documentTitle).fixedSize(horizontal: false, vertical: true)
                        Text(chosenPages ?? "No readable text here").font(.meta).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: Space.xs)
                    Button("Clear") { setup.sections = [] }.linkStyle().help("Clear the chosen sections")
                }
            }
            if !reader.sections.isEmpty {
                Button("Choose sections…") { choosingSections = true }
                    .linkStyle()
                    .popover(isPresented: $choosingSections) { SectionList(sections: reader.sections, chosen: $setup.sections) }
            }
            if reader.hasText(on: reader.currentPage) {
                Hairline().padding(.vertical, Space.xs)
                Text("On page \(reader.currentPage)").font(.meta).foregroundStyle(.secondary)
                if let index = reader.currentSection, setup.sections != [index] {
                    Button { setup.sections = [index] } label: {
                        Label(reader.sections[index].title, systemImage: "text.alignleft")
                            .lineLimit(2).multilineTextAlignment(.leading)
                    }
                    .linkStyle()
                    .help("Study just this section")
                }
                Button("Use page \(reader.currentPage) only") {
                    setup.sections = []
                    setup.scope = String(reader.currentPage)
                }
                .linkStyle()
            }
        }
    }

    private var selectionTitle: String {
        if setup.sections.count == 1, let index = setup.sections.first, reader.sections.indices.contains(index) {
            return reader.sections[index].title
        }
        return "\(setup.sections.count) sections"
    }

    private var chosenPages: String? {
        guard !setup.sections.isEmpty, let text = reader.text, let pages = try? setup.pages(in: text, sections: reader.sections) else { return nil }
        return PageScope.description(of: pages)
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
            Text(name).font(.documentTitle).accessibilityHidden(true)
            content
            Text(note).font(.meta).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension TutorDepth {
    var explanation: String {
        switch self {
        case .recall: "Recall definitions and key facts."
        case .comprehension: "Explain why ideas work and how they relate."
        case .mastery: "Apply the ideas to a new situation."
        }
    }
}
