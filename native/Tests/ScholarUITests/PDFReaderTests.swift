import AppKit
import CoreImage
import PDFKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

extension WholeWindow { @MainActor @Suite(.serialized) struct PDFReaderTests {
    /// A reader in an offscreen window, opened and ready unless the file prevents it.
    struct Fixture {
        let model: AppModel
        let session: ReaderSession
        let reader: PDFReaderController
        let window: NSWindow
    }

    private func open(_ url: URL, page: Int = 1, layout: PageLayout = .paired, size: CGSize = CGSize(width: 900, height: 700)) async throws -> Fixture {
        await AnnotationHost.startApplication()
        let model = AppModel(services: .stub())
        await model.load()
        let document = Document(name: "paper.pdf", kind: .pdf)
        #expect(await model.addDocument(document, data: Data()))
        let session = ReaderSession(document: document, fileURL: url, page: page)
        let reader = PDFReaderController(session: session, model: model, preferences: .none)
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        reader.setLayout(layout)
        reader.pdfView.frame = CGRect(origin: .zero, size: size)
        window.contentView?.addSubview(reader.pdfView)
        await reader.open()
        return Fixture(model: model, session: session, reader: reader, window: window)
    }

    private func currentPage(_ reader: PDFReaderController) -> Int? {
        reader.pdfView.currentPage.flatMap { reader.pdfView.document?.index(for: $0) }.map { $0 + 1 }
    }

    // MARK: Pages

    @Test func opensWithOneUncroppedPage() async throws {
        let session = ReaderSession(document: Document(name: "a.pdf", kind: .pdf), fileURL: try TestPDF.numbered(3), page: 1)
        let reader = PDFReaderController(session: session, model: AppModel(services: .stub()), preferences: .none)
        #expect(reader.layout == .single)
        #expect(reader.crop == 0)
    }

    @Test func cropAndLayoutAreRemembered() throws {
        // A path keeps the file out of the user's own preferences.
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appending(path: "preferences").path
        func reader() throws -> PDFReaderController {
            let session = ReaderSession(document: Document(name: "a.pdf", kind: .pdf), fileURL: try TestPDF.numbered(3), page: 1)
            return PDFReaderController(session: session, model: AppModel(services: .stub()), preferences: ReaderPreferences(defaults: UserDefaults(suiteName: path)))
        }
        let first = try reader()
        first.setCrop(8)
        first.setLayout(.book)
        let second = try reader()
        #expect(second.crop == 8 && second.layout == .book)
    }

    @Test func aHeadingLowOnAPageKeepsItsPage() async throws {
        let f = try await open(TestPDF.numbered(6), page: 4, layout: .single)
        defer { f.reader.close(); f.window.close() }
        f.reader.setZoom(.fitWidth)
        var heading = DocumentSection(title: "Low", startPage: 3, endPage: 3, level: 0)
        heading.startOffset = 85
        f.session.finishLoading(.init(text: .init(pages: []), sections: [heading]))
        f.reader.go(to: 3, showing: nil, section: 0)
        #expect(f.session.currentPage == 3 && f.reader.returnPage == 4)
        try await Task.sleep(for: .milliseconds(600))
        #expect(f.session.currentPage == 3 && f.reader.returnPage == 4)
    }

    @Test func theReaderDrawsAndMakesAnnotations() async throws {
        let f = try await open(TestPDF.numbered(4))
        let annotations = try #require(f.reader.annotations)
        try await wait { annotations.overlays[0] != nil }
        #expect(annotations.overlays[0] != nil)
        let match = try #require(f.reader.pdfView.document?.page(at: 0)?.selection(for: NSRange(location: 0, length: 4)))
        f.reader.pdfView.setCurrentSelection(match, animate: false)
        annotations.perform(.highlight(.blue))
        let saved = try #require(f.model.annotations(for: f.session.document.id).first)
        #expect(saved.color == .blue && saved.page == 1 && saved.text == match.string)
        f.reader.close()
        #expect(f.reader.annotations == nil && annotations.overlays.isEmpty)
    }

    @Test func turnsBySpread() async throws {
        let f = try await open(TestPDF.numbered(6))
        defer { f.reader.close(); f.window.close() }
        #expect(f.session.pageCount == 6)
        #expect(f.reader.pdfView.displayMode == .twoUpContinuous)
        #expect(f.reader.spread == 1...2 && currentPage(f.reader) == 1)
        f.reader.nextPage()
        #expect(f.session.currentPage == 3 && f.reader.spread == 3...4 && currentPage(f.reader) == 3)
        f.reader.setLayout(.book)
        #expect(f.reader.pdfView.displayMode == .twoUpContinuous && f.reader.pdfView.displaysAsBook)
        #expect(f.session.currentPage == 3 && f.reader.spread == 2...3 && currentPage(f.reader) == 3)
        f.reader.nextPage()
        f.reader.nextPage()
        #expect(f.reader.spread == 6...6 && currentPage(f.reader) == 6)
        #expect(!f.reader.canGoForward)
        f.reader.nextPage()
        #expect(f.session.currentPage == 6)
        f.reader.go(to: 1)
        #expect(f.reader.spread == 1...1 && currentPage(f.reader) == 1)
        f.reader.setLayout(.single)
        #expect(f.reader.pdfView.displayMode == .singlePageContinuous)
        f.reader.nextPage()
        #expect(f.reader.spread == 2...2 && currentPage(f.reader) == 2)
    }

    @Test func verticalScrollingMovesContinuouslyAcrossPages() async throws {
        let f = try await open(TestPDF.numbered(6), page: 1, layout: .single, size: CGSize(width: 720, height: 600))
        defer { f.reader.close(); f.window.close() }
        let scroll = try #require(f.reader.pdfView.documentView?.enclosingScrollView)
        let docHeight = scroll.documentView?.bounds.height ?? 0
        #expect(docHeight > scroll.contentView.bounds.height * 3, "continuous mode lays out all pages vertically for trackpad scrolling")
        let clip = scroll.contentView
        let targetY = clip.isFlipped ? docHeight * 0.55 : docHeight * 0.45
        clip.scroll(to: clip.constrainBoundsRect(CGRect(x: 0, y: targetY, width: clip.bounds.width, height: clip.bounds.height)).origin)
        scroll.reflectScrolledClipView(clip)
        try await wait { f.session.currentPage > 1 }
        #expect(f.session.currentPage > 1)
    }

