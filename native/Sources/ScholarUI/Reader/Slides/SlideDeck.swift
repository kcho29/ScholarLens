import AppKit
import ImageIO
import ScholarCore

/// An opened presentation, with the size of every picture read ahead so that slides can be laid out at once.
struct SlideDeck: Sendable {
    let slides: [Presentation.Slide]
    /// For each slide, the size of its pictures as shown. nil for a picture that cannot be read.
    let pictureSizes: [[CGSize?]]

    init(_ presentation: Presentation) {
        slides = presentation.slides
        pictureSizes = presentation.slides.map { $0.images.map { Self.size(of: $0.data) } }
    }

    static func open(_ url: URL) async throws -> SlideDeck {
        let task = Task.detached(priority: .userInitiated) {
            let manager = FileManager.default, path = url.path(percentEncoded: false)
            guard manager.fileExists(atPath: path) else { throw SlidesFailure.missing }
            guard manager.isReadableFile(atPath: path) else { throw SlidesFailure.unreadable }
            let size = try? manager.attributesOfItem(atPath: path)[.size] as? NSNumber
            guard size != 0 else { throw SlidesFailure.empty }
            let deck = SlideDeck(try PPTXParser().parse(url))
            try Task.checkCancellation()
            return deck
        }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// Reads the header only.
    private static func size(of data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width >= 1, height >= 1 else { return nil }
        // Orientations 5 to 8 lie on their side.
        let isTurned = ((properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1) >= 5
        return isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
    }
}

/// Why a presentation is not showing, and what to do about it.
struct SlidesFailure: Error, Equatable {
    var title: String
    var advice: String

    static let missing = SlidesFailure(title: "This file is missing", advice: "It was moved or deleted. Remove the document from your library, then add it again.")
    static let unreadable = SlidesFailure(title: "This file can’t be read", advice: "Check that you have permission to read it, then try again.")

    static let empty = SlidesFailure(title: "This presentation is empty", advice: "The file has nothing in it. Download or export it again, then add the new copy.")

    init(title: String, advice: String) {
        self.title = title
        self.advice = advice
    }

    init(_ error: any Error) {
        switch error {
        case let failure as SlidesFailure: self = failure
        case PresentationError.notAPresentation:
            self.init(title: "This presentation can’t be opened", advice: "It may be damaged or only partly downloaded. Download or export it again, then add the new copy.")
        case let error as PresentationError:
            self.init(title: "This presentation can’t be opened", advice: error.localizedDescription)
        default: self = .unreadable
        }
    }
}

/// Finds text on slides and in their notes.
struct SlideSearch: PageSearching {
    let slides: [Presentation.Slide]

    /// Not whitespace, so that no phrase matches across the end of the slide.
    private static let separator = "\u{0}"

    func matches(of pattern: NSRegularExpression, in pages: ClosedRange<Int>) async -> [TextMatch] {
        pages.flatMap { number -> [TextMatch] in
            guard !Task.isCancelled, slides.indices.contains(number - 1) else { return [] }
            let text = Self.text(of: slides[number - 1])
            return pattern.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).map { TextMatch(page: number, range: $0.range) }
        }
    }

    static func text(of slide: Presentation.Slide) -> String { slide.paragraphs.joined(separator: "\n") + separator + slide.notes }

    /// Splits matches on one slide into ranges of its text and ranges of its notes.
    static func split(_ matches: some Sequence<TextMatch>, on slide: Presentation.Slide) -> (text: [NSRange], notes: [NSRange]) {
        let notesStart = slide.paragraphs.joined(separator: "\n").utf16.count + 1
        var text: [NSRange] = [], notes: [NSRange] = []
        for range in matches.map(\.range) {
            if range.location < notesStart { text.append(range) } else { notes.append(NSRange(location: range.location - notesStart, length: range.length)) }
        }
        return (text, notes)
    }
}
