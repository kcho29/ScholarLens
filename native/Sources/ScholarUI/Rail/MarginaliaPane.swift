import ScholarCore
import SwiftUI

struct MarginaliaPane: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("Marginalia", systemImage: "hammer")
    }
}
