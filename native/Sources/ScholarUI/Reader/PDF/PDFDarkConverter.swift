import CoreGraphics
import Foundation
import PDFKit

/// Makes a dark copy of a PDF for other apps, in the colours the reader uses. Pages become pictures, since no other way looks
/// the same everywhere; the text stays selectable, and the outline and links still work.
enum PDFDarkConverter {
    enum Failure: LocalizedError {
        case unreadable, restricted, couldNotWrite

        var errorDescription: String? {
            switch self {
            case .unreadable: "This PDF could not be read."
            case .restricted: PDFPageSwap.restriction
            case .couldNotWrite: "The dark copy could not be made."
            }
        }
    }

    static func convert(url: URL, password: String?, onProgress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> Data {
        try await PDFPageSwap.inBackground {
            do {
                let document = try PDFPageSwap.open(url, password: password)
                let count = document.pageCount
                let result = try PDFPageSwap.rewrite(document, pages: Array(0..<count), onProgress: { onProgress($0, count) }, keep: kept) { canvas in
                    // Leaving one page light would be worse than no copy.
                    guard let picture = picture(of: canvas) else { throw Failure.couldNotWrite }
                    canvas.context.draw(picture, in: CGRect(origin: .zero, size: canvas.size))
                    let text = (canvas.page.string ?? "") as NSString
                    text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, range, _, _ in
                        guard let line, let selection = canvas.page.selection(for: range) else { return }
                        let box = selection.bounds(for: canvas.page).applying(canvas.upright)
                        if box.height > box.width * 2, line.count > 3 {
                            // Along the margin, as arXiv prints its stamp: from the bottom up.
                            canvas.addInvisibleText(line, from: CGPoint(x: box.maxX, y: box.minY), to: CGPoint(x: box.maxX, y: box.maxY), height: box.width)
                        } else {
                            canvas.addInvisibleText(line, from: box.origin, to: CGPoint(x: box.maxX, y: box.minY), height: box.height)
                        }
                    }
                    return true
                }
                guard let data = result.data else { throw Failure.couldNotWrite }
                return data
            } catch PDFPageSwap.Failure.unreadable {
                throw Failure.unreadable
            } catch PDFPageSwap.Failure.restricted {
                throw Failure.restricted
            } catch PDFPageSwap.Failure.couldNotWrite {
                throw Failure.couldNotWrite
            }
        }
    }

    /// Links and notes work on any paper, and hidden annotations stay hidden. The rest, such as typed text and highlights,
    /// is made for light paper.
    private static func isInPicture(_ annotation: PDFAnnotation) -> Bool {
        annotation.shouldDisplay && !["Link", "Text", "Popup"].contains(annotation.type ?? "")
    }

    /// What is in the picture goes. A comment written on it stays, as a note at its corner.
    private static func kept(_ annotation: PDFAnnotation) -> PDFAnnotation? {
        guard isInPicture(annotation) else { return annotation }
        guard !["FreeText", "Widget"].contains(annotation.type ?? ""), let comment = annotation.contents, !comment.isEmpty else { return nil }
        let note = PDFAnnotation(bounds: CGRect(x: annotation.bounds.maxX, y: annotation.bounds.maxY - 16, width: 16, height: 16), forType: .text, withProperties: nil)
        note.contents = comment
        note.userName = annotation.userName
        note.color = annotation.color
        return note
    }

    private static func picture(of canvas: PDFPageSwap.Canvas) -> CGImage? {
        let size = canvas.size
        // 180 dots per inch keeps small type and equations clear.
        let scale = min(2.5, 2800 / max(size.width, size.height))
        let width = Int((size.width * scale).rounded()), height = Int((size.height * scale).rounded())
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        DarkPaper.draw(in: context, rect: CGRect(x: 0, y: 0, width: width, height: height)) { context in
            context.saveGState()
            context.interpolationQuality = .high
            context.scaleBy(x: scale, y: scale)
            let others = canvas.page.annotations.filter { $0.shouldDisplay && !isInPicture($0) }
            others.forEach { $0.shouldDisplay = false }
            // Upright and from the corner of the crop box, as the canvas is.
            canvas.page.draw(with: .cropBox, to: context)
            others.forEach { $0.shouldDisplay = true }
            context.restoreGState()
        }
        return context.makeImage()
    }
}
