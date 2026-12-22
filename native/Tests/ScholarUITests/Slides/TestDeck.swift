import AppKit
import ZIPFoundation

/// Writes `.pptx` files to a temporary folder.
enum TestDeck {
    struct Slide {
        var title: String?
        var paragraphs: [String] = []
        var pictures: [Data] = []
        var notes: String?
        var isDamaged = false
    }

    private static let types = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

    static func make(_ slides: [Slide]) throws -> URL {
        var files: [String: Data] = [:]
        func add(_ path: String, _ xml: String) { files[path] = Data(xml.utf8) }
        let ids = slides.indices.map { "<p:sldId id=\"\(256 + $0)\" r:id=\"rId\($0 + 1)\"/>" }.joined()
        add("ppt/presentation.xml", "<p:presentation xmlns:p=\"p\" xmlns:r=\"r\"><p:sldIdLst>\(ids)</p:sldIdLst></p:presentation>")
        add("ppt/_rels/presentation.xml.rels", relationships(slides.indices.map { ("rId\($0 + 1)", "slide", "slides/slide\($0 + 1).xml") }))
        for (index, slide) in slides.enumerated() {
            let number = index + 1
            var body = slide.title.map { shape([$0], placeholder: "title") } ?? ""
            if !slide.paragraphs.isEmpty { body += shape(slide.paragraphs) }
            var links: [(String, String, String)] = []
            for (item, data) in slide.pictures.enumerated() {
                let name = "image\(number)-\(item).png"
                files["ppt/media/\(name)"] = data
                links.append(("pic\(item)", "image", "../media/\(name)"))
                body += "<p:pic><p:blipFill><a:blip r:embed=\"pic\(item)\"/></p:blipFill></p:pic>"
            }
            if let notes = slide.notes {
                links.append(("notes", "notesSlide", "../notesSlides/notesSlide\(number).xml"))
                add("ppt/notesSlides/notesSlide\(number).xml", page(shape(notes.components(separatedBy: "\n"), placeholder: "body")))
            }
            add("ppt/slides/slide\(number).xml", slide.isDamaged ? "not xml" : page(body))
            add("ppt/slides/_rels/slide\(number).xml.rels", relationships(links))
        }
        let url = temporaryFile()
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in files {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    static func raw(_ data: Data) throws -> URL {
        let url = temporaryFile()
        try data.write(to: url)
        return url
    }

    /// One flat colour with a darker band across the middle.
    static func picture(_ width: Int, _ height: Int, _ color: NSColor = .systemTeal) -> Data {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        context.setFillColor(color.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(gray: 0, alpha: 0.35))
        context.fill(CGRect(x: 0, y: height * 2 / 5, width: width, height: height / 5))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) } ?? Data()
    }

    private static func page(_ body: String) -> String {
        """
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><p:cSld><p:spTree>\(body)</p:spTree></p:cSld></p:sld>
        """
    }

    private static func shape(_ paragraphs: [String], placeholder: String? = nil) -> String {
        let kind = placeholder.map { "<p:nvPr><p:ph type=\"\($0)\"/></p:nvPr>" } ?? ""
        return "<p:sp><p:nvSpPr>\(kind)</p:nvSpPr><p:txBody>" + paragraphs.map { "<a:p><a:r><a:t>\($0)</a:t></a:r></a:p>" }.joined() + "</p:txBody></p:sp>"
    }

    private static func relationships(_ list: [(String, String, String)]) -> String {
        "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + list.map { "<Relationship Id=\"\($0.0)\" Type=\"\(types)\($0.1)\" Target=\"\($0.2)\"/>" }.joined() + "</Relationships>"
    }

    private static func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "slides-\(UUID().uuidString).pptx")
    }
}
