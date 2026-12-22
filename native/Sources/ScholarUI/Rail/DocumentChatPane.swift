import ScholarCore
import SwiftUI

struct DocumentChatPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("Document chat", systemImage: "hammer")
    }
}
