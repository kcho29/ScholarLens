import CoreGraphics
import Foundation
import Observation
import ScholarCore

public struct TextSelection: Sendable, Hashable {
    public var text: String
    public var page: Int
    public var rects: [PercentRect]
    /// About 100 characters of page text just before the selection. Copy it to `Annotation.before`.
    public var before: String?
    public init(text: String, page: Int, rects: [PercentRect] = [], before: String? = nil) {
        self.text = text
        self.page = page
        self.rects = rects
        self.before = before
    }
}

public enum RailTab: String, CaseIterable, Sendable { case marginalia, document, project, tutor }

/// State shared by a document viewer and the rail beside it. Viewers write the page, count and
/// selection; the rail reads them and asks for navigation with `go(to:)`.
@MainActor @Observable
public final class ReaderSession {
    public enum Loading: Equatable { case loading, ready, failed(String) }

    public let document: Document
    public let fileURL: URL

    /// 1-based. Viewers set this as the reader scrolls.
    public var currentPage: Int
    public var pageCount = 0
    public var selection: TextSelection?
    public private(set) var loading: Loading = .loading
    public private(set) var text: DocumentText?
    public private(set) var sections: [DocumentSection] = []
    /// Indices into `sections` that limit document chat. Empty means the whole document.
    public var activeSections: Set<Int> = []

    public var railTab: RailTab = .marginalia
    public var activeAnnotationID: String? {
        didSet { if activeAnnotationID != nil { annotationRequests += 1 } }
    }
    /// Counts openings, so that opening the same annotation again shows a side panel that was hidden meanwhile.
    private(set) var annotationRequests = 0
    /// Set by viewers with a full-screen mode, so the window can hide what surrounds the page.
    public var isFullScreen = false
    /// Quoted into the composer of whichever chat is showing.
    public var pendingQuote: String?
    /// Shows the dialog that saves the annotations as a file.
    var isExporting = false
    /// The viewer, for the menu bar.
    weak var commands: (any ReaderCommands)?
    /// The tutor's form, kept here so that it survives a change of tab and goes with the document.
    let tutorSetup = TutorSetup()

    /// Viewers observe this and scroll. The token makes repeat requests for one page distinct.
    public private(set) var navigation: (page: Int, token: Int)?

    /// Set by viewers that hold work not saved yet, such as an open note. Called before quitting.
    @ObservationIgnored var saveOpenWork: (@MainActor () -> Void)?
    /// Set by viewers that can picture the current page, for vision models.
    @ObservationIgnored public var renderCurrentPage: (@MainActor () async -> Data?)?
    /// Set by viewers with page thumbnails, once they can draw them. Takes a 1-based page.
    public var thumbnail: (@MainActor (Int) async -> CGImage?)?

    public init(document: Document, fileURL: URL, page: Int) {
        self.document = document
        self.fileURL = fileURL
        self.currentPage = page
    }

    public func go(to page: Int) {
        navigation = (max(1, page), (navigation?.token ?? 0) + 1)
    }

    public func showAnnotation(_ annotation: Annotation) {
        activeAnnotationID = annotation.id
        railTab = .marginalia
        go(to: annotation.page)
    }

    func finishLoading(_ result: ExtractedDocument) {
        text = result.text
        sections = result.sections
        loading = .ready
    }

    func failLoading(_ error: Error) { loading = .failed(error.localizedDescription) }
}
