import ScholarCore
import SwiftUI

struct ArticleView: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("Article", systemImage: "hammer")
    }
}
