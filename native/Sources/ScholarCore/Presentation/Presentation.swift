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
        public var text: String { isUnreadable ? "Error loading slide \(number)" : paragraphs.joined(separator: " ") }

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

    /// One page per slide. `fullText` reads the same as the text the web app gives the model.
    public var documentText: DocumentText {
        DocumentText(pages: slides.map { slide in
            var text = "[Slide \(slide.number)]\n\(slide.text)"
            if !slide.notes.isEmpty {
                text += "\n\n[Notes]\n" + slide.notes.replacingOccurrences(of: "\n", with: " ")
            }
            if slide.number == slides.count { text = text.trimmingCharacters(in: .whitespacesAndNewlines) }
            return .init(number: slide.number, text: text)
        })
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
