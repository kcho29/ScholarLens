import ScholarCore
import SwiftUI

struct LibraryView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView("Library", systemImage: "hammer")
    }
}
