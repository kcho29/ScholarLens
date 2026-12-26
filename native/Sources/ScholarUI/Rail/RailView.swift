import SwiftUI

struct RailView: View {
    @Environment(AppModel.self) private var app
    @Bindable var session: ReaderSession

    private var projectLabel: String {
        let id = app.documents.first { $0.id == session.document.id }?.projectID
        return id == nil ? "Ask library" : "Ask project"
    }

    private var documentLabel: String {
        switch session.document.kind {
        case .pdf: "Ask paper"
        case .pptx: "Ask slides"
        case .web: "Ask article"
        case .markdown, .html, .text: "Ask file"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneTabs(
                label: "Panel", items: [.init("Notes", RailTab.marginalia), .init(documentLabel, .document), .init(projectLabel, .project), .init("Tutor", .tutor)],
                selection: $session.railTab
            )
            .help("Notes, document chat, project chat or tutor (⌥⌘1 to ⌥⌘4)")
            .padding(.horizontal, Space.m)
            // As tall as the bar over the document, so that their lines meet.
            .frame(height: Shell.header)
            Hairline()
            Group {
                switch session.railTab {
                case .marginalia: MarginaliaPane(session: session)
                case .document: DocumentChatPane(session: session)
                case .project: ProjectChatPane(session: session)
                case .tutor: TutorPane(session: session)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.panel)
        .task { await app.modelManager.start() }
    }
}
