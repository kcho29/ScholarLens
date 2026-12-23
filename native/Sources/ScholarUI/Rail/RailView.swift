import SwiftUI

struct RailView: View {
    @Environment(AppModel.self) private var app
    @Bindable var session: ReaderSession

    var body: some View {
        VStack(spacing: 0) {
            PaneTabs(
                label: "Panel", items: [.init("Notes", RailTab.marginalia), .init("Document", .document), .init("Project", .project), .init("Tutor", .tutor)],
                selection: $session.railTab
            )
            .help("Notes, document chat, project chat or tutor (⌥⌘1 to ⌥⌘4)")
            .padding(.horizontal, Space.m)
            // As tall as the bar over the document, so that their lines meet.
            .frame(height: ControlHeight.bar)
            // A chat has a title row, which is part of the same header, and the line is below that.
            if session.railTab != .document, session.railTab != .project { Hairline() }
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
