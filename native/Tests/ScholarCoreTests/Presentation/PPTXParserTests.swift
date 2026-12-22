import Foundation
import Testing
import ZIPFoundation
@testable import ScholarCore

@Suite struct PPTXParserTests {
    private let png = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])

    @Test func followsPresentationOrderAndEachSlidesOwnNotes() throws {
        // Played 3, 1; slide3's notes are notesSlide1, which the web app would pair with the wrong slide.
        let url = try Deck.write([
            "ppt/presentation.xml": Deck.order(["rId8", "rId2"]),
            "ppt/_rels/presentation.xml.rels": Deck.rels([("rId2", "slide", "slides/slide1.xml"), ("rId8", "slide", "/ppt/slides/slide3.xml")]),
            "ppt/slides/slide1.xml": Deck.slide(Deck.shape("Second", placeholder: "title")),
            "ppt/slides/slide3.xml": Deck.slide(Deck.shape("First", placeholder: "ctrTitle") + Deck.shape("Body")),
            "ppt/slides/_rels/slide3.xml.rels": Deck.rels([("rId1", "notesSlide", "../notesSlides/notesSlide1.xml")]),
            "ppt/notesSlides/notesSlide1.xml": Deck.slide(Deck.shape("Say hello", placeholder: "body") + Deck.shape("1", placeholder: "sldNum")),
        ])
        let deck = try PPTXParser().parse(url)
        #expect(deck.slides.map(\.number) == [1, 2])
        #expect(deck.slides.map(\.title) == ["First", "Second"])
        #expect(deck.slides.map(\.paragraphs) == [["First", "Body"], ["Second"]])
        #expect(deck.slides.map(\.notes) == ["Say hello", ""])

        let text = try PPTXParser().documentText(from: url)
        #expect(text.fullText == "[Slide 1]\nFirst\nBody\n\n[Notes]\nSay hello\n\n[Slide 2]\nSecond")
        #expect(text.pages.map(\.number) == [1, 2])
    }

    @Test func joinsRunsAndSeparatesParagraphsAndBreaks() throws {
        let body = """
        <p:sp><p:txBody><a:p><a:r><a:t>Hel</a:t></a:r><a:r><a:t>lo &amp; </a:t></a:r><a:r><a:t>bye</a:t></a:r><a:br/><a:r><a:t>next</a:t></a:r></a:p>
        <a:p/><a:p><a:r><a:t>  two\u{A0} words </a:t></a:r></a:p></p:txBody></p:sp>
        """
        let slide = try #require(try PPTXParser().parse(Deck.write(single: Deck.slide(body))).slides.first)
        #expect(slide.paragraphs == ["Hello & bye next", "two words"])
        #expect(slide.title == nil)
    }

    @Test func slideNumbersAreNotText() throws {
        let body = "<p:sp><p:txBody><a:p><a:fld type=\"slidenum\"><a:rPr/><a:t>7</a:t></a:fld></a:p></p:txBody></p:sp>" + Deck.shape("Kept")
        #expect(try PPTXParser().parse(Deck.write(single: Deck.slide(body))).slides.first?.paragraphs == ["Kept"])
    }

    @Test func tablesAndGroupsKeepTheirParagraphsApart() throws {
        func cell(_ text: String) -> String { "<a:tc><a:txBody><a:p><a:r><a:t>\(text)</a:t></a:r></a:p></a:txBody></a:tc>" }
        let table = "<p:graphicFrame><a:graphic><a:graphicData><a:tbl><a:tr>\(cell("a"))\(cell("b"))</a:tr><a:tr>\(cell("c"))\(cell("d"))</a:tr></a:tbl></a:graphicData></a:graphic></p:graphicFrame>"
        let group = "<p:grpSp>\(Deck.shape("Outer"))<p:grpSp>\(Deck.shape("Inner"))</p:grpSp></p:grpSp>"
        let slide = try PPTXParser().parse(Deck.write(single: Deck.slide(Deck.shape("Title", placeholder: "title") + table + group))).slides.first
        #expect(slide?.paragraphs == ["Title", "a", "b", "c", "d", "Outer", "Inner"])
        #expect(slide?.title == "Title")
    }

    @Test func alternateContentIsReadOnce() throws {
        let body = """
        <mc:AlternateContent><mc:Choice Requires="x">\(Deck.shape("New"))</mc:Choice><mc:Fallback>\(Deck.shape("Old"))</mc:Fallback></mc:AlternateContent>
        <mc:AlternateContent><mc:Choice Requires="x"><p:other/></mc:Choice><mc:Fallback>\(Deck.shape("Only here"))</mc:Fallback></mc:AlternateContent>
        \(Deck.shape("After"))
        """
        #expect(try PPTXParser().parse(Deck.write(single: Deck.slide(body))).slides.first?.paragraphs == ["New", "Only here", "After"])
    }

    @Test func imagesResolveAndExternalOnesAreIgnored() throws {
        let blips = ["rId1", "rId2", "rId1", "rId3", "rId4", "rId5"].map { "<p:pic><p:blipFill><a:blip r:embed=\"\($0)\"/></p:blipFill></p:pic>" }.joined()
        let url = try Deck.write([
            "ppt/presentation.xml": Deck.order(["rId1"]),
            "ppt/_rels/presentation.xml.rels": Deck.rels([("rId1", "slide", "slides/slide1.xml")]),
            "ppt/slides/slide1.xml": Deck.slide(blips),
            "ppt/slides/_rels/slide1.xml.rels": Deck.rels([
                ("rId1", "image", "../media/My%20Picture.PNG"), ("rId3", "image", "../media/missing.png"),
                ("rId4", "image", "../../../../etc/passwd"), ("rId5", "slideLayout", "../media/My%20Picture.PNG"),
            ], external: [("rId2", "image", "https://example.com/tracker.png")]),
        ], media: ["ppt/media/My Picture.png": png])
        let images = try #require(try PPTXParser().parse(url).slides.first).images
        #expect(images == [.init(name: "My Picture.PNG", data: png, type: "image/png")])
    }

    @Test func missingAndBrokenSlidesKeepTheirNumbers() throws {
        let url = try Deck.write([
            "ppt/presentation.xml": Deck.order(["rId1", "rId2", "rId3", "rId4"]),
            "ppt/_rels/presentation.xml.rels": Deck.rels([("rId1", "slide", "slides/slide1.xml"), ("rId2", "slide", "slides/gone.xml"), ("rId4", "slide", "slides/slide4.xml")]),
            "ppt/slides/slide1.xml": "this is not xml",
            "ppt/slides/slide4.xml": Deck.slide(Deck.shape("Fine")),
        ])
        let deck = try PPTXParser().parse(url)
        #expect(deck.slides.map(\.isUnreadable) == [true, true, true, false])
        #expect(deck.slides.last?.number == 4)
        #expect(deck.documentText.pages[1].text == "")
        #expect(deck.slides[1].text == "Error loading slide 2")
    }

    @Test func fallsBackToFileNamesWithoutAnIndex() throws {
        let url = try Deck.write(["ppt/slides/slide10.xml": Deck.slide(Deck.shape("Ten")), "ppt/slides/slide2.xml": Deck.slide(Deck.shape("Two"))])
        #expect(try PPTXParser().parse(url).slides.map(\.paragraphs) == [["Two"], ["Ten"]])
    }

    @Test func anEmptyDeckHasNoSlides() throws {
        #expect(try PPTXParser().parse(Deck.write(["ppt/presentation.xml": Deck.order([])])).slides.isEmpty)
    }

    @Test func rejectsOtherFiles() throws {
        #expect(throws: PresentationError.notAPresentation) { try PPTXParser().parse(Deck.write(["word/document.xml": "<x/>"])) }
        #expect(throws: PresentationError.notAPresentation) { try PPTXParser().parse(Deck.write(raw: Data("plain text".utf8))) }
        #expect(throws: PresentationError.notAPresentation) { try PPTXParser().parse(Deck.write(raw: Data())) }
        #expect(throws: PresentationError.passwordProtectedOrOldFormat) {
            try PPTXParser().parse(Deck.write(raw: Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 600)))
        }
    }

    @Test func decompressionIsBounded() throws {
        var limits = PPTXArchive.Limits()
        limits.xmlPart = 20_000
        limits.mediaPart = 1_000
        let files = [
            "ppt/presentation.xml": Deck.order(["rId1", "rId2"]),
            "ppt/_rels/presentation.xml.rels": Deck.rels([("rId1", "slide", "slides/slide1.xml"), ("rId2", "slide", "slides/slide2.xml")]),
            "ppt/slides/slide1.xml": Deck.slide(Deck.shape(String(repeating: "A", count: 200_000))),
            "ppt/slides/slide2.xml": Deck.slide(Deck.shape("Small") + "<a:blip r:embed=\"rId1\"/>"),
            "ppt/slides/_rels/slide2.xml.rels": Deck.rels([("rId1", "image", "../media/bomb.png")]),
        ]
        let deck = try PPTXParser(limits: limits).parse(Deck.write(files, media: ["ppt/media/bomb.png": Data(count: 500_000)]))
        #expect(deck.slides.map(\.isUnreadable) == [true, false])
        #expect(deck.slides[1].images.isEmpty)
        limits.entries = 2
        let tight = limits
        #expect(throws: PresentationError.tooLarge) { try PPTXParser(limits: tight).parse(Deck.write(files)) }
    }

    @Test func entitiesAreNotExpandedFromFilesOrBombs() throws {
        let external = "<!DOCTYPE s [<!ENTITY x SYSTEM \"file:///etc/hosts\">]>" + Deck.slide(Deck.shape("a&x;b"))
        #expect(try !PPTXParser().parse(Deck.write(single: external)).documentText.fullText.contains("localhost"))
        let levels = (1...12).map { "<!ENTITY l\($0) \"\(String(repeating: "&l\($0 - 1);", count: 10))\">" }.joined()
        let bomb = "<!DOCTYPE s [<!ENTITY l0 \"lol\">\(levels)]>" + Deck.slide(Deck.shape("&l12;"))
        #expect(try PPTXParser().parse(Deck.write(single: bomb)).documentText.fullText.count < 20_000_000)
    }

    @Test func damagedArchivesNeverCrash() throws {
        let url = try Deck.write([
            "ppt/presentation.xml": Deck.order(["rId1"]),
            "ppt/_rels/presentation.xml.rels": Deck.rels([("rId1", "slide", "slides/slide1.xml")]),
            "ppt/slides/slide1.xml": Deck.slide(Deck.shape("Hello") + "<a:blip r:embed=\"rId1\"/>"),
            "ppt/slides/_rels/slide1.xml.rels": Deck.rels([("rId1", "image", "../media/a.png")]),
        ], media: ["ppt/media/a.png": png])
        let original = try Data(contentsOf: url)
        var random = SystemRandomNumberGenerator()
        for _ in 0..<600 {
            var bytes = original
            if Bool.random() { bytes = bytes.prefix(Int.random(in: 0..<bytes.count, using: &random)) }
            for _ in 0..<Int.random(in: 1...8) where !bytes.isEmpty {
                bytes[Int.random(in: 0..<bytes.count)] = UInt8.random(in: 0...255)
            }
            try bytes.write(to: url)
            _ = try? PPTXParser().parse(url)
        }
    }

    @Test func targetsResolveInsideThePackage() {
        #expect(PPTXArchive.resolve("../media/a.png", from: "ppt/slides") == "ppt/media/a.png")
        #expect(PPTXArchive.resolve("/ppt/media/a.png", from: "ppt/slides") == "ppt/media/a.png")
        #expect(PPTXArchive.resolve("./a.png", from: "") == "a.png")
        #expect(PPTXArchive.resolve("../../../a.png", from: "ppt/slides") == nil)
        #expect(PPTXArchive.resolve("file:///etc/hosts", from: "ppt") == nil)
    }
}

