import CoreGraphics
import Foundation
import ScholarCore

enum DocumentFilter: String, CaseIterable, Identifiable {
    case all, pdf, slides, web, notes

    var id: Self { self }

    var label: String {
        switch self {
        case .all: "All"
        case .pdf: "PDFs"
        case .slides: "Slides"
        case .web: "Web"
        case .notes: "Notes"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .pdf: "doc.richtext"
        case .slides: "rectangle.on.rectangle"
        case .web: "globe"
        case .notes: "text.document"
        }
    }

    func matches(_ kind: DocumentKind) -> Bool {
        switch self {
        case .all: true
        case .pdf: kind == .pdf
        case .slides: kind == .pptx
        case .web: kind == .web || kind == .html
        case .notes: kind == .markdown || kind == .text
        }
    }
}

enum LibraryScope: Hashable {
    case all, recent, unfiled
    case project(String)

    /// For remembering the scope between launches.
    var storageValue: String {
        switch self {
        case .all: "all"
        case .recent: "recent"
        case .unfiled: "unfiled"
        case .project(let id): "project:" + id
        }
    }

    init?(storageValue: String) {
        switch storageValue {
        case "all": self = .all
        case "recent": self = .recent
        case "unfiled": self = .unfiled
        default:
            guard storageValue.hasPrefix("project:") else { return nil }
            self = .project(String(storageValue.dropFirst("project:".count)))
        }
    }
}

/// What the table needs from a file on disk, read once in the background.
struct FileFacts: Sendable, Equatable {
    var bytes: Int64?
    var pageCount: Int?
    /// False until someone has tried, so a PDF that cannot be counted is not retried forever.
    var countedPages = false

    static func read(_ url: URL) -> FileFacts {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return FileFacts(bytes: (attributes?[.size] as? NSNumber)?.int64Value)
    }

    /// Pages of a PDF or slides of a deck.
    static func countPages(_ url: URL, _ kind: DocumentKind) -> Int? {
        let count = kind == .pdf ? CGPDFDocument(url as CFURL)?.numberOfPages : try? PPTXParser().slideCount(of: url)
        return count.flatMap { $0 > 0 ? $0 : nil }
    }
}

/// One line of the library table, with every sort key ready.
struct LibraryRow: Identifiable, Equatable {
    let document: Document
    let projectName: String
    let bytes: Int64
    /// Empty until the file has been looked at.
    let sizeLabel: String
    /// 0 when never opened, 1 when finished.
    let progress: Double
    let progressLabel: String
    let pageCount: Int?
    let lastActivity: Date

    var id: String { document.id }
    var name: String { document.name }
    var date: Date { document.addedAt }

    init(document: Document, projectName: String, facts: FileFacts?, page: Int?, lastOpened: Date?) {
        self.document = document
        self.projectName = projectName
        bytes = facts?.bytes ?? -1
        pageCount = facts?.pageCount
        sizeLabel = facts.map { $0.bytes?.formatted(.byteCount(style: .file)) ?? "Unknown" } ?? ""
        lastActivity = max(lastOpened ?? .distantPast, document.addedAt)
        guard let page else {
            progress = 0
            progressLabel = ""
            return
        }
        if let count = facts?.pageCount {
            let shown = min(max(page, 1), count)
            progress = Double(shown) / Double(count)
            progressLabel = "\(shown) of \(count)"
        } else {
            // The length is unknown, so sort after unopened documents and before measured ones.
            progress = .leastNonzeroMagnitude
            progressLabel = document.kind == .pptx ? "Slide \(page)" : "Page \(page)"
        }
    }

    /// Where an article came from, how long a PDF is, or what kind of file this is.
    var origin: String {
        if let source = [document.article?.byline, document.article?.siteName].compactMap(\.self).first(where: { !$0.isEmpty }) { return source }
        return pageCount.map { "\($0) \($0 == 1 ? (document.kind == .pptx ? "slide" : "page") : (document.kind == .pptx ? "slides" : "pages"))" } ?? document.kind.label
    }

    /// Every word must appear in the name, project, format, or an article's author or site.
    func matches(_ words: [Substring]) -> Bool {
        words.allSatisfy { word in
            [document.name, projectName, document.kind.label, document.kind.shortBadge, document.article?.byline, document.article?.siteName]
                .contains { $0?.localizedStandardContains(word) == true }
        }
    }
}

extension Date {
    /// "Today", "Dec 17", or with its year when that is another one.
    var dayLabel: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(self) { return "Today" }
        if calendar.isDateInYesterday(self) { return "Yesterday" }
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return formatted(calendar.isDate(self, equalTo: .now, toGranularity: .year) ? day : day.year())
    }
}
