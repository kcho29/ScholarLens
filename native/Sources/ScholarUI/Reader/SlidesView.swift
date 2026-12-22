import ScholarCore
import SwiftUI

struct SlidesView: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("Slides", systemImage: "hammer")
    }
}
