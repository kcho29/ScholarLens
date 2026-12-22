import ScholarCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ContentUnavailableView("Settings", systemImage: "hammer")
    }
}
