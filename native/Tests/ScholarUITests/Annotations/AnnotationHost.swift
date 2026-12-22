import AppKit
import PDFKit
import ScholarCore
@testable import ScholarUI

/// A plain PDF view in a window far off screen, driven with real events.
@MainActor
final class AnnotationHost {
    let window: NSWindow
    let pdfView = PDFView()
    let model: AppModel
    let session: ReaderSession
    let controller: PDFAnnotationController
    let document: PDFDocument
    let documentID: String

    var annotations: [Annotation] { model.annotations(for: documentID) }
    var undo: UndoManager { window.undoManager! }

    init(pages: Int = 4, size: CGSize = CGSize(width: 900, height: 1000), saved: [Annotation] = [], controllerFirst: Bool = true, prepare: (PDFDocument) -> Void = { _ in }) async {
        atexit { print(Thread.callStackSymbols.joined(separator: "\n")) }
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        document = Self.makePDF(pages: pages)
        prepare(document)
        model = AppModel(services: .stub())
        await model.load()
        let record = Document(name: "Paper.pdf", kind: .pdf)
        documentID = record.id
        _ = await model.addDocument(record, data: Data())
        model.setAnnotations(saved, for: record.id)
        session = ReaderSession(document: record, fileURL: URL(filePath: "/dev/null"), page: 1)

        window = NSWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        pdfView.frame = window.contentView!.bounds
        pdfView.autoresizingMask = [.width, .height]
        pdfView.displayMode = .singlePageContinuous
        window.contentView!.addSubview(pdfView)
        if !controllerFirst { pdfView.document = document }
        controller = PDFAnnotationController(pdfView: pdfView, session: session, model: model)
        controller.isMouseDown = { false }
        if controllerFirst { pdfView.document = document }
        pdfView.scaleFactor = 1
        window.orderBack(nil)
        window.makeFirstResponder(pdfView)
        await wait()
    }

    func close() {
        controller.invalidate()
        window.orderOut(nil)
        window.close()
    }

    /// Lets PDFKit, SwiftUI and the settle timer run, handling queued events.
    func wait(_ seconds: Double = 0.25) async {
        let end = Date.now + seconds
        while Date.now < end {
            pump()
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func pump() {
        while let event = NSApp.nextEvent(matching: .any, until: .distantPast, inMode: .default, dequeue: true) { NSApp.sendEvent(event) }
    }

    func page(_ number: Int) -> PDFPage { document.page(at: number - 1)! }

    /// Window coordinates of a point given in percent of a page as shown.
    func point(_ x: Double, _ y: Double, page number: Int = 1) -> CGPoint {
        let page = page(number)
        let inPage = AnnotationGeometry(page: page).pagePoint(fromPercent: CGPoint(x: x, y: y))
        return pdfView.convert(pdfView.convert(inPage, from: page), to: nil)
    }

    func post(_ type: NSEvent.EventType, _ point: CGPoint, clicks: Int = 1, modifiers: NSEvent.ModifierFlags = []) {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: type == .leftMouseUp ? 0 : 1)!
        NSApp.postEvent(event, atStart: false)
    }

    func click(_ point: CGPoint) async {
        post(.leftMouseDown, point)
        post(.leftMouseUp, point)
        await wait()
    }

    func drag(from start: CGPoint, to end: CGPoint) async {
        post(.leftMouseDown, start)
        for step in 1...6 {
            let t = CGFloat(step) / 6
            post(.leftMouseDragged, CGPoint(x: start.x + (end.x - start.x) * t, y: start.y + (end.y - start.y) * t))
        }
        post(.leftMouseUp, end)
        await wait()
    }

    func key(_ characters: String, code: UInt16, modifiers: NSEvent.ModifierFlags = []) async {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            NSApp.postEvent(event, atStart: false)
        }
        await wait()
    }

    func select(_ text: String) async {
        let found = document.findString(text, withOptions: []).first!
        pdfView.setCurrentSelection(found, animate: false)
        await wait()
    }

    func note(_ id: String, page: Int = 1) -> NoteView? { controller.overlays[page - 1]?.notes[id] }

    static func makePDF(pages: Int) -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &box, nil)!
        for page in 1...pages {
            context.beginPDFPage(nil)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            for line in 0..<40 {
                ("Page \(page) line \(line) the quick brown fox jumps over the lazy dog" as NSString)
                    .draw(at: CGPoint(x: 72, y: 720 - CGFloat(line) * 16), withAttributes: [.font: NSFont.systemFont(ofSize: 12)])
            }
            context.endPDFPage()
        }
        NSGraphicsContext.current = nil
        context.closePDF()
        return PDFDocument(data: data as Data)!
    }
}
