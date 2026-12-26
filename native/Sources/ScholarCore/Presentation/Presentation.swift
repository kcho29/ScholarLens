import Foundation

/// The readable content of a slide deck, in the order the deck plays.
public struct Presentation: Sendable, Hashable {
    public struct Image: Sendable, Hashable {
        /// File name inside the deck, such as `image1.png`.
        public var name: String
        public var data: Data
        /// MIME type. Decks can hold EMF and WMF drawings, which AppKit may not be able to show.
        public var type: String
        public init(name: String, data: Data, type: String) {
            self.name = name
            self.data = data
            self.type = type
        }
    }

    public struct Slide: Sendable, Hashable, Identifiable {
        /// 1-based position in the deck.
        public var number: Int
        public var title: String?
        /// Every paragraph in document order, the title's included.
        public var paragraphs: [String]
        public var images: [Image]
        /// Speaker notes, one paragraph per line. Empty when there are none.
        public var notes: String
        /// The slide is listed in the deck but its content is missing or damaged.
        public var isUnreadable: Bool

        public var id: Int { number }
        public var text: String { isUnreadable ? "Error loading slide \(number)" : paragraphs.joined(separator: "\n") }

        public init(number: Int, title: String? = nil, paragraphs: [String] = [], images: [Image] = [], notes: String = "", isUnreadable: Bool = false) {
            self.number = number
            self.title = title
            self.paragraphs = paragraphs
            self.images = images
            self.notes = notes
            self.isUnreadable = isUnreadable
        }
    }

    public var slides: [Slide]
    public init(slides: [Slide]) { self.slides = slides }

    /// One page per slide, laid out like the text the web app gives the model.
    /// Slides without text give an empty page, so a deck of pictures counts as having none and no error text is sent.
    public var documentText: DocumentText {
        DocumentText(pages: slides.map { slide in
            let body = slide.paragraphs.joined(separator: "\n")
            var parts: [String] = []
            if !body.isEmpty || !slide.notes.isEmpty { parts.append(body.isEmpty ? "[Slide \(slide.number)]" : "[Slide \(slide.number)]\n\(body)") }
            if !slide.notes.isEmpty { parts.append("[Notes]\n\(slide.notes)") }
            return .init(number: slide.number, text: parts.joined(separator: "\n\n"))
        })
    }

    /// One outline section per slide so the sidebar Contents, Ask slides, and Tutor can target individual slides.
    public var sections: [DocumentSection] {
        slides.map { slide in
            let heading = slide.title?.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = heading.flatMap { $0.isEmpty ? nil : $0 } ?? "Slide \(slide.number)"
            return DocumentSection(title: label, startPage: slide.number, endPage: slide.number, level: 0)
        }
    }
}

public enum PresentationError: LocalizedError, Equatable {
    case notAPresentation
    case passwordProtectedOrOldFormat
    case tooLarge

    public var errorDescription: String? {
        switch self {
        case .notAPresentation: "This file is not a readable PowerPoint presentation. It may be damaged."
        case .passwordProtectedOrOldFormat: "This presentation is password protected or in the old .ppt format. Open it in PowerPoint or Keynote and save an unprotected .pptx copy."
        case .tooLarge: "This presentation is too large to open."
        }
    }
}
