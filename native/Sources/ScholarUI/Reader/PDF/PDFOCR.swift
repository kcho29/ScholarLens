import AppKit
import Foundation
import PDFKit
import Vision

/// Finds the text on scanned pages with Apple's Vision, on this Mac, and lays it invisibly over them so that it can be
/// selected, searched and quoted. Pages that have text already are not touched.
enum PDFOCR {
    enum Failure: LocalizedError {
        case unreadable, restricted, nothingToRecognize, noTextFound, couldNotWrite

        var errorDescription: String? {
            switch self {
            case .unreadable: "This PDF could not be read."
            case .restricted: PDFPageSwap.restriction
            case .nothingToRecognize: "Every page already has selectable text."
            case .noTextFound: "No text was found on the scanned pages."
            case .couldNotWrite: "The recognized text could not be added to this PDF."
            }
        }
    }

    struct Result: Sendable {
        var data: Data
        var recognizedPages: Int
    }

    /// A scan may still carry a stamped page number or a download notice.
    static let fewestCharacters = 20

    static func recognize(url: URL, password: String?, onProgress: @escaping @Sendable (_ done: Int, _ total: Int) -> Void) async throws -> Result {
        try await PDFPageSwap.inBackground {
            do {
                let document = try PDFPageSwap.open(url, password: password)
                let scanned = try (0..<document.pageCount).filter { index in
                    try Task.checkCancellation()
                    return autoreleasepool { (document.page(at: index)?.string ?? "").filter { !$0.isWhitespace }.count < fewestCharacters }
                }
                guard !scanned.isEmpty else { throw Failure.nothingToRecognize }
                let result = try PDFPageSwap.rewrite(document, pages: scanned, onProgress: { onProgress($0, scanned.count) }) { canvas in
                    let lines = try lines(on: canvas)
                    guard !lines.isEmpty else { return false }
                    canvas.context.saveGState()
                    canvas.context.concatenate(canvas.upright)
                    canvas.context.drawPDFPage(canvas.content)
                    canvas.context.restoreGState()
                    for line in lines { canvas.addInvisibleText(line.text, from: line.start, to: line.end, height: line.height) }
                    return true
                }
                guard let data = result.data else { throw Failure.noTextFound }
                return Result(data: data, recognizedPages: result.replaced)
            } catch PDFPageSwap.Failure.unreadable {
                throw Failure.unreadable
            } catch PDFPageSwap.Failure.restricted {
                throw Failure.restricted
            } catch PDFPageSwap.Failure.couldNotWrite {
                throw Failure.couldNotWrite
            }
        }
    }

    /// Without the lines the page has as text already.
    private static func lines(on canvas: PDFPageSwap.Canvas) throws -> [(text: String, start: CGPoint, end: CGPoint, height: CGFloat)] {
        guard let image = picture(of: canvas) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let size = canvas.size, toPage = canvas.upright.inverted()
        return (request.results ?? []).compactMap { found in
            guard let text = found.topCandidates(1).first?.string else { return nil }
            func point(_ share: CGPoint) -> CGPoint { CGPoint(x: share.x * size.width, y: share.y * size.height) }
            let start = point(found.bottomLeft), end = point(found.bottomRight), top = point(found.topLeft)
            let box = found.boundingBox
            let rect = CGRect(origin: point(box.origin), size: CGSize(width: box.width * size.width, height: box.height * size.height))
            let known = canvas.page.selection(for: rect.applying(toPage))?.string ?? ""
            return known.allSatisfy(\.isWhitespace) ? (text, start, end, hypot(top.x - start.x, top.y - start.y)) : nil
        }
    }

    private static func picture(of canvas: PDFPageSwap.Canvas) -> CGImage? {
        let longest = max(canvas.size.width, canvas.size.height)
        // Letters of a printed page come out some 30 pixels tall, which Vision reads well.
        let scale = min(max(longest * 2.5, 1400), 2800) / longest
        let width = Int((canvas.size.width * scale).rounded()), height = Int((canvas.size.height * scale).rounded())
        guard width > 0, height > 0, let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.setFillColor(NSColor.lightPDFPaper.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: scale, y: scale)
        context.concatenate(canvas.upright)
        context.drawPDFPage(canvas.content)
        return context.makeImage()
    }
}
