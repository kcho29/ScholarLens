import AppKit
import PDFKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Holds the suites that drive a PDF reader. They share the application's events and the reader's zoom, so only one
/// test runs at a time.
@Suite(.serialized) enum WholeWindow {}

/// The whole main window far off screen, driven with real events. What it opens are real PDFs.
@MainActor
final class WholeWindowHost {
    let chat = ScriptedChat(), store = InMemoryStore()
    let library: LibraryFixture
    let app: AppModel
    let window: RootWindow
    let host: NSHostingView<AnyView>

    var session: ReaderSession? { app.reader }
    var undo: UndoManager { window.undoManager! }
    /// The reader's page view. A new one is made for every document.
    var pdfView: ReaderPDFView? { views(ReaderPDFView.self).first }

    init(size: CGSize = CGSize(width: 1400, height: 900), chat service: (any ChatService)? = nil, extractor: any TextExtracting = DocumentExtractor()) async throws {
        await AnnotationHost.startApplication()
        _ = KeyMonitors.areWatched
        // SwiftUI describes its controls only once assistive software asks for them.
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface" as NSString)
        ReaderPreferences.standard = ReaderPreferences(defaults: nil, usualLayout: .paired)
        PDFReaderController.sharedZoom = .fitWidth
        let services = AppServices(store: store, secrets: store, extractor: extractor, importer: StubImporter(), chat: service ?? chat, engine: StubEngine(), tunnel: StubTunnel())
        library = try LibraryFixture(services: services)
        app = library.app
        await app.load()
        app.updateSettings { $0.provider = .endpoint }
        host = ActiveHostingView(rootView: AnyView(RootView().environment(library.app).environment(library.library)))
        host.sizingOptions = []
        host.sceneBridgingOptions = .all
        window = RootWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host
        window.orderBack(nil)
        try #require(await eventually { self.library.library.phase == .ready })
    }

    func close() async {
        app.closeReader()
        await wait(0.2)
        window.orderOut(nil)
        window.contentView = nil
        window.close()
    }

    @discardableResult
    func add(_ file: URL, name: String = "Paper.pdf", project: Project? = nil) async throws -> Document {
        let document = Document(name: name, kind: .pdf, projectID: project?.id)
        #expect(await app.addDocument(document, data: try Data(contentsOf: file)))
        return document
    }

    /// Opens a document and waits until its pages and their annotations are drawn.
    @discardableResult
    func open(_ document: Document) async throws -> ReaderSession {
        app.open(document)
        return try await ready(document)
    }

    @discardableResult
    func ready(_ document: Document) async throws -> ReaderSession {
        try #require(await eventually { self.app.reader?.document.id == document.id && self.app.reader?.pageCount ?? 0 > 0 && self.app.reader?.loading != .loading })
        try #require(await eventually { !self.overlays.isEmpty && self.views(ReaderPDFView.self).count == 1 })
        await wait()
        return try #require(app.reader)
    }

    func wait(_ seconds: Double = 0.3) async {
        await Settling.wait(atLeast: seconds) { [window.firstResponder.map(ObjectIdentifier.init), session?.currentPage, session?.activeAnnotationID] }
    }

    // MARK: Looking

