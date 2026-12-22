import SwiftUI

struct RailView: View {
    @Environment(AppModel.self) private var app
    @Bindable var session: ReaderSession

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel", selection: $session.railTab) {
                Text("Notes").tag(RailTab.marginalia)
                Text("Document").tag(RailTab.document)
                Text("Project").tag(RailTab.project)
                Text("Tutor").tag(RailTab.tutor)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .help("Notes, document chat, project chat or tutor (⌥⌘1 to ⌥⌘4)")
            .padding(Space.m)
            Divider()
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
        .task { await app.modelManager.start() }
    }
}
