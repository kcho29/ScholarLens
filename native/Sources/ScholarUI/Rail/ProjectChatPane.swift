import ScholarCore
import SwiftUI

struct ProjectChatPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("Project chat", systemImage: "hammer")
    }
}
