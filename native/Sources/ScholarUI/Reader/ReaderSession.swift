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
    public var currentPage: Int {
        didSet {
            // A delayed scroll to a marked passage mustn't drag the reader back after they have moved on.
            if currentPage != oldValue { visibleSection = nil }
            if currentPage != oldValue, currentPage != navigation?.page { navigationTarget = nil }
        }
    }
    public var pageCount = 0
    public var selection: TextSelection?
    public private(set) var loading: Loading = .loading
    public private(set) var text: DocumentText?
    public private(set) var sections: [DocumentSection] = []
    var visibleSection: Int?
    var currentSection: Int? {
        if let visibleSection, sections.indices.contains(visibleSection) { return visibleSection }
        return sections.heading(at: currentPage)
    }
    /// Indices into the outline, or one explicitly pinned page. An empty scope uses the best matches.
    public var activeSections: Set<Int> = []
    var chatPage: Int?

    var chatSections: [DocumentSection] {
        if let page = chatPage {
            return [DocumentSection(title: "Page \(page)", startPage: page, endPage: page, level: 0)]
        }
        return activeSections.sorted().compactMap { sections.indices.contains($0) ? sections[$0] : nil }
    }

    /// A PDF can contain scans, blank pages or references that are absent from its extracted text.
    func hasText(on page: Int) -> Bool {
        text?.pages.contains { $0.number == page && $0.text.contains { !$0.isWhitespace } } == true
    }

    public var railTab: RailTab = .marginalia
    public var activeAnnotationID: String?
    /// Set by viewers with a full-screen mode, so the window can hide what surrounds the page.
    /// Whether the PDF's pages show dark, which can differ from the app. Nil for other kinds of document.
    var isDarkPaper: Bool?
    public var isFullScreen = false { didSet { if !isFullScreen { fullScreenRail = false } } }
    /// A tool opened in full screen does not change the regular window.
    var fullScreenRail = false
    /// Remember this at open so deleting the last note does not close the panel under the pointer.
    var hasSavedNotes = false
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
    private(set) var navigationSection: Int?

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
        navigationSection = nil
        navigation = (max(1, page), (navigation?.token ?? 0) + 1)
    }

    /// Viewers can provide an outline when the extractor produces none (slides, web articles, Markdown, HTML).
    @ObservationIgnored var onSectionSelect: (@MainActor (Int) -> Void)?

    func setViewerSections(_ viewerSections: [DocumentSection], onSelect: (@MainActor (Int) -> Void)? = nil) {
        onSectionSelect = onSelect
        if sections.isEmpty || onSelect != nil {
            sections = viewerSections
        }
    }

    func go(toSection index: Int) {
        guard sections.indices.contains(index) else { return }
        if let onSectionSelect {
            visibleSection = index
            onSectionSelect(index)
            return
        }
        go(to: sections[index].startPage)
        navigationSection = index
    }

    /// Bumped whenever the side panel has something to show, also when it is the same as before.
    private(set) var railRequests = 0

    func reveal(_ tab: RailTab) {
        railTab = tab
        railRequests += 1
    }

    /// Opens an annotation's note or thread in the side panel.
    func activate(_ id: String) {
        activeAnnotationID = id
        reveal(.marginalia)
    }

    public func showAnnotation(_ annotation: Annotation) {
        activate(annotation.id)
        go(to: annotation.page)
        navigationTarget = annotation.id
    }

    func finishLoading(_ result: ExtractedDocument) {
        text = result.text
        if !result.sections.isEmpty || sections.isEmpty {
            sections = result.sections
        }
        loading = .ready
    }

    func failLoading(_ error: Error) { loading = .failed(error.localizedDescription) }
}

extension Array where Element == DocumentSection {
    /// Use the last heading reached on this page. Above the first one, use the section that carries over from
    /// the page before, or that heading if it is at the top of the page.
    /// Page-only outlines use the deepest entry covering that page.
    func heading(at page: Int, offset: Double? = nil) -> Int? {
        var best: Int?
        var carried: Int?
        var reached: Int?
        var ahead: Int?
        for index in indices {
            let section = self[index]
            guard section.startPage <= page, page <= section.endPage, !section.title.isEmpty else { continue }
            if section.startPage == page, let start = section.startOffset {
                if start <= offset ?? 0 {
                    if start >= (reached.flatMap { self[$0].startOffset } ?? 0) { reached = index }
                } else if start < (ahead.flatMap { self[$0].startOffset } ?? .infinity) {
                    ahead = index
                }
            }
            if section.startPage < page, carried.map({ self[$0].level <= section.level }) ?? true { carried = index }
            if let best, self[best].level > section.level { continue }
            best = index
        }
        if let reached { return reached }
        if let ahead { return self[ahead].startsPartwayDownPage ? carried ?? ahead : ahead }
        return best
    }
}