    @Test func aDetourRestoresThePassageAfterZoomAndSeveralJumps() async throws {
        let f = try await open(TestPDF.numbered(9), page: 2, layout: .single, size: CGSize(width: 720, height: 500))
        defer { f.reader.close(); f.window.close() }
        let reader = f.reader, pdf = reader.pdfView
        reader.setZoom(.scale(2))
        pdf.layoutDocumentView()
        let scroll = try #require(pdf.documentView?.enclosingScrollView)
        let page = try #require(pdf.document?.page(at: 1))
        let clip = scroll.contentView
        func center() -> CGPoint {
            let point = CGPoint(x: clip.bounds.midX, y: clip.bounds.midY)
            return pdf.convert(pdf.convert(point, from: clip), to: page)
        }
        let top = center()
        let middle = CGPoint(x: clip.bounds.minX + 80, y: clip.bounds.minY + (clip.isFlipped ? 300 : -300))
        clip.scroll(to: middle)
        scroll.reflectScrolledClipView(clip)
        let atReading = center()
        #expect(abs(atReading.y - top.y) > 50)
        #expect(reader.returnPage == nil)
        reader.go(to: 7, showing: nil)
        #expect(reader.returnPage == 2 && f.session.currentPage == 7)
        reader.jump(to: 8)
        reader.setZoom(.scale(1.8))
        reader.nextPage()
        #expect(reader.returnPage == 2 && f.session.currentPage == 9)
        reader.returnToReading()
        #expect(reader.returnPage == nil && f.session.currentPage == 2)
        #expect(abs(center().x - atReading.x) < 2 && abs(center().y - atReading.y) < 2)
        reader.nextPage()
        #expect(reader.returnPage == nil, "turning pages is ordinary reading")
        reader.go(toTyped: "6")
        #expect(reader.returnPage == 3)
        reader.keepReadingHere()
        reader.returnToReading()
        #expect(reader.returnPage == nil && f.session.currentPage == 6)
    }

    @Test func jumpingBetweenTwoHeadingsOnTheSamePageAndReturning() async throws {
        let f = try await open(TestPDF.numbered(3), layout: .single, size: CGSize(width: 620, height: 420))
        defer { f.reader.close(); f.window.close() }
        var a = DocumentSection(title: "Assumptions", startPage: 1, endPage: 1, level: 0)
        var b = DocumentSection(title: "Proof", startPage: 1, endPage: 1, level: 0)
        a.startOffset = 12
        b.startOffset = 78
        f.session.finishLoading(.init(text: .init(pages: []), sections: [a, b]))
        #expect(f.session.sections.heading(at: 1, offset: 23) == 0)
        #expect(f.session.sections.heading(at: 1, offset: 79) == 1)
        let reader = f.reader, pdf = reader.pdfView
        reader.setZoom(.scale(2))
        reader.go(to: 1)
        let page = try #require(pdf.document?.page(at: 0))
        let geometry = PageGeometry(page: page)
        func bounds() -> PercentRect { geometry.percentRect(from: pdf.convert(pdf.bounds, to: page)) }
        let original = bounds()
        #expect(original.y + original.height < 78)
        f.session.go(toSection: 1)
        reader.go(to: 1, showing: nil, section: f.session.navigationSection)
        #expect(f.session.currentSection == 1 && reader.returnPage == 1)
        #expect(bounds().y <= 78 && bounds().y + bounds().height > 78)
        reader.returnToReading()
        #expect(f.session.currentSection == 0 && reader.returnPage == nil)
        #expect(abs(bounds().y - original.y) < 1)
        f.session.go(to: 2)
        #expect(f.session.navigationSection == nil)
    }

    @Test func theReadingMapUsesRealHeadingsAndMarkLocations() {
        let map = ReadingMap(count: 5, sections: [
            .init(title: "Method", startPage: 2, endPage: 4, level: 0),
            .init(title: "Study design", startPage: 3, endPage: 3, level: 1),
        ], annotations: [
            .init(kind: .highlight, page: 4, text: "From the paper"),
            .init(kind: .comment, page: 2, text: "Quote", note: "Our own\n question"),
            .init(kind: .assistant(.explain), page: 2, text: "Quote", prompt: "Why?"),
            .init(kind: .assistant(.explain), page: 2, text: "Quoted", messages: [
                .init(role: .user, content: "internal", isHidden: true), .init(role: .user, content: "How?")
            ]),
            .init(kind: .highlight, page: 0), .init(kind: .comment, page: 6),
        ])
        #expect(map.markedPages == [2, 4])
        #expect(map.marks[2]?.map(ReadingMap.excerpt) == ["Our own question", "Why?", "How?"])
        #expect(map.section(at: 1) == nil && map.section(at: 5) == nil)
        #expect(map.section(at: 3) == "Study design" && map.section(at: 4) == "Method")
        #expect([-10, 0, 19, 20, 39, 88, 100, 115].compactMap { map.page(at: CGFloat($0), width: 100) } == [1, 1, 1, 2, 2, 5, 5, 5])
        #expect(map.page(at: .nan, width: 100) == nil && map.page(at: 0, width: 0) == nil)
        #expect(ReadingMap(count: 0, sections: [], annotations: []).page(at: 1, width: 10) == nil)
    }

