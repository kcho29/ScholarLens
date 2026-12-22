import CoreGraphics
import CoreText
import Foundation

/// Draws small PDFs for tests, one line of text per array element.
enum PDFMaker {
    static func write(_ pages: [[String]], options: [CFString: Any] = [:], to folder: URL = FileManager.default.temporaryDirectory) throws -> URL {
        let url = folder.appending(path: UUID().uuidString + ".pdf")
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        guard let context = CGContext(url as CFURL, mediaBox: &box, options as CFDictionary) else { throw CocoaError(.fileWriteUnknown) }
        let font = CTFontCreateWithName("Helvetica" as CFString, 10, nil)
        for lines in pages {
            context.beginPDFPage(nil)
            for (index, line) in lines.enumerated() {
                let text = NSAttributedString(string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                context.textPosition = CGPoint(x: 60, y: 730 - CGFloat(index) * 14)
                CTLineDraw(CTLineCreateWithAttributedString(text), context)
            }
            // A drawn box, so that pages without text are not blank.
            context.stroke(CGRect(x: 300, y: 20, width: 20, height: 20))
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    struct Item {
        var title: String
        /// Raw PDF for where the entry leads, such as "/Dest [3 0 R /Fit]".
        var target = ""
        var children: [Item] = []

        static func page(_ title: String, _ page: Int, _ children: [Item] = []) -> Item { Item(title: title, target: "/Dest [\(PDFMaker.object(ofPage: page)) 0 R /Fit]", children: children) }
    }

    /// Writes the file by hand, because CoreGraphics and PDFKit cannot produce unusual outlines.
    static func write(_ pages: [String], outline: [Item], names: String = "") throws -> URL {
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R /Outlines OUTLINE 0 R \(names) >>",
            "<< /Type /Pages /Count \(pages.count) /Kids [\(pages.indices.map { "\(object(ofPage: $0 + 1)) 0 R" }.joined(separator: " "))] >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
        ]
        for (index, text) in pages.enumerated() {
            let content = "BT /F 12 Tf 60 700 Td (\(text)) Tj ET"
            objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F 3 0 R >> >> /Contents \(object(ofPage: index + 1) + 1) 0 R >>")
            objects.append("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        func add(_ items: [Item], parent: Int) -> (first: Int, last: Int)? {
            var numbers: [Int] = []
            for _ in items { objects.append(""); numbers.append(objects.count) }
            for (index, item) in items.enumerated() {
                let title = "<FEFF" + item.title.utf16.map { String(format: "%04X", $0) }.joined() + ">"
                var body = "<< /Title \(title) /Parent \(parent) 0 R \(item.target)"
                if index > 0 { body += " /Prev \(numbers[index - 1]) 0 R" }
                if index + 1 < numbers.count { body += " /Next \(numbers[index + 1]) 0 R" }
                if let range = add(item.children, parent: numbers[index]) { body += " /First \(range.first) 0 R /Last \(range.last) 0 R /Count \(item.children.count)" }
                objects[numbers[index] - 1] = body + " >>"
            }
            guard let first = numbers.first, let last = numbers.last else { return nil }
            return (first, last)
        }
        objects.append("")
        let root = objects.count
        let range = add(outline, parent: root) ?? (0, 0)
        objects[root - 1] = "<< /Type /Outlines /First \(range.first) 0 R /Last \(range.last) 0 R /Count \(outline.count) >>"
        objects[0] = objects[0].replacingOccurrences(of: "OUTLINE", with: "\(root)")

        var file = "%PDF-1.7\n", offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(file.utf8.count)
            file += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let table = file.utf8.count
        file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n" + offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        file += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".pdf")
        try Data(file.utf8).write(to: url)
        return url
    }

    static func object(ofPage page: Int) -> Int { 2 + page * 2 }
}
