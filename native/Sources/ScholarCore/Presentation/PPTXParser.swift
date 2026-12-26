import Foundation

/// Reads `.pptx` files. Synchronous and possibly slow, so call it off the main thread.
public struct PPTXParser: Sendable {
    private let limits: PPTXArchive.Limits

    public init() { limits = .init() }
    init(limits: PPTXArchive.Limits) { self.limits = limits }

    public func parse(_ url: URL) throws -> Presentation { try parse(url, includesImages: true) }

    /// The text alone, without decompressing pictures.
    public func documentText(from url: URL) throws -> DocumentText {
        try parse(url, includesImages: false).documentText
    }

    /// Reads only the list of slides.
    public func slideCount(of url: URL) throws -> Int {
        var archive = try PPTXArchive(url: url, limits: limits)
        return try slidePaths(in: &archive).count
    }

    /// One library preview reads just the requested slide, without decompressing the entire deck or its images.
    public func previewText(ofSlide number: Int, in url: URL) throws -> String? {
        var archive = try PPTXArchive(url: url, limits: limits)
        let paths = try slidePaths(in: &archive)
        guard number > 0, number <= paths.count, let path = paths[number - 1], let data = archive.xml(path) else { return nil }
        let reader = SlideReader()
        guard reader.read(data), !reader.paragraphs.isEmpty else { return nil }
        return reader.paragraphs.joined(separator: "\n")
    }

    private func parse(_ url: URL, includesImages: Bool) throws -> Presentation {
        var archive = try PPTXArchive(url: url, limits: limits)
        var media: [String: Presentation.Image?] = [:]
        var slides: [Presentation.Slide] = []

        for (index, path) in try slidePaths(in: &archive).enumerated() {
            try Task.checkCancellation()
            let number = index + 1
            let reader = SlideReader()
            guard let path, let data = archive.xml(path), reader.read(data) else {
                slides.append(.init(number: number, isUnreadable: true))
                continue
            }
            let relationships = archive.relationships(of: path)
            let title = reader.titleParts.joined(separator: " ")
            var slide = Presentation.Slide(number: number, title: title.isEmpty ? nil : title, paragraphs: reader.paragraphs)

            if let notes = relationships.values.first(where: { $0.type.hasSuffix("/notesSlide") }), let data = archive.xml(notes.target) {
                let reader = SlideReader(isNotes: true)
                if reader.read(data) { slide.notes = reader.paragraphs.joined(separator: "\n") }
            }
            if includesImages {
                var seen: Set<String> = []
                for id in reader.imageIDs {
                    guard let relationship = relationships[id], relationship.type.hasSuffix("/image"),
                          seen.insert(relationship.target).inserted else { continue }
                    let image = media[relationship.target] ?? Self.image(at: relationship.target, in: &archive)
                    media[relationship.target] = .some(image)
                    if let image { slide.images.append(image) }
                }
            }
            slides.append(slide)
        }
        return Presentation(slides: slides)
    }

    /// nil entries are slides the deck lists but does not contain.
    private func slidePaths(in archive: inout PPTXArchive) throws -> [String?] {
        let root = archive.relationships(of: "").values.first { $0.type.hasSuffix("/officeDocument") }?.target ?? "ppt/presentation.xml"
        if let data = archive.xml(root) {
            let ids = SlideOrderReader.ids(in: data)
            let relationships = archive.relationships(of: root)
            let paths = ids.map { id in relationships[id].flatMap { $0.type.hasSuffix("/slide") ? $0.target : nil } }
            if paths.contains(where: { $0 != nil }) { return paths }
        }
        // The index is missing or damaged, so fall back to file names.
        let numbered = archive.paths.compactMap { path in
            path.wholeMatch(of: /ppt\/slides\/slide(\d+)\.xml/).flatMap { Int($0.1) }.map { (number: $0, path: path) }
        }
        if numbered.isEmpty, archive.xml(root) == nil { throw PresentationError.notAPresentation }
        return numbered.sorted { $0.number < $1.number }.map(\.path)
    }

    private static func image(at path: String, in archive: inout PPTXArchive) -> Presentation.Image? {
        guard let data = archive.media(path), !data.isEmpty else { return nil }
        let name = (path as NSString).lastPathComponent
        return .init(name: name, data: data, type: imageType(of: data, name: name))
    }

    private static func imageType(of data: Data, name: String) -> String {
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return "image/jpeg" }
        if data.starts(with: Data("GIF8".utf8)) { return "image/gif" }
        if data.starts(with: [0x49, 0x49, 0x2A, 0x00]) || data.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return "image/tiff" }
        if data.starts(with: Data("RIFF".utf8)), data.dropFirst(8).starts(with: Data("WEBP".utf8)) { return "image/webp" }
        switch (name as NSString).pathExtension.lowercased() {
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "bmp": return "image/bmp"
        case "svg": return "image/svg+xml"
        case "emf": return "image/emf"
        case "wmf": return "image/wmf"
        default: return "application/octet-stream"
        }
    }
}