/// Writes small decks to a temporary folder.
enum Deck {
    private static let relationshipType = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"

    static func slide(_ body: String) -> String {
        """
        <p:sld xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006">\
        <p:cSld><p:spTree>\(body)</p:spTree></p:cSld></p:sld>
        """
    }

    static func shape(_ text: String, placeholder: String? = nil) -> String {
        let ph = placeholder.map { "<p:nvPr><p:ph type=\"\($0)\"/></p:nvPr>" } ?? ""
        return "<p:sp><p:nvSpPr>\(ph)</p:nvSpPr><p:txBody><a:p><a:r><a:t>\(text)</a:t></a:r></a:p></p:txBody></p:sp>"
    }

    static func order(_ ids: [String]) -> String {
        let list = ids.enumerated().map { "<p:sldId id=\"\(256 + $0.offset)\" r:id=\"\($0.element)\"/>" }.joined()
        return "<p:presentation xmlns:p=\"p\" xmlns:r=\"r\"><p:sldIdLst>\(list)</p:sldIdLst></p:presentation>"
    }

    static func rels(_ list: [(String, String, String)], external: [(String, String, String)] = []) -> String {
        let internals = list.map { "<Relationship Id=\"\($0.0)\" Type=\"\(relationshipType)\($0.1)\" Target=\"\($0.2)\"/>" }
        let externals = external.map { "<Relationship Id=\"\($0.0)\" Type=\"\(relationshipType)\($0.1)\" Target=\"\($0.2)\" TargetMode=\"External\"/>" }
        return "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\((internals + externals).joined())</Relationships>"
    }

    static func write(single slide: String) throws -> URL {
        try write([
            "ppt/presentation.xml": order(["rId1"]),
            "ppt/_rels/presentation.xml.rels": rels([("rId1", "slide", "slides/slide1.xml")]),
            "ppt/slides/slide1.xml": slide,
        ])
    }

    static func write(_ files: [String: String], media: [String: Data] = [:]) throws -> URL {
        let url = temporaryFile()
        let archive = try Archive(url: url, accessMode: .create)
        for (path, data) in files.mapValues({ Data($0.utf8) }).merging(media, uniquingKeysWith: { $1 }) {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count), compressionMethod: .deflate) { position, size in
                data.subdata(in: Int(position)..<Int(position) + size)
            }
        }
        return url
    }

    static func write(raw: Data) throws -> URL {
        let url = temporaryFile()
        try raw.write(to: url)
        return url
    }

    private static func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "deck-\(UUID().uuidString).pptx")
    }
}
