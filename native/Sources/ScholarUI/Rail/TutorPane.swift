import ScholarCore
import SwiftUI

struct TutorPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("Tutor", systemImage: "hammer")
    }
}