    func views<V: NSView>(_ type: V.Type) -> [V] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return ([host] + toolbarViews).flatMap(all).compactMap { $0 as? V }
    }
    var overlays: [PageOverlayView] { views(PageOverlayView.self) }
    var bar: SelectionActionsBar? { views(SelectionActionsBar.self).first { !$0.isHidden } }
    var annotations: [Annotation] { app.annotations(for: session?.document.id ?? "") }
    func saved(_ id: String) async -> [Annotation] {
        await app.flush()
        return await store.load().annotations[id] ?? []
    }

    /// The first control with this label, looked for as assistive software would.
    func control(_ label: String) -> NSObject? {
        func value(_ object: NSObject, _ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }
        func find(_ element: Any, _ depth: Int) -> NSObject? {
            guard depth < 60, let object = element as? NSObject else { return nil }
            if value(object, "accessibilityLabel") as? String == label || value(object, "accessibilityTitle") as? String == label, value(object, "accessibilityRole") as? String != "AXStaticText" { return object }
            // Asking a pop-up button for its children opens its menu and waits for a choice.
            if object is NSCell || String(describing: Swift.type(of: object)).hasPrefix("PDF") { return nil }
            // Rows describe themselves only to other processes.
            for child in (object as? NSTableView)?.subviews ?? value(object, "accessibilityChildren") as? [Any] ?? [] { if let found = find(child, depth + 1) { return found } }
            return nil
        }
        return find(host, 0) ?? toolbarViews.lazy.compactMap { find($0, 0) }.first
    }

    /// The reader's controls are in the title bar, outside the content of the window.
    private var toolbarViews: [NSView] {
        (window.toolbar?.items ?? []).flatMap { ($0 as? NSToolbarItemGroup)?.subitems ?? [$0] }.compactMap(\.view)
    }

    /// Every text SwiftUI shows, as assistive software reads it.
    func texts() -> [String] {
        func value(_ object: NSObject, _ name: String) -> Any? {
            let selector = NSSelectorFromString(name)
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }
        func collect(_ element: Any, _ depth: Int) -> [String] {
            guard depth < 60, let object = element as? NSObject else { return [] }
            let own = [value(object, "accessibilityLabel") as? String, value(object, "accessibilityValue") as? String].compactMap(\.self).filter { !$0.isEmpty }
            if object is NSCell || String(describing: Swift.type(of: object)).hasPrefix("PDF") { return own }
            return own + ((object as? NSTableView)?.subviews ?? value(object, "accessibilityChildren") as? [Any] ?? []).flatMap { collect($0, depth + 1) }
        }
        return collect(host, 0) + toolbarViews.flatMap { collect($0, 0) }
    }
    func shows(_ text: String) -> Bool { texts().contains { $0.contains(text) } }

    /// Presses a control. False when there is none.
    @discardableResult
    func press(_ label: String) async -> Bool {
        let control = control(label), selector = NSSelectorFromString("accessibilityPerformPress")
        guard let control, control.responds(to: selector) else { return false }
        _ = control.perform(selector)
        await wait()
        return true
    }

    // MARK: Acting

    func select(_ text: String, page number: Int = 1) async throws {
        let view = try #require(pdfView), page = try #require(view.document?.page(at: number - 1))
        let range = try #require((page.string as NSString?)?.range(of: text))
        window.makeFirstResponder(view)
        view.setCurrentSelection(page.selection(for: range), animate: false)
        await wait()
    }

    /// Window coordinates of the middle of some words on a page.
    func point(of text: String, page number: Int = 1) throws -> CGPoint {
        let view = try #require(pdfView), page = try #require(view.document?.page(at: number - 1))
        let range = try #require((page.string as NSString?)?.range(of: text))
        let selection: PDFSelection? = page.selection(for: range)
        let bounds = try #require(selection).bounds(for: page)
        return view.convert(view.convert(CGPoint(x: bounds.midX, y: bounds.midY), from: page), to: nil)
    }

    func post(_ type: NSEvent.EventType, _ point: CGPoint) {
        let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        NSApp.postEvent(event, atStart: false)
    }
    func click(_ point: CGPoint) async {
        post(.leftMouseDown, point)
        post(.leftMouseUp, point)
        await wait(0.4)
    }

    /// Goes through the reader's key monitor, then the window, as for the key window.
    func key(_ characters: String, code: UInt16 = 0, _ modifiers: NSEvent.ModifierFlags = []) async {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        KeyMonitors.tookLastKey = false
        NSApp.postEvent(event, atStart: false)
        await wait(0.1)
        // The application offers keys with Command, and Escape, to its key window first, and has none while it is in
        // the background.
        if modifiers.contains(.command) || code == 53, !KeyMonitors.tookLastKey, !window.performKeyEquivalent(with: event), code == 53 {
            window.firstResponder?.doCommand(by: #selector(NSResponder.cancelOperation))
        }
        // Nor does it pass Return on to a field.
        if code == 36, modifiers.isDisjoint(with: .command), !KeyMonitors.tookLastKey, let editor = window.firstResponder as? NSTextView {
            NSApp.postEvent(event, atStart: true)
            _ = NSApp.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true)
            editor.keyDown(with: event)
        }
        await wait()
    }
    func escape() async { await key("\u{1b}", code: 53) }

    func type(_ text: String) async throws {
        try #require(await eventually { self.window.firstResponder is NSTextView })
        try #require(window.firstResponder as? NSTextView).insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
        await wait(0.1)
    }

    /// Writes a picture when SCHOLARLENS_SNAPSHOTS names a folder.
    func snapshot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"], let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        window.effectiveAppearance.performAsCurrentDrawingAppearance { host.cacheDisplay(in: host.bounds, to: bitmap) }
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

/// `NSHostingView` overrides `acceptsFirstMouse(for:)`, so the swizzle on `NSView` does not reach SwiftUI gestures.
final class ActiveHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class RootWindow: FrontWindow {
    private(set) var isInFullScreen = false

    /// Says what a real change to full screen says, and leaves the screen of the person using this Mac alone.
    override func toggleFullScreen(_ sender: Any?) {
        isInFullScreen.toggle()
        NotificationCenter.default.post(name: isInFullScreen ? NSWindow.willEnterFullScreenNotification : NSWindow.willExitFullScreenNotification, object: self)
        NotificationCenter.default.post(name: isInFullScreen ? NSWindow.didEnterFullScreenNotification : NSWindow.didExitFullScreenNotification, object: self)
    }

    override var styleMask: NSWindow.StyleMask {
        get { isInFullScreen ? super.styleMask.union(.fullScreen) : super.styleMask }
        set { super.styleMask = newValue }
    }
}

/// Notices when an event monitor keeps a key to itself.
@MainActor
enum KeyMonitors {
    static var tookLastKey = false

    static let areWatched: Void = {
        let selector = #selector(NSEvent.addLocalMonitorForEvents(matching:handler:))
        guard let method = class_getClassMethod(NSEvent.self, selector) else { return }
        typealias Handler = @convention(block) (NSEvent) -> NSEvent?
        typealias Add = @convention(c) (AnyClass, Selector, UInt64, @escaping Handler) -> AnyObject?
        let original = unsafeBitCast(method_getImplementation(method), to: Add.self)
        let replacement: @convention(block) (AnyClass, UInt64, @escaping Handler) -> AnyObject? = { type, mask, handler in
            original(type, selector, mask) { event in
                let isKey = event.type == .keyDown, result = handler(event)
                if isKey, result == nil { MainActor.assumeIsolated { tookLastKey = true } }
                return result
            }
        }
        method_setImplementation(method, imp_implementationWithBlock(replacement))
    }()
}
