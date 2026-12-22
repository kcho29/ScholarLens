import ScholarCore
import SwiftUI

struct PDFReaderView: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession

    var body: some View {
        ContentUnavailableView("PDF", systemImage: "hammer")
    }
}
