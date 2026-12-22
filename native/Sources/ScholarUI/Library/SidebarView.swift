import ScholarCore
import SwiftUI

struct SidebarView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView("Projects", systemImage: "hammer")
    }
}
