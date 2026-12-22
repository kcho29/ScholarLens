import ScholarCore
import SwiftUI

/// Picks the viewer for a document's format.
struct ReaderView: View {
    let session: ReaderSession

    var body: some View {
        switch session.document.kind {
        case .pdf: PDFReaderView(session: session)
        case .pptx: SlidesView(session: session)
        case .web, .markdown, .html, .text: ArticleView(session: session)
        }
    }
}
