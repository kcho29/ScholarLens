import ScholarCore
import SwiftUI
import UniformTypeIdentifiers

/// Saves the document's annotations and threads as a Markdown file.
public struct AnnotationExportButton: View {
    @Environment(AppModel.self) private var model
    private let session: ReaderSession
    @State private var file: MarkdownFile?

    public init(session: ReaderSession) { self.session = session }

    public var body: some View {
        let annotations = model.annotations(for: session.document.id)
        Button("Export Annotations…", systemImage: "square.and.arrow.up") { session.isExporting = true }
        .onChange(of: session.isExporting) {
            guard session.isExporting else { return }
            session.isExporting = false
            file = MarkdownFile(text: AnnotationExporter.markdown(for: session.document, annotations: annotations, text: session.text))
        }
        .disabled(annotations.isEmpty)
        .help("Export annotations as Markdown (⇧⌘E)")
        .fileExporter(
            isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } }),
            document: file,
            contentType: MarkdownFile.type,
            defaultFilename: (session.document.name as NSString).deletingPathExtension + " annotations"
        ) { result in
            if case .failure(let error) = result {
                model.errorMessage = "The annotations could not be exported. \(error.localizedDescription)"
            }
        }
    }
}

struct MarkdownFile: FileDocument {
    static let type = UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    static let readableContentTypes = [type]
    var text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws { text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self) }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: Data(text.utf8)) }
}
