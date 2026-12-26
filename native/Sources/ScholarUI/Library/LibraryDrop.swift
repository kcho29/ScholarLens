import CoreTransferable
import Foundation
import ScholarCore
import UniformTypeIdentifiers

extension UTType {
    /// A document dragged within ScholarLens. Declared in Support/Info.plist.
    static let scholarDocument = UTType(exportedAs: "com.kangheecho.scholarlens.document")
}

/// A row dragged out of the library table.
struct DraggedDocument: Codable, Transferable {
    var id: String

    /// Plain data for this app only. The type is declared without `public.data`, or AppKit would promise it as a file.
    var itemProvider: NSItemProvider {
        let provider = NSItemProvider()
        let data = try? JSONEncoder().encode(self)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.scholarDocument.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .scholarDocument)
    }
}

/// What a project accepts: documents from the table, or files, folders and links from other apps.
enum LibraryDrop: Transferable {
    case document(DraggedDocument)
    case url(URL)

    static var transferRepresentation: some TransferRepresentation {
        ProxyRepresentation(importing: { (document: DraggedDocument) in LibraryDrop.document(document) })
        ProxyRepresentation(importing: { (url: URL) in LibraryDrop.url(url) })
    }
}

extension LibraryModel {
    func drop(_ items: [LibraryDrop], on projectID: String?) -> Bool {
        var ids: [String] = []
        var urls: [URL] = []
        for item in items {
            switch item {
            case .document(let document): ids.append(document.id)
            case .url(let url): urls.append(url)
            }
        }
        if !ids.isEmpty {
            let moved = ids.count == 1 && selection.contains(ids[0]) ? Array(selection) : ids
            move(moved, to: projectID, announce: true)
        }
        return drop(urls, on: projectID) || !ids.isEmpty
    }
}