    @Test func themedPDFSyncsLightAndDarkPaper() async throws {
        let f = try await open(TestPDF.numbered(2), layout: .single)
        defer { f.reader.close(); f.window.close() }
        let pdfView = f.reader.pdfView

        func filteredLayers() -> [CALayer] {
            guard let root = pdfView.documentView?.layer else { return [] }
            var found: [CALayer] = []
            func visit(_ layer: CALayer) {
                if layer.name == "backgroundLayer" || layer.name == "tilesLayer" { found.append(layer) }
                for sub in layer.sublayers ?? [] { visit(sub) }
            }
            visit(root)
            return found
        }

        try await wait { !filteredLayers().isEmpty }
        pdfView.syncAppearance(isDark: false)
        let lightLayers = filteredLayers()
        #expect(lightLayers.contains { $0.name == "backgroundLayer" })
        #expect(lightLayers.contains { $0.name == "tilesLayer" })
        #expect(lightLayers.allSatisfy { $0.filters == nil })

        pdfView.syncAppearance(isDark: true)
        let darkLayers = filteredLayers()
        #expect(pdfView.layerUsesCoreImageFilters)
        #expect(darkLayers.allSatisfy { ($0.filters?.count ?? 0) == 5 })

        // Verify the GPU filter maps pure white to Stone dark sheet and black to Stone dark ink without seam.
        let ciCtx = CIContext()
        func run(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> (Int, Int, Int) {
            let cg = CGColor(colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, components: [r, g, b, 1])!
            var img = CIImage(color: CIColor(cgColor: cg)).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
            for filter in DarkPaper.makeFilters() {
                filter.setValue(img, forKey: kCIInputImageKey)
                img = filter.outputImage ?? img
            }
            var px = [UInt8](repeating: 0, count: 4)
            ciCtx.render(img, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
            return (Int(px[0]), Int(px[1]), Int(px[2]))
        }
        let paper = run(1, 1, 1), ink = run(0, 0, 0)
        #expect(paper.0 < 35 && paper.1 < 35 && paper.2 < 45)
        #expect(ink.0 > 230 && ink.1 > 230 && ink.2 > 240)

        // Explicit PaperAppearance overrides app appearance.
        f.reader.setPaperAppearance(.light)
        #expect(!pdfView.isDarkPaper)
        f.reader.setPaperAppearance(.dark)
        #expect(pdfView.isDarkPaper)
        f.reader.setPaperAppearance(.matchApp)
    }

    @Test func ocrRecognizesTextOnScannedImagePDF() async throws {
        // Build a scanned-style image-only PDF with zero text objects.
        let pageSize = CGSize(width: 600, height: 400)
        let raster = try #require(CGContext(
            data: nil, width: 1200, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        raster.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        raster.fill(CGRect(x: 0, y: 0, width: 1200, height: 800))
        let prev = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: raster, flipped: false)
        NSAttributedString(string: "Quantum Attention Architecture", attributes: [
            .font: NSFont.systemFont(ofSize: 48, weight: .bold),
            .foregroundColor: NSColor.black,
        ]).draw(at: CGPoint(x: 100, y: 420))
        NSGraphicsContext.current = prev
        let image = try #require(raster.makeImage())

        let url = TestPDF.url()
        var box = CGRect(origin: .zero, size: pageSize)
        let pdfCtx = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        pdfCtx.beginPDFPage(nil)
        pdfCtx.draw(image, in: box)
        pdfCtx.endPDFPage()
        pdfCtx.closePDF()

        let before = try #require(PDFDocument(url: url))
        let beforeText = (before.page(at: 0)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(beforeText.isEmpty)

        let result = try await PDFOCR.recognize(url: url, password: nil) { _, _ in }
        #expect(result.recognizedPages == 1)
        let after = try #require(PDFDocument(data: result.data))
        let recognized = after.page(at: 0)?.string ?? ""
        #expect(recognized.localizedStandardContains("Quantum"))
        #expect(recognized.localizedStandardContains("Attention"))
    }

    /// The first page is a scan, turned and cropped; the second has text, a link and a heading that lead to the first.
    private func partlyScanned() throws -> URL {
        let scan = try #require(PDFDocument(url: TestPDF.make(["Recurrent networks were slow\nAttention made them faster"], size: CGSize(width: 400, height: 300)))?.page(at: 0))
        let picture = try #require(scan.thumbnail(of: CGSize(width: 1600, height: 1200), for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil))
        let url = TestPDF.url()
        var box = CGRect(x: 0, y: 0, width: 300, height: 400)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        // Lies on its side in the file, as many scanners leave it.
        context.translateBy(x: 300, y: 0)
        context.rotate(by: .pi / 2)
        context.draw(picture, in: CGRect(x: 0, y: 0, width: 400, height: 300))
        context.endPDFPage()
        context.closePDF()
        let text = try #require(PDFDocument(url: TestPDF.make(["A page that already has selectable text of its own."]))?.page(at: 0))
        return try TestPDF.edit(url) { document in
            let first = document.page(at: 0)!
            first.rotation = 90
            first.setBounds(CGRect(x: 10, y: 5, width: 285, height: 390), for: .cropBox)
            document.insert(text, at: 1)
            let link = PDFAnnotation(bounds: CGRect(x: 72, y: 700, width: 80, height: 14), forType: .link, withProperties: nil)
            link.action = PDFActionGoTo(destination: PDFDestination(page: first, at: CGPoint(x: 20, y: 210)))
            text.addAnnotation(link)
            let root = PDFOutline(), heading = PDFOutline()
            heading.label = "Scan"
            heading.destination = PDFDestination(page: first, at: CGPoint(x: 20, y: 210))
            root.insertChild(heading, at: 0)
            document.outlineRoot = root
        }
    }

    @Test(arguments: [false, true]) func newPagesKeepLinksHeadingsAndGeometry(dark: Bool) async throws {
        let url = try partlyScanned()
        let before = try #require(PDFDocument(url: url))
        let data: Data
        if dark { data = try await PDFDarkConverter.convert(url: url, password: nil) { _, _ in } } else {
            let result = try await PDFOCR.recognize(url: url, password: nil) { _, total in #expect(total == 1) }
            #expect(result.recognizedPages == 1)
            data = result.data
        }
        let after = try #require(PDFDocument(data: data))
        #expect(after.pageCount == 2)
        for index in 0..<2 {
            let old = try #require(before.page(at: index)), new = try #require(after.page(at: index))
            #expect(new.rotation == old.rotation && new.bounds(for: .cropBox) == old.bounds(for: .cropBox) && new.bounds(for: .mediaBox) == old.bounds(for: .mediaBox))
        }
        let first = try #require(after.page(at: 0)), second = try #require(after.page(at: 1))
        let heading = try #require(after.outlineRoot?.child(at: 0)?.destination)
        #expect(heading.page === first && heading.point == CGPoint(x: 20, y: 210))
        let link = try #require(second.annotations.first { $0.type == "Link" })
        #expect(((link.action as? PDFActionGoTo)?.destination ?? link.destination)?.page === first)
        #expect(second.string?.components(separatedBy: "selectable text").count == 2)
        guard !dark else { return }
        // On the page turned upright, the second line is below the first and as long as in the picture.
        let words = try #require(after.findString("Attention made them faster", withOptions: .caseInsensitive).first)
        let line = PageGeometry(page: first).percentRect(from: words.bounds(for: first))
        #expect(line.width > line.height * 4 && line.y > 20 && line.y < 45)
    }

    @Test func recognizingLeavesAPDFWithTextAlone() async throws {
        let url = try TestPDF.make(["This page has more than enough selectable text."])
        await #expect(throws: PDFOCR.Failure.nothingToRecognize) { try await PDFOCR.recognize(url: url, password: nil) { _, _ in } }
    }

    @Test func aPDFThatMayNotBeChangedSaysSo() async throws {
        let restricted = try TestPDF.edit(partlyScanned(), options: [.ownerPasswordOption: "own", .accessPermissionsOption: 0]) { _ in }
        #expect(PDFDocument(url: restricted)?.isLocked == false)
        await #expect(throws: PDFOCR.Failure.restricted) { try await PDFOCR.recognize(url: restricted, password: nil) { _, _ in } }
        await #expect(throws: PDFDarkConverter.Failure.restricted) { try await PDFDarkConverter.convert(url: restricted, password: nil) { _, _ in } }
    }

    /// Typed text is black, so on the dark page it has to turn light with the rest.
    @Test(arguments: [0, 90]) func markupIsReadableInTheDarkCopy(rotation: Int) async throws {
        let box = CGRect(x: 100, y: 300, width: 300, height: 60)
        let url = try TestPDF.edit(TestPDF.make(["A line of the paper."])) { document in
            let page = document.page(at: 0)!
            page.rotation = rotation
            page.setBounds(CGRect(x: 40, y: 30, width: 500, height: 700), for: .cropBox)
            let typed = PDFAnnotation(bounds: box, forType: .freeText, withProperties: nil)
            typed.contents = "REMARK"
            typed.font = .boldSystemFont(ofSize: 48)
            typed.fontColor = .black
            typed.color = .clear
            page.addAnnotation(typed)
            let mark = PDFAnnotation(bounds: CGRect(x: 100, y: 500, width: 100, height: 20), forType: .highlight, withProperties: nil)
            mark.contents = "Check this"
            page.addAnnotation(mark)
            let link = PDFAnnotation(bounds: CGRect(x: 100, y: 600, width: 50, height: 20), forType: .link, withProperties: nil)
            link.url = URL(string: "https://example.org")
            page.addAnnotation(link)
        }
        let after = try #require(PDFDocument(data: await PDFDarkConverter.convert(url: url, password: nil) { _, _ in }))
        let page = try #require(after.page(at: 0))
        #expect(page.annotations.filter { $0.type != "Popup" }.compactMap(\.type).sorted() == ["Link", "Text"])
        #expect(page.annotations.first { $0.type == "Text" }?.contents == "Check this")

        // The part of the page that holds the remark, measured on the page itself, so a wrong turn or shift would miss it.
        let context = try #require(CGContext(data: nil, width: 300, height: 60, bitsPerComponent: 8, bytesPerRow: 1200, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.translateBy(x: -box.minX, y: -box.minY)
        context.drawPDFPage(try #require(page.pageRef))
        let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
        let red = (0..<18_000).map { bytes[$0 * 4] }
        #expect(red.filter { $0 > 170 }.count > 1000, "light letters")
        #expect(red.filter { $0 < 80 }.count > 9000, "on dark paper")
    }

    @Test func cancellingStopsTheWorkAndItsProgress() async throws {
        let f = try await open(partlyScanned())
        defer { f.reader.close(); f.window.close() }
        f.reader.runOCR()
        #expect(f.reader.processing != nil)
        f.reader.cancelProcessing()
        try await Task.sleep(for: .seconds(1))
        #expect(f.reader.processing == nil && f.reader.processingError == nil && f.model.fileRevisions[f.session.document.id] == nil)

        let task = Task { try await PDFDarkConverter.convert(url: TestPDF.numbered(400), password: nil) { _, _ in } }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func finishingRemovesTheProgress() async throws {
        let f = try await open(TestPDF.make(["This page has more than enough selectable text."]))
        defer { f.reader.close(); f.window.close() }
        f.reader.runOCR()
        try await wait { f.reader.processing == nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(f.reader.processing == nil && f.reader.processingError == "Every page already has selectable text.")
    }

    @Test func darkConverterProducesDarkSearchablePDF() async throws {
        let url = try TestPDF.make(["Stochastic volatility and dark mode conversion."])
        let data = try await PDFDarkConverter.convert(url: url, password: nil) { _, _ in }
        let darkDoc = try #require(PDFDocument(data: data))
        #expect(darkDoc.pageCount == 1)
        let page = try #require(darkDoc.page(at: 0))
        #expect((page.string ?? "").localizedStandardContains("Stochastic"))

        // Sample the rendered corner of the converted dark PDF to confirm it has dark paper even without GPU filters.
        let rect = page.bounds(for: .cropBox)
        let ctx = try #require(CGContext(
            data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        ctx.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(rect)
        page.draw(with: .cropBox, to: ctx)
        let rendered = try #require(ctx.makeImage())
        let corner = try #require(NSBitmapImageRep(cgImage: rendered).colorAt(x: 6, y: 6)?.usingColorSpace(.sRGB))
        let brightness = (corner.redComponent + corner.greenComponent + corner.blueComponent) / 3
        #expect(brightness < 0.2)
    }

    // MARK: Scrolling

    /// Two fingers on the trackpad, straight to the view that scrolls.
    private func swipe(_ reader: PDFReaderController, by points: Int, steps: Int = 1) async throws {
        let scroll = try #require(reader.pdfView.documentView?.enclosingScrollView)
        for _ in 0..<steps {
            let event = try #require(CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(-points / steps), wheel2: 0, wheel3: 0).flatMap(NSEvent.init(cgEvent:)))
            scroll.scrollWheel(with: event)
            try await Task.sleep(for: .milliseconds(8))
        }
    }

    /// How far below the top edge of the view a page starts, in points. Negative when its top is scrolled away.
    private func start(of page: Int, in reader: PDFReaderController) throws -> CGFloat {
        let view = reader.pdfView, page = try #require(view.document?.page(at: page - 1))
        return view.bounds.maxY - view.convert(page.bounds(for: view.displayBox), from: page).maxY
    }

    @Test func aSwipeScrollsThroughPagesAndCountsThemOnTheWay() async throws {
        let f = try await open(TestPDF.numbered(30), layout: .single)
        defer { f.reader.close(); f.window.close() }
        #expect(try start(of: 1, in: f.reader) >= 0)
        try await swipe(f.reader, by: 6000, steps: 60)
        // At once, without waiting for the page to rest.
        let page = f.session.currentPage
        #expect(page > 3)
        #expect(f.reader.pdfView.visiblePages.contains { $0 === f.reader.pdfView.document?.page(at: page - 1) })
        try await Task.sleep(for: .milliseconds(700))
        #expect(f.session.currentPage == page && f.model.readingPositions[f.session.document.id] == page)
        f.reader.nextPage()
        #expect(f.session.currentPage == page + 1)
        #expect(abs(try start(of: page + 1, in: f.reader)) < 45)
    }

    /// Several small pages show at once. PDFKit calls the one in the middle current, which used to move the saved place at every opening.
    @Test func smallPagesOpenWhereTheyWereLeft() async throws {
        let url = try TestPDF.make((1...12).map { "Slide \($0)" }, size: CGSize(width: 960, height: 300))
        for page in [1, 4, 12] {
            let f = try await open(url, page: page, layout: .single, size: CGSize(width: 700, height: 1000))
            try await Task.sleep(for: .milliseconds(300))
            #expect(f.session.currentPage == page)
            f.reader.close()
            f.window.close()
        }
        let f = try await open(url, page: 3, layout: .single, size: CGSize(width: 700, height: 1000))
        defer { f.reader.close(); f.window.close() }
        try await swipe(f.reader, by: 3)
        try await Task.sleep(for: .milliseconds(200))
        #expect(f.session.currentPage == 3)
        f.reader.nextPage()
        #expect(f.session.currentPage == 4)
        try await swipe(f.reader, by: 20000, steps: 20)
        #expect(f.session.currentPage == 12)
        try await swipe(f.reader, by: -20000, steps: 20)
        #expect(f.session.currentPage == 1)
    }

    @Test func scrollingIntoAPageOfAnotherSizeKeepsTheZoom() async throws {
        let wide = try #require(PDFDocument(url: TestPDF.make(["A wide table"], size: CGSize(width: 1100, height: 700)))?.page(at: 0))
        let f = try await open(TestPDF.edit(TestPDF.numbered(4)) { $0.insert(wide, at: 1) }, layout: .single)
        defer { f.reader.close(); f.window.close() }
        let scale = f.reader.scale
        try await swipe(f.reader, by: 1300, steps: 20)
        try await Task.sleep(for: .milliseconds(200))
        #expect(f.session.currentPage == 2 && f.reader.scale == scale)
        // Going there fits it.
        f.reader.go(to: 1)
        f.reader.go(to: 2)
        #expect(f.reader.scale < scale)
    }

    /// The view has no size yet when the document opens in the app.
    @Test func theFirstPageStartsAtItsTopHoweverLateTheViewGetsItsSize() async throws {
        for page in [1, 5] {
            let f = try await open(TestPDF.numbered(6), page: page, layout: .single, size: .zero)
            defer { f.reader.close(); f.window.close() }
            for size in [CGSize(width: 1000, height: 700), CGSize(width: 1300, height: 850)] {
                f.reader.pdfView.frame = CGRect(origin: .zero, size: size)
                try await Task.sleep(for: .milliseconds(100))
                let start = try start(of: page, in: f.reader)
                #expect((0..<45).contains(start), "page \(page) at \(size), scale \(f.reader.scale)")
                #expect(f.session.currentPage == page)
            }
        }
    }

    @Test func thePassageStaysAtTheTopWhenTheLayoutChanges() async throws {
        let f = try await open(TestPDF.numbered(8), page: 3, layout: .single)
        defer { f.reader.close(); f.window.close() }
        try await swipe(f.reader, by: 300, steps: 5)
        func percent() throws -> CGFloat {
            let view = f.reader.pdfView, page = try #require(view.document?.page(at: 2))
            return PageGeometry(page: page).percentPoint(from: view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.maxY), to: page)).y
        }
        let before = try percent()
        #expect(before > 10)
        f.reader.setCrop(6)
        #expect(abs(try percent() - before) < 2)
        f.reader.pdfView.frame.size.width = 640
        #expect(abs(try percent() - before) < 2)
        f.reader.setCrop(0)
        #expect(abs(try percent() - before) < 2)
        // Asking for the page again goes to its top.
        f.reader.jump(to: 3)
        #expect((0..<45).contains(try start(of: 3, in: f.reader)))
    }

    /// PDFKit draws a page twice, a quick rough picture and sharp tiles over it. One without the filter is a white flash.
    @Test func noPageShowsWhiteWhileDarkPagesFlyPast() async throws {
        let f = try await open(TestPDF.numbered(60), layout: .single)
        defer { f.reader.close(); f.window.close() }
        f.reader.setPaperAppearance(.dark)
        try await Task.sleep(for: .milliseconds(200))
        func paper(_ layer: CALayer) -> [CALayer] {
            layer.name == "backgroundLayer" || layer.name == "tilesLayer" ? [layer] : (layer.sublayers ?? []).flatMap(paper)
        }
        let root = try #require(f.reader.pdfView.documentView?.layer)
        var seen: Set<ObjectIdentifier> = [], white = 0
        for step in 0..<80 {
            try await swipe(f.reader, by: step < 50 ? 700 : -900)
            for layer in paper(root) {
                seen.insert(ObjectIdentifier(layer))
                if layer.filters?.isEmpty != false { white += 1 }
            }
        }
        #expect(seen.count > 10 && f.session.currentPage > 1)
        #expect(white == 0)
    }

    @Test func thePaperChoiceReachesThumbnails() async throws {
        let f = try await open(TestPDF.numbered(2), layout: .single)
        defer { f.reader.close(); f.window.close() }
        f.reader.setPaperAppearance(.dark)
        #expect(f.session.isDarkPaper == true)
        f.reader.setPaperAppearance(.light)
        #expect(f.session.isDarkPaper == false)
    }

    @Test func navigationKeepsTheRequestedPageOfASpread() async throws {
        let f = try await open(TestPDF.numbered(6))
        defer { f.reader.close(); f.window.close() }
        f.reader.go(to: 4)
        #expect(f.session.currentPage == 4 && f.reader.spread == 3...4 && currentPage(f.reader) == 4)
        f.reader.go(to: 400)
        #expect(f.session.currentPage == 6)
        f.reader.go(to: -2)
        #expect(f.session.currentPage == 1)
        f.reader.go(toTyped: "3–4")
        #expect(f.session.currentPage == 3)
        f.reader.go(toTyped: "99999999999999999999")
        f.reader.go(toTyped: "nope")
        #expect(f.session.currentPage == 3)
    }

    @Test func pdfKitsOwnNavigationUpdatesTheSession() async throws {
        let f = try await open(TestPDF.numbered(6))
        f.reader.pdfView.goToNextPage(nil)
        try await wait { f.session.currentPage == 3 }
        #expect(f.session.currentPage == 3)
    }

    @Test func restoresAndSavesThePosition() async throws {
        let f = try await open(TestPDF.numbered(6), page: 4)
        defer { f.reader.close(); f.window.close() }
        #expect(f.session.currentPage == 4 && f.reader.spread == 3...4 && currentPage(f.reader) == 4)
        // Opening and laying out write nothing.
        f.reader.setLayout(.book)
        f.reader.setCrop(5)
        f.reader.setZoom(.fitPage)
        f.reader.setLayout(.single)
        #expect(f.session.currentPage == 4)
        #expect(f.model.readingPositions.isEmpty)
        f.model.setReadingPosition(9, for: "another")
        for page in [1, 2, 3, 5] { f.reader.go(to: page) }
        // Coalesced: the first of a burst is written, the last follows.
        #expect(f.model.readingPositions[f.session.document.id] == 1)
        f.reader.close()
        #expect(f.model.readingPositions == [f.session.document.id: 5, "another": 9])
    }

    @Test func positionBeyondTheEndIsClamped() async throws {
        let f = try await open(TestPDF.numbered(2), page: 50)
        #expect(f.session.currentPage == 2)
    }

    @Test func deletingTheOpenDocumentDoesNotBringItsPositionBack() async throws {
        let f = try await open(TestPDF.numbered(6))
        f.reader.go(to: 5)
        f.model.deleteDocument(f.session.document.id)
        f.reader.close()
        #expect(f.model.readingPositions.isEmpty)
    }

    // MARK: Zoom and crop

    @Test func zooms() async throws {
        let f = try await open(TestPDF.numbered(4), size: CGSize(width: 652, height: 500))
        f.reader.setLayout(.single)
        #expect(abs(f.reader.scale - 1) < 0.03)
        f.reader.setZoom(.fitPage)
        #expect(abs(f.reader.scale - 500.0 / 832) < 0.01)
        f.reader.setZoom(.scale(1))
        f.reader.zoomIn()
        #expect(abs(f.reader.scale - 1.2) < 0.001)
        f.reader.zoomOut()
        f.reader.zoomOut()
        #expect(abs(f.reader.scale - 0.8) < 0.001)
        f.reader.setZoom(.fitWidth)
        let narrow = f.reader.scale
        f.reader.pdfView.setFrameSize(CGSize(width: 1304, height: 500))
        #expect(abs(f.reader.scale - narrow * 2) < 0.05)
        // What a pinch does.
        f.reader.pdfView.scaleFactor = 1.7
        #expect(f.reader.zoom == .scale(1.7))
        #expect(f.reader.scale == 1.7)
    }

    @Test func fitPageShowsTheWholeSpread() async throws {
        let f = try await open(TestPDF.numbered(4))
        defer { f.reader.close(); f.window.close() }
        f.reader.setZoom(.fitPage)
        let content = try #require(f.reader.pdfView.documentView)
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let pageHeight = f.reader.pdfView.convert(page.bounds(for: f.reader.pdfView.displayBox), from: page).height
        #expect(content.frame.width * f.reader.scale <= 901)
        #expect(pageHeight <= 701)
    }

    @Test func cropLeavesAnnotationCoordinatesAlone() async throws {
        let f = try await open(TestPDF.numbered(4))
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let before = PageGeometry(page: page)
        let uncropped = f.reader.scale
        f.reader.setCrop(10)
        #expect(PageGeometry(page: page) == before)
        #expect(f.reader.pdfView.displayBox == .trimBox)
        let layout = f.reader.layout
        #expect(abs(page.bounds(for: .trimBox).width - 612 * (layout == .paired ? 0.95 : 0.9)) < 0.01)
        #expect(f.reader.scale > uncropped)
        f.reader.setCrop(0)
        #expect(f.reader.pdfView.displayBox == .cropBox)
        #expect(abs(f.reader.scale - uncropped) < 0.001)
        f.reader.setCrop(99)
        #expect(f.reader.crop == 15)
    }

    @Test func pagesOfASpreadCanOverlap() async throws {
        let f = try await open(TestPDF.numbered(4))
        f.reader.setCrop(0)
        f.reader.setLayout(.paired)
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let before = PageGeometry(page: page), apart = f.reader.scale
        f.reader.setDistance(-25)
        #expect(abs(page.bounds(for: .trimBox).width - 612 * 0.8) < 0.01)
        #expect(f.reader.pdfView.pageBreakMargins.left == 0 && f.reader.scale > apart)
        #expect(PageGeometry(page: page) == before)
        f.reader.setLayout(.single)
        #expect(f.reader.pdfView.displayBox == .cropBox)
        f.reader.setLayout(.paired)
        f.reader.setDistance(0)
        #expect(abs(f.reader.scale - apart) < 0.001)
        let suite = "distance-\(UUID().uuidString)", preferences = ReaderPreferences(defaults: UserDefaults(suiteName: suite))
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        preferences.setDistance(-12, for: "a")
        #expect(preferences.distance(for: "a") == -12 && preferences.distance(for: "b") == 0)
    }

    // MARK: Selection

    @Test(arguments: [0, 90, 180, 270])
    func selectionRectsFollowRotationAndCropBox(rotation: Int) async throws {
        let url = try TestPDF.edit(TestPDF.make(["First line of text\nSecond line of text"])) { document in
            document.page(at: 0)?.setBounds(CGRect(x: 40, y: 200, width: 500, height: 580), for: .cropBox)
            document.page(at: 0)?.rotation = rotation
        }
        let f = try await open(url, layout: .single)
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let range = try #require(page.string.map { NSRange(location: 0, length: $0.utf16.count) })
        let selection = try #require(page.selection(for: range))
        let result = try #require(PDFReaderController.textSelection(selection, in: f.reader.pdfView.document))
        #expect(result.page == 1)
        #expect(result.rects.count == 2)
        // The first baseline is at (72, 720): 32 from the left and 60 from the top of the crop box.
        let first = try #require(result.rects.first)
        let (left, top) = (32.0 / 500 * 100, 60.0 / 580 * 100)
        switch rotation {
        case 90: #expect(abs(first.y - left) < 1 && abs(first.x + first.width - (100 - top)) < 3 && first.height > first.width)
        case 180: #expect(abs(first.x + first.width - (100 - left)) < 1 && abs(first.y - (100 - top)) < 3)
        case 270: #expect(abs(first.y + first.height - (100 - left)) < 1 && abs(first.x - top) < 3)
        default: #expect(abs(first.x - left) < 1 && abs(first.y + first.height - top) < 3)
        }
    }

    @Test func publishesAndClearsTheSelection() async throws {
        let f = try await open(TestPDF.numbered(3))
        let page = try #require(f.reader.pdfView.document?.page(at: 1))
        f.reader.pdfView.setCurrentSelection(page.selection(for: NSRange(location: 0, length: 4)), animate: false)
        try await wait { f.session.selection != nil }
        #expect(f.session.selection?.text == "This")
        #expect(f.session.selection?.page == 2)
        f.reader.pdfView.clearSelection()
        try await wait { f.session.selection == nil }
    }

    @Test func selectionAcrossPagesStartsOnTheFirst() async throws {
        let f = try await open(TestPDF.numbered(3))
        let all = try #require(f.reader.pdfView.document?.selectionForEntireDocument)
        let result = try #require(PDFReaderController.textSelection(all, in: f.reader.pdfView.document))
        #expect(result.page == 1)
        #expect(result.rects.count == 1)
        #expect(result.text.contains("page 3"))
    }

    @Test func textBeforeTheSelectionTellsRepeatedWordsApart() async throws {
        let f = try await open(TestPDF.make([String(repeating: "word ", count: 14) + "\nthe cat saw\nthe dog and the bird"]))
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let last = try #require(page.string.map { ($0 as NSString).range(of: "the", options: .backwards) })
        let selection = try #require(page.selection(for: last))
        let before = try #require(PDFReaderController.textSelection(selection, in: f.reader.pdfView.document)?.before)
        #expect(before.hasSuffix("the cat saw\nthe dog and "))
        #expect(before.utf16.count == min(100, last.location))
    }

    @Test func zoomCarriesOverUntilTheReaderIsLeft() async throws {
        PDFReaderController.sharedZoom = .fitWidth
        let first = try await open(TestPDF.numbered(2))
        first.model.open(first.session.document)
        first.reader.setZoom(.scale(1.6))
        first.reader.close()
        let second = try await open(TestPDF.numbered(2))
        #expect(second.reader.scale == 1.6)
        second.reader.close()
        #expect(PDFReaderController.sharedZoom == .fitWidth)
    }

    // MARK: Find

    @Test func aSingleMatchOnTheCurrentPageIsHighlighted() async throws {
        let f = try await open(TestPDF.make(["First page.", "Only here.", "Third page."]), page: 2, layout: .single)
        defer { f.reader.close(); f.window.close() }
        f.reader.find.query = "Only"
        await f.reader.find.finished()
        #expect(f.session.currentPage == 2)
        #expect(f.reader.pdfView.highlightedSelections?.compactMap(\.string) == ["Only"])
    }

    @Test func findsAcrossTheDocumentAndWraps() async throws {
        let f = try await open(TestPDF.numbered(20))
        f.reader.find.query = "page 1"
        await f.reader.find.finished()
        // 1 and 10 to 19.
        #expect(f.reader.find.matches.map(\.page) == [1] + Array(10...19))
        #expect(f.reader.find.status == "1 of 11")
        f.reader.find.previous()
        #expect(f.session.currentPage == 19)
        #expect(f.reader.find.status == "11 of 11")
        f.reader.find.next()
        #expect(f.session.currentPage == 1)
        #expect(f.reader.pdfView.highlightedSelections?.compactMap(\.string) == ["page 1"])
        f.reader.go(to: 11)
        // Pages 11 and 12 match; neither is the current match.
        #expect(f.reader.pdfView.highlightedSelections?.map { $0.pages.count } == [2])
        f.reader.find.query = "zebra"
        await f.reader.find.finished()
        #expect(f.reader.find.status == "No matches")
        #expect(f.reader.pdfView.highlightedSelections == nil)
        f.reader.find.close()
        #expect(f.reader.find.query.isEmpty)
    }

    /// The text given to the assistant stops at the references; find must not.
    @Test func findsTextInTheReferences() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        f.reader.find.query = "adler"
        await f.reader.find.finished()
        #expect(f.reader.find.matches.map(\.page) == [3])
    }

    @Test func aNewQueryReplacesARunningSearch() async throws {
        let f = try await open(TestPDF.numbered(60))
        for query in ["p", "pa", "pag", "page 6"] { f.reader.find.query = query }
        await f.reader.find.finished()
        #expect(f.reader.find.matches.map(\.page) == [6, 60])
    }

    // MARK: Peek

    @Test func namedDestinationsResolve() async throws {
        let f = try await open(TestPDF.withOutline())
        try click(CGPoint(x: 150, y: 610), page: 0, onLink: true, in: f)
        try await wait { f.reader.lastPeek != nil }
        #expect(f.reader.lastPeek?.page == 4)
        #expect(f.session.currentPage == 1)
    }

    private func click(_ text: String, page index: Int, onLink: Bool = false, in f: Fixture) throws {
        let page = try #require(f.reader.pdfView.document?.page(at: index))
        let range = try #require(page.string.map { ($0 as NSString).range(of: text) })
        let bounds = try #require(page.selection(for: range)).bounds(for: page)
        try click(CGPoint(x: bounds.midX, y: bounds.midY), page: index, onLink: onLink, in: f)
    }

    /// On text PDFView runs its own event loop inside mouseDown, which ends the test process,
    /// so those clicks are handed on where the view would.
    private func click(_ place: CGPoint, page index: Int, onLink: Bool = false, in f: Fixture) throws {
        let view = f.reader.pdfView
        let page = try #require(view.document?.page(at: index))
        guard onLink else { return f.reader.peekCitation(at: place, on: page) }
        let point = view.convert(view.convert(place, from: page), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: f.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
        }
    }

    @Test func clickingACitationShowsItsEntry() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        try click("[2]", page: 0, in: f)
        try await wait { f.reader.lastPeek != nil }
        #expect(f.reader.lastPeek?.entries.map(\.text) == ["B. Baker. A history of the book. Press, 2001."])
        #expect(f.session.currentPage == 1)
    }

    @Test func clickingInsideAGroupPicksThatNumber() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        let page = try #require(f.reader.pdfView.document?.page(at: 0))
        let group = try #require(page.string.map { ($0 as NSString).range(of: "[1, 3]") })
        let bounds = try #require(page.selection(for: NSRange(location: group.location + 4, length: 1))).bounds(for: page)
        let hit = PDFReaderController.citation(at: CGPoint(x: bounds.midX, y: bounds.midY), on: page)
        #expect(hit?.1 == [3])
    }

    @Test func unsureClicksDoNothing() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        for (text, page) in [("∈ [1, 3]", 0), ("a[2]", 0), ("history", 0), ("[9]", 1)] { try click(text, page: page, in: f) }
        f.reader.go(to: 3)
        try click("[2]", page: 2, in: f)
        try await Task.sleep(for: .milliseconds(300))
        #expect(f.reader.lastPeek == nil)
    }

