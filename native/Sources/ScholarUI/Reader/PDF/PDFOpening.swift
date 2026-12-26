import AppKit
import Foundation
import PDFKit

enum PDFOpenError: Error, Equatable {
    case missing, empty, damaged, unreadable

    var title: String {
        switch self {
        case .missing: "This file is missing"
        case .empty: "This PDF is empty"
        case .damaged: "This PDF can’t be opened"
        case .unreadable: "This file can’t be read"
        }
    }

    var advice: String {
        switch self {
        case .missing: "It was moved or deleted. Remove the document from your library, then add it again."
        case .empty: "It has no pages. Download or export it again, then add the new copy."
        case .damaged: "It may be damaged or only partly downloaded. Download it again, then add the new copy."
        case .unreadable: "Check that you have permission to read it, then try again."
        }
    }
}

enum PDFOpening {
    /// Runs off the main thread: repairing a damaged cross-reference table can take a while.
    /// The document may still be locked.
    static func open(_ url: URL) async throws -> sending PDFDocument {
        let manager = FileManager.default
        guard manager.fileExists(atPath: url.path) else { throw PDFOpenError.missing }
        guard manager.isReadableFile(atPath: url.path) else { throw PDFOpenError.unreadable }
        let size = try? manager.attributesOfItem(atPath: url.path)[.size] as? Int
        if size == 0 { throw PDFOpenError.empty }
        guard let document = PDFDocument(url: url) else { throw PDFOpenError.damaged }
        if !document.isLocked && document.pageCount == 0 { throw PDFOpenError.empty }
        return document
    }
}
