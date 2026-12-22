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
    public var activeAnnotationID: String?
    /// Set by viewers with a full-screen mode, so the window can hide what surrounds the page.
    public var isFullScreen = false
    /// Quoted into the composer of whichever chat is showing.
    public var pendingQuote: String?
    /// Shows the dialog that saves the annotations as a file.
    /// Goes up with every request, so that one nobody answered does not block the next.
    var exportRequests = 0
    /// The viewer, for the menu bar.
    weak var commands: (any ReaderCommands)?
    /// The tutor's form, kept here so that it survives a change of tab and goes with the document.
    let tutorSetup = TutorSetup()

    /// Viewers observe this and scroll. The token makes repeat requests for one page distinct.
    public private(set) var navigation: (page: Int, token: Int)?
    /// A search result to point out on the page asked for.
    public private(set) var passage: SearchSnippet?
    /// The annotation it was asked for, or nil when only the page was.
    private(set) var navigationTarget: String?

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

    public func go(to page: Int) { go(to: page, showing: nil) }

    public func go(to page: Int, showing passage: SearchSnippet?) {
        self.passage = passage
        navigationTarget = nil
        navigation = (max(1, page), (navigation?.token ?? 0) + 1)
    }

    /// Bumped whenever the side panel has something to show, also when it is the same as before.
    private(set) var railRequests = 0

    /// Opens an annotation's note or thread in the side panel.
    func activate(_ id: String) {
        activeAnnotationID = id
        railTab = .marginalia
        railRequests += 1
    }

    public func showAnnotation(_ annotation: Annotation) {
        activate(annotation.id)
        go(to: annotation.page)
        navigationTarget = annotation.id
    }

    func finishLoading(_ result: ExtractedDocument) {
        text = result.text
        sections = result.sections
        loading = .ready
    }

    func failLoading(_ error: Error) { loading = .failed(error.localizedDescription) }
}