    @Test func internalLinksPeekInsteadOfJumping() async throws {
        let f = try await open(TestPDF.make(SamplePaper.pages))
        // Added here because PDFKit drops the target page when it writes such links to a file.
        let document = try #require(f.reader.pdfView.document)
        let page = try #require(document.page(at: 0))
        for (text, target) in [("details", 1), ("[2]", 2)] {
            let range = try #require(page.string.map { ($0 as NSString).range(of: text) })
            let bounds = try #require(page.selection(for: range)).bounds(for: page)
            let link = PDFAnnotation(bounds: bounds, forType: .link, withProperties: nil)
            link.action = PDFActionGoTo(destination: PDFDestination(page: try #require(document.page(at: target)), at: CGPoint(x: 0, y: 740)))
            page.addAnnotation(link)
        }
        try click("details", page: 0, onLink: true, in: f)
        try await wait { f.reader.lastPeek != nil }
        #expect(f.reader.lastPeek?.title == "Page 2")
        #expect(f.reader.lastPeek?.image != nil)
        #expect(f.session.currentPage == 1)
        try click("[2]", page: 0, onLink: true, in: f)
        try await wait { f.reader.lastPeek?.entries.isEmpty == false }
        #expect(f.reader.lastPeek?.entries.map(\.number) == [2])
        #expect(f.session.currentPage == 1)
    }

    @Test func onlyWebAndMailLinksOpen() {
        for (link, allowed) in [("https://a.org", true), ("mailto:a@b.c", true), ("file:///etc/passwd", false), ("ssh://host", false)] {
            #expect(URL(string: link).map(LinkOpener.allows) == allowed)
        }
    }

    @Test func snippetStaysInsideThePage() {
        let size = CGSize(width: 1000, height: 1300)
        for y in [-10.0, 0, 50, 99, 140] {
            #expect(CGRect(origin: .zero, size: size).contains(PDFReaderController.snippet(around: CGPoint(x: 0, y: y), in: size)))
        }
    }

    // MARK: Files that will not open

    @Test func asksForAPassword() async throws {
        let url = try TestPDF.edit(TestPDF.numbered(4), options: [.userPasswordOption: "open sesame", .ownerPasswordOption: "owner"]) { _ in }
        let f = try await open(url, page: 3)
        #expect(f.reader.phase == .locked(wrongPassword: false))
        f.reader.unlock("wrong")
        #expect(f.reader.phase == .locked(wrongPassword: true))
        #expect(f.session.pageCount == 0)
        f.reader.unlock("open sesame")
        #expect(f.reader.phase == .ready)
        #expect(f.session.currentPage == 3)
        try await wait { f.session.text?.pages.count == 4 }
        #expect(f.session.text?.pages.last?.text.contains("page 4") == true)
        #expect(f.session.loading == .ready)
        f.reader.find.query = "page 2"
        await f.reader.find.finished()
        #expect(f.reader.find.matches.count == 1)
    }

    @Test func explainsFilesItCannotOpen() async throws {
        let empty = TestPDF.url(), junk = TestPDF.url(), cut = TestPDF.url()
        try Data().write(to: empty)
        try Data("this is not a pdf".utf8).write(to: junk)
        try Data(contentsOf: TestPDF.numbered(3)).prefix(40).write(to: cut)
        for (url, error) in [(TestPDF.url(), PDFOpenError.missing), (empty, .empty), (junk, .damaged), (cut, .damaged)] {
            let f = try await open(url)
            #expect(f.reader.phase == .failed(error))
            f.reader.nextPage()
            // Full screen can still be left, but there is no page to turn.
            #expect(!f.reader.perform(.nextPage))
        }
    }

    // MARK: Session

    @Test func navigationBeforeOpeningIsKept() async throws {
        let model = AppModel(services: .stub())
        let session = ReaderSession(document: Document(name: "a.pdf", kind: .pdf), fileURL: try TestPDF.numbered(9), page: 2)
        let reader = PDFReaderController(session: session, model: model, preferences: .none)
        reader.go(to: 7)
        await reader.open()
        #expect(session.currentPage == 7)
    }

    /// Through the real view: it opens, stays open, and follows the file when it is replaced.
    @Test func theViewOpensAndFollowsAReplacedFile() async throws {
        let model = AppModel(services: .stub())
        await model.load()
        let document = Document(name: "a.pdf", kind: .pdf)
        try await model.importDocument(document, data: Data(contentsOf: TestPDF.numbered(5)))
        model.setReadingPosition(3, for: document.id)
        model.open(document)

        struct Host: View {
            let model: AppModel
            var body: some View { if let session = model.reader { ReaderView(session: session).id(session.document.id).environment(model) } }
        }
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Host(model: model))
        window.layoutIfNeeded()
        try await wait { model.reader?.thumbnail != nil }
        try await Task.sleep(for: .milliseconds(200))
        #expect(model.reader?.thumbnail != nil)
        #expect(model.reader?.pageCount == 5 && model.reader?.currentPage == 3)

        try await model.replaceContents(of: document, with: Data(contentsOf: TestPDF.numbered(2)))
        window.layoutIfNeeded()
        try await wait { model.reader?.pageCount == 2 }
        #expect(model.reader?.currentPage == 2)
        window.contentView = nil
        window.close()
    }

    /// A closed document must give its memory back.
    @Test func closingReleasesTheDocument() async throws {
        weak var reader: PDFReaderController?
        weak var document: PDFDocument?
        do {
            let f = try await open(TestPDF.numbered(20))
            f.reader.find.query = "page"
            await f.reader.find.finished()
            f.reader.pdfView.setCurrentSelection(f.reader.pdfView.document?.selectionForEntireDocument, animate: false)
            f.reader.publishSelection()
            reader = f.reader
            document = f.reader.pdfView.document
            f.reader.close()
            f.reader.pdfView.removeFromSuperview()
            f.window.close()
        }
        try await wait("The reader is still in memory") { reader == nil }
        // PDFKit's own work in the background can hold it for a while on a busy Mac.
        for _ in 0..<600 where document != nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(document == nil, "The document is still in memory")
    }

    @Test func picturesTheCurrentPage() async throws {
        let f = try await open(TestPDF.numbered(3))
        let render = try #require(f.session.renderCurrentPage)
        let data = try #require(await render())
        let image = try #require(NSBitmapImageRep(data: data))
        #expect(image.pixelsHigh == 1600)
        #expect(await f.session.thumbnail?(2)?.height == 240)
        #expect(await f.session.thumbnail?(9) == nil)
        f.reader.close()
        #expect(f.session.renderCurrentPage == nil)
    }
} }
