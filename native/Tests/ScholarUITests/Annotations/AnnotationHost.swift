import AppKit
import PDFKit
import ScholarCore
import Testing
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
        await Self.startApplication()
        document = Self.makePDF(pages: pages)
        prepare(document)
        model = AppModel(services: .stub())
        await model.load()
        let record = Document(name: "Paper.pdf", kind: .pdf)
        documentID = record.id
        _ = await model.addDocument(record, data: Data())
        model.setAnnotations(saved, for: record.id)
        session = ReaderSession(document: record, fileURL: URL(filePath: "/dev/null"), page: 1)

        window = FrontWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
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
        await until { self.controller.overlays[0] != nil }
    }

    /// Waits for something slow, so a busy machine does not fail the test.
    func until(_ condition: () -> Bool) async {
        for _ in 0..<100 where !condition() { await wait(0.03) }
    }

    func close() {
        controller.invalidate()
        window.orderOut(nil)
        window.close()
    }

    /// Runs the real event loop under the tests. Without it AppKit can stop the test runner's own
    /// loop at the end of an animation, which ends the process with success and no results.
    private static let isRunning: Void = {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // Otherwise AppKit drops clicks as the "first click" on a background app. The app cannot be
        // activated for real: that would take focus from the person using this Mac.
        let accepts: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        if let method = class_getInstanceMethod(NSView.self, #selector(NSView.acceptsFirstMouse(for:))) {
            method_setImplementation(method, imp_implementationWithBlock(accepts))
        }
        RunLoop.main.perform { MainActor.assumeIsolated { NSApp.run() } }
    }()

    static func startApplication() async {
        MouseButtons.pressed = { 0 }
        _ = isRunning
        while !NSApp.isRunning { try? await Task.sleep(for: .milliseconds(5)) }
    }

    /// Lets PDFKit, SwiftUI and the settle timer run, and queued events arrive.
    func wait(_ seconds: Double = 0.25) async {
        await Settling.wait(atLeast: seconds) {
            [annotations.count, session.activeAnnotationID, window.firstResponder.map(ObjectIdentifier.init), pdfView.currentSelection?.string]
                + controller.overlays.values.flatMap { overlay in
                    [AnyHashable(overlay.shapes.count)] + overlay.notes.values.map { AnyHashable(NSStringFromRect($0.frame)) }.sorted { "\($0)" < "\($1)" }
                }
        }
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
            // As the application does for the key window.
            if type == .keyDown, !modifiers.isDisjoint(with: [.command, .control]) || code == 53, window.performKeyEquivalent(with: event) { break }
            if type == .keyDown, code == 36, let editor = window.firstResponder as? NSTextView {
                // Input methods ignore a background app, so give the editor the command they would send.
                makeCurrent(event)
                editor.doCommand(by: #selector(NSResponder.insertNewline))
                break
            }
            NSApp.postEvent(event, atStart: false)
        }
        await wait()
    }

    /// Makes an event `NSApp.currentEvent` without delivering it.
    func makeCurrent(_ event: NSEvent) {
        NSApp.postEvent(event, atStart: true)
        _ = NSApp.nextEvent(matching: .init(type: event.type), until: .distantPast, inMode: .default, dequeue: true)
    }

    func select(_ text: String) async {
        let found = document.findString(text, withOptions: []).first!
        pdfView.setCurrentSelection(found, animate: false)
        await wait()
    }

    /// The open text editor, once it has focus.
    func editor() async throws -> NSTextView {
        await until { self.window.firstResponder is NSTextView }
        return try #require(window.firstResponder as? NSTextView)
    }

    func type(_ text: String) async throws {
        try await editor().insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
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

/// Behaves as the key window without taking focus from the person using this Mac.
class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}
