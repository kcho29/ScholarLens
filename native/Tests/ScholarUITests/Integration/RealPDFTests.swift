import AppKit
import PDFKit
import ScholarCore
import Testing
@testable import ScholarUI

/// PDFs from other programs than the ones that make our test files. They come with macOS or with Ghostscript and
/// are only read where they are; a Mac without them skips them.
enum SystemPDF: String, CaseIterable, CustomTestStringConvertible {
    case ghostscript6 = "/usr/share/doc/bash/article.pdf"
    case aladdin = "/usr/share/doc/bash/bash.pdf"
    case dvipdfm = "/usr/share/doc/bash/bashref.pdf"
    case quartz = "/usr/share/doc/bash/builtins.pdf"
    case korean = "/Library/Documentation/License.lpdf/Contents/Resources/ko.lproj/License.pdf"
    case chinese = "/Library/Documentation/License.lpdf/Contents/Resources/zh_CN.lproj/License.pdf"
    case hebrew = "/Library/Documentation/License.lpdf/Contents/Resources/he.lproj/License.pdf"
    case pdfTeX = "/usr/local/share/doc/ghostscript/10.04.0/GS9_Color_Management.pdf"
    case pdfTeXLong = "/usr/local/share/doc/ghostscript/10.04.0/Ghostscript.pdf"

    var url: URL { URL(filePath: rawValue) }
    var testDescription: String { "\(self)" }
    static var present: [SystemPDF] { allCases.filter { FileManager.default.isReadableFile(atPath: $0.rawValue) } }
}

extension WholeWindow { @MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct RealPDFTests {
    @Test(arguments: SystemPDF.present) func canBeReadSearchedAndMarked(_ file: SystemPDF) async throws {
        let w = try await WholeWindowHost()
        let document = try await w.add(file.url)
        let session = try await w.open(document)
        let pdf = try #require(w.pdfView?.document)
        #expect(session.pageCount == pdf.pageCount)
        #expect(session.text?.hasText == true)
        #expect(session.text?.pages.last.map { $0.number <= session.pageCount } == true)

        // A passage of about two lines in the middle of a page. Not the contents of the long manual: a moment after
        // showing that page, PDFKit in macOS 27 replaces its text and no longer knows where the words are.
        let number = file == .pdfTeXLong ? 20 : 3, page = try #require(pdf.page(at: number - 1))
        session.go(to: number)
        await w.wait()
        let text = try #require(page.string) as NSString
        let selection: PDFSelection? = page.selection(for: NSRange(location: text.length / 2, length: 150))
        let passage = try #require(selection?.string)
        w.window.makeFirstResponder(w.pdfView)
        w.pdfView?.setCurrentSelection(selection, animate: false)
        await w.wait()
        #expect(w.bar != nil)
        await w.key("3", code: 20, [.command, .control])
        let mark = try #require(w.annotations.first)
        #expect(mark.page == number)
        #expect(mark.text == passage.trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(mark.before?.isEmpty == false)
        #expect(!mark.rects.isEmpty)
        for rect in mark.rects { #expect(rect.x >= 0 && rect.y >= 0 && rect.x + rect.width <= 100.5 && rect.y + rect.height <= 100.5 && rect.width > 0 && rect.height > 0) }
        // Each line of the passage lies on the mark.
        let geometry = AnnotationGeometry(page: page)
        for line in selection?.selectionsByLine() ?? [] {
            let bounds = line.bounds(for: page)
            guard bounds.width > 0, bounds.height > 0 else { continue }
            let middle = geometry.percentPoint(from: CGPoint(x: bounds.midX, y: bounds.midY))
            #expect(mark.rects.contains { $0.contains(middle) })
        }

        // Clicking the mark opens it, unless a link lies there, which wins.
        session.activeAnnotationID = nil
        await w.wait(0.6)
        let first = try #require(mark.rects.first), view = try #require(w.pdfView)
        let inPage = geometry.pageRect(from: first)
        let middle = CGPoint(x: inPage.midX, y: inPage.midY)
        await w.click(view.convert(view.convert(middle, from: page), to: nil))
        let isLink = page.annotations.contains { $0.type == "Link" && $0.bounds.contains(middle) }
        #expect(session.activeAnnotationID == (isLink ? nil : mark.id))

        // Find a word of that page.
        let word = try #require(text.components(separatedBy: CharacterSet.alphanumerics.inverted).first { $0.count >= 4 })
        await w.key("f", code: 3, .command)
        try await w.type(word)
        #expect(await eventually { !(w.pdfView?.highlightedSelections ?? []).isEmpty })
        w.snapshot("real-\(file)")
        await w.escape()
        await w.close()
    }

    @Test(.enabled(if: SystemPDF.present.contains(.pdfTeXLong))) func aLongManualHasItsOutlineAndLinks() async throws {
        let w = try await WholeWindowHost()
        let session = try await w.open(w.add(SystemPDF.pdfTeXLong.url))
        #expect(session.sections.count > 20)
        #expect(session.sections.allSatisfy { 1 <= $0.startPage && $0.startPage <= $0.endPage && $0.endPage <= session.pageCount })
        // A link in its table of contents shows where it goes and stays on the page.
        let pdf = try #require(w.pdfView?.document)
        let places = (0..<20).compactMap { index -> (Int, PDFAnnotation)? in
            pdf.page(at: index)?.annotations.first { $0.type == "Link" && ($0.action is PDFActionGoTo || $0.destination != nil) }.map { (index, $0) }
        }
        let place = try #require(places.first)
        session.go(to: place.0 + 1)
        await w.wait(0.6)
        let view = try #require(w.pdfView), page = try #require(place.1.page)
        let before = session.currentPage
        await w.click(view.convert(view.convert(CGPoint(x: place.1.bounds.midX, y: place.1.bounds.midY), from: page), to: nil))
        #expect(await eventually { NSApp.windows.contains { $0.className.contains("Popover") && $0.isVisible } })
        #expect(session.currentPage == before)
        await w.close()
    }
} }
