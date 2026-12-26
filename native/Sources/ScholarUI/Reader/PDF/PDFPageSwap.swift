import AppKit
import CoreText
import PDFKit

/// Replaces the content of some pages of a PDF and leaves the rest of the file alone. Drawing a whole document again would
/// lose its outline, its links and its notes. New pages keep the boxes and rotation of the old ones, so positions measured
/// on the old page, such as the reader's highlights, still fit.
enum PDFPageSwap {
    /// The page being drawn. The context works in upright coordinates: the page as shown, with its origin at the bottom left.
    struct Canvas {
        let page: PDFPage
        let content: CGPDFPage
        let context: CGContext
        /// The size of the page as shown.
        let size: CGSize
        /// From the page's own coordinates to upright ones.
        let upright: CGAffineTransform

        /// Text that can be selected, copied and searched, but not seen. It runs along the bottom edge of the line, which on a
        /// page with a sideways table or a crooked scan is not level.
        func addInvisibleText(_ string: String, from start: CGPoint, to end: CGPoint, height: CGFloat) {
            let text = string.trimmingCharacters(in: .whitespacesAndNewlines)
            let length = hypot(end.x - start.x, end.y - start.y)
            guard !text.isEmpty, length > 1, height > 1 else { return }
            let font = CTFontCreateWithName("Helvetica" as CFString, max(1, height * 0.85), nil)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: font]))
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, nil))
            guard width > 0 else { return }
            context.saveGState()
            context.setTextDrawingMode(.invisible)
            context.textMatrix = .identity
            context.translateBy(x: start.x, y: start.y)
            context.rotate(by: atan2(end.y - start.y, end.x - start.x))
            context.scaleBy(x: length / width, y: 1)
            context.textPosition = CGPoint(x: 0, y: max(0, height - ascent - descent) / 2 + descent)
            CTLineDraw(line, context)
            context.restoreGState()
        }
    }

    enum Failure: Error { case unreadable, restricted, couldNotWrite }
    static let restriction = "The author of this PDF does not allow changes to it."

    /// Its own copy: a `PDFDocument` must not be shared between threads.
    static func open(_ url: URL, password: String?) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw Failure.unreadable }
        if document.isLocked, let password { document.unlock(withPassword: password) }
        guard !document.isLocked, document.pageCount > 0 else { throw Failure.unreadable }
        // PDFKit would ignore every change without an error.
        guard document.allowsDocumentAssembly, document.allowsCommenting else { throw Failure.restricted }
        return document
    }

    /// Runs away from the main thread. A detached task does not hear about cancellation by itself.
    static func inBackground<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated, operation: work)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// `draw` returns false to keep a page as it is. `replaced` is the number of pages that changed; with none, there is no data.
    /// `keep` says what becomes of an annotation on a new page: the same one, another, or none.
    static func rewrite(_ document: PDFDocument, pages: [Int], onProgress: (_ done: Int) -> Void, keep: (PDFAnnotation) -> PDFAnnotation? = { $0 }, draw: (Canvas) throws -> Bool) throws -> (data: Data?, replaced: Int) {
        let output = NSMutableData()
        guard let consumer = CGDataConsumer(data: output as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw Failure.couldNotWrite }
        /// Where each new page is in `output`, and which page it stands for.
        var drawn: [(index: Int, position: Int)] = []
        var position = 0
        for (done, index) in pages.enumerated() {
            try Task.checkCancellation()
            onProgress(done)
            try autoreleasepool {
                guard let page = document.page(at: index), let content = page.pageRef else { return }
                let crop = content.getBoxRect(.cropBox)
                let size = content.rotationAngle % 180 == 0 ? crop.size : CGSize(width: crop.height, height: crop.width)
                guard size.width > 1, size.height > 1 else { return }
                let upright = content.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true)
                var box = content.getBoxRect(.mediaBox)
                context.beginPDFPage([kCGPDFContextMediaBox: Data(bytes: &box, count: MemoryLayout<CGRect>.size)] as CFDictionary)
                context.saveGState()
                context.concatenate(upright.inverted())
                defer {
                    context.restoreGState()
                    context.endPDFPage()
                    position += 1
                }
                if try draw(Canvas(page: page, content: content, context: context, size: size, upright: upright)) { drawn.append((index, position)) }
            }
        }
        context.closePDF()
        guard !drawn.isEmpty else { return (nil, 0) }
        try Task.checkCancellation()

        guard let source = PDFDocument(data: output as Data) else { throw Failure.couldNotWrite }
        var successors: [ObjectIdentifier: PDFPage] = [:]
        /// Keeps the old pages alive, so that no new page can take the identity of one.
        var retired: [PDFPage] = []
        // Links are read before any page goes: afterwards a named destination leads nowhere.
        // A destination also forgets its page once that page is gone, so the page is noted beside it.
        let links = (0..<document.pageCount).compactMap { document.page(at: $0) }.flatMap(\.annotations).compactMap { link in
            target(of: link).flatMap { Target($0) }.map { (link, $0) }
        }
        let headings = document.outlineRoot.map(descendants)?.compactMap { item in
            (item.destination ?? (item.action as? PDFActionGoTo)?.destination).flatMap { Target($0) }.map { (item, $0) }
        } ?? []
        for (index, position) in drawn {
            guard let old = document.page(at: index), let new = source.page(at: position)?.copy() as? PDFPage else { throw Failure.couldNotWrite }
            for box in [PDFDisplayBox.mediaBox, .cropBox, .bleedBox, .trimBox, .artBox] { new.setBounds(old.bounds(for: box), for: box) }
            new.rotation = old.rotation
            for annotation in old.annotations {
                old.removeAnnotation(annotation)
                if let annotation = keep(annotation) { new.addAnnotation(annotation) }
            }
            document.removePage(at: index)
            document.insert(new, at: index)
            guard document.page(at: index) === new else { throw Failure.couldNotWrite }
            successors[ObjectIdentifier(old)] = new
            retired.append(old)
        }
        func moved(_ target: Target) -> PDFDestination? {
            guard let page = successors[ObjectIdentifier(target.page)] else { return nil }
            let result = PDFDestination(page: page, at: target.point)
            result.zoom = target.zoom
            return result
        }
        for (link, target) in links { if let new = moved(target) { link.action = PDFActionGoTo(destination: new) } }
        for (item, target) in headings { if let new = moved(target) { item.destination = new } }
        guard let data = withExtendedLifetime(retired, { document.dataRepresentation() }) else { throw Failure.couldNotWrite }
        return (data, drawn.count)
    }

    private struct Target {
        let page: PDFPage, point: CGPoint, zoom: CGFloat

        init?(_ destination: PDFDestination) {
            guard let page = destination.page else { return nil }
            (self.page, point, zoom) = (page, destination.point, destination.zoom)
        }
    }

    private static func target(of link: PDFAnnotation) -> PDFDestination? {
        guard link.type == "Link" else { return nil }
        return (link.action as? PDFActionGoTo)?.destination ?? link.destination
    }

    private static func descendants(of item: PDFOutline) -> [PDFOutline] {
        (0..<item.numberOfChildren).compactMap { item.child(at: $0) }.flatMap { [$0] + descendants(of: $0) }
    }
}
