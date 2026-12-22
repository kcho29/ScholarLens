import AppKit
import CoreText
import PDFKit
@testable import ScholarUI

/// Builds small PDFs in a temporary folder.
enum TestPDF {
    static func url(_ name: String = "test") -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appending(path: name)
    }

    /// One page per element, one line of text per line.
    static func make(_ pages: [String], size: CGSize = CGSize(width: 612, height: 792)) throws -> URL {
        let url = url()
        var box = CGRect(origin: .zero, size: size)
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Times New Roman" as CFString, 11, nil)
        for page in pages {
            context.beginPDFPage(nil)
            for (index, text) in page.components(separatedBy: "\n").enumerated() {
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
                context.textPosition = CGPoint(x: 72, y: size.height - 72 - CGFloat(index) * 14)
                CTLineDraw(line, context)
            }
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    static func numbered(_ count: Int) throws -> URL { try make((1...count).map { "This is page \($0)." }) }

    /// Reopens, changes and rewrites a PDF.
    static func edit(_ url: URL, options: [PDFDocumentWriteOption: Any] = [:], _ change: (PDFDocument) -> Void) throws -> URL {
        let document = try #require(PDFDocument(url: url))
        change(document)
        let edited = Self.url()
        #expect(document.write(to: edited, withOptions: options))
        return edited
    }

    /// Writes PDF objects as given, numbered from 1, with object 1 as the catalogue. For what PDFKit cannot write.
    static func raw(_ objects: [String]) throws -> URL {
        var data = Data("%PDF-1.7\n".utf8), offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(data.count)
            data.append(Data("\(index + 1) 0 obj\n\(object)\nendobj\n".utf8))
        }
        let start = data.count
        let entries = offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        data.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n\(entries)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n".utf8))
        let url = url()
        try data.write(to: url)
        return url
    }

    /// Four pages, a nested outline whose last child loops back to the first, and a named link on page 1.
    static func withOutline() throws -> URL {
        let page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>"
        return try raw([
            "<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R /Names << /Dests << /Names [(cite.a) [6 0 R /XYZ 0 500 0]] >> >> >>",
            "<< /Type /Pages /Count 4 /Kids [3 0 R 4 0 R 5 0 R 6 0 R] >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Annots [11 0 R] >>", page, page, page,
            "<< /Type /Outlines /First 8 0 R /Last 10 0 R /Count 3 >>",
            "<< /Title (Chapter\n one) /Parent 7 0 R /Next 10 0 R /First 9 0 R /Last 9 0 R /Count 1 /Dest [4 0 R /XYZ 0 700 0] >>",
            "<< /Title (Section) /Parent 8 0 R /Dest [6 0 R /Fit] /First 8 0 R /Last 8 0 R /Count 1 >>",
            "<< /Title (Nowhere) /Parent 7 0 R /Prev 8 0 R >>",
            "<< /Type /Annot /Subtype /Link /Rect [100 600 200 620] /Border [0 0 0] /A << /S /GoTo /D (cite.a) >> >>",
        ])
    }
}

/// A paper with citations, a link and a bibliography.
enum SamplePaper {
    static let pages = [
        """
        1 Introduction
        Reading tools have a long history [2], and annotation helps recall [1, 3].
        The interval x ∈ [1, 3] and the element a[2] are not citations.
        See the details on another page.
        """,
        "2 Method\nWe follow earlier work [9].",
        """
        References
        [1] A. Adler. Marking up the margins. Journal of Reading,
        12(3), 1995.
        [2] B. Baker. A history of the book. Press, 2001.
        [3] C. Clark. Memory and notes. In Proceedings, 2010.
        """,
    ]
}
import Testing
