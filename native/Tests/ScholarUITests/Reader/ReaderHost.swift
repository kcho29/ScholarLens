import AppKit
import PDFKit
import ScholarCore
import SwiftUI
import Testing
import WebKit
@testable import ScholarUI

/// The whole main window, off screen, with a real library on disk, the real extractor and a model that answers when told.
@MainActor
final class ReaderHost {
    let app: AppModel
    let library: LibraryModel
    let chat = MarginaliaChat()
    let window: ReaderWindow
    let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)

    init(size: CGSize = CGSize(width: 1360, height: 820), dark: Bool = false, index: Bool = false) async throws {
        await AnnotationHost.startApplication()
        ArticlePositions.standard = ArticlePositions(defaults: nil)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var services = AppServices.stub()
        services.store = FileLibraryStore(root: root)
        services.extractor = DocumentExtractor(readPresentation: { try PPTXParser().documentText(from: $0) })
        services.chat = chat
        if index { services.index = LibraryIndex(root: root) }
        app = AppModel(services: services)
        library = LibraryModel(app: app, defaults: UserDefaults(suiteName: root.appending(path: "preferences").path)!)
        await library.start()
        app.updateSettings { $0.provider = .endpoint; $0.appearance = dark ? .dark : .light }
        window = ReaderWindow(contentRect: .init(origin: .init(x: -9000, y: -9000), size: size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        let view = NSHostingView(rootView: RootView().environment(app).environment(library))
        view.sceneBridgingOptions = .all
        window.contentView = view
        window.setContentSize(size)
        window.orderBack(nil)
        await wait(0.3)
    }

    func close() async {
        app.closeReader()
        await wait(0.1)
        window.contentView = nil
        window.close()
        NSApp.appearance = nil
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    func add(_ name: String, _ kind: DocumentKind, _ data: Data, article: ArticleInfo? = nil) async -> Document {
        let document = Document(name: name, kind: kind, article: article)
        #expect(await app.addDocument(document, data: data))
        return document
    }

    func open(_ document: Document) async {
        library.open(document.id)
        await until { self.isShowing(document) }
    }

    /// The viewer of this document is on screen and has opened it.
    func isShowing(_ document: Document) -> Bool {
        guard let session = app.reader, session.document.id == document.id, session.pageCount > 0 else { return false }
        return switch document.kind {
        case .pdf: views(PDFView.self).count == 1 && views(ArticleWebView.self).isEmpty && views(SlideNSTextView.self).isEmpty
        case .pptx: !views(SlideNSTextView.self).isEmpty && views(PDFView.self).isEmpty && views(ArticleWebView.self).isEmpty
        default: views(ArticleWebView.self).count == 1 && views(PDFView.self).isEmpty && views(SlideNSTextView.self).isEmpty
        }
    }

    func wait(_ seconds: Double = 0.2) async { try? await Task.sleep(for: .seconds(seconds)) }

    @discardableResult
    func until(_ condition: () async -> Bool, _ location: SourceLocation = #_sourceLocation) async -> Bool {
        for _ in 0..<400 {
            if await condition() { return true }
            await wait(0.02)
        }
        Issue.record("Timed out", sourceLocation: location)
        return false
    }

    func views<V: NSView>(_ type: V.Type) -> [V] {
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        return window.contentView.map(all)?.compactMap { $0 as? V } ?? []
    }

    /// Through the application, so that the viewers' key monitors see it as they do in the real app.
    /// Keys go to the application's key window, which other suites need as well, so it is borrowed for the moment.
    /// The application itself stays in the background.
    func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = []) async {
        let previous = NSApp.keyWindow
        window.makeKey()
        defer { if let previous, previous !== window { previous.makeKey() } else { window.resignKey() } }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
            NSApp.sendEvent(event)
        }
        // WebKit looks at a key in its own process and then sends it again.
        await wait(0.12)
    }
    func right() async { await key(String(UnicodeScalar(NSRightArrowFunctionKey)!), 124, [.function, .numericPad]) }
    func left() async { await key(String(UnicodeScalar(NSLeftArrowFunctionKey)!), 123, [.function, .numericPad]) }
    func escape() async { await key("\u{1B}", 53) }

    /// Straight to the page: WebKit ignores clicks that come through a window that is not really in front.
    func click(_ web: ArticleWebView, _ point: CGPoint) async {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: web.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            type == .leftMouseDown ? web.mouseDown(with: event) : web.mouseUp(with: event)
        }
        await wait()
    }

    /// Runs in the article's page, in the reader's own world.
    func js(_ expression: String) async -> String {
        guard let web = views(ArticleWebView.self).first else { return "no page" }
        return await withCheckedContinuation { continuation in
            web.callAsyncJavaScript("return String(\(expression))", arguments: [:], in: nil, in: ArticleWebView.world) { result in
                continuation.resume(returning: (try? result.get()) as? String ?? "failed")
            }
        }
    }

    func painted(_ name: String) async -> String { await js("[...(CSS.highlights.get('\(name)') ?? [])].map(r => r.toString()).join('|')") }

    var railWidth: CGFloat { views(PanelDividerView.self).first { $0.side == .rail }?.panelWidth ?? 0 }

    /// As the window server composes it, web pages and translucent panels included. Only with SCHOLARLENS_SNAPSHOTS.
    @discardableResult
    func picture(_ name: String) throws -> NSBitmapImageRep? {
        guard let folder = ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"] else { return nil }
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let image = try #require(unsafeBitCast(symbol, to: Capture.self)(.null, 8, UInt32(window.windowNumber), 1)).takeRetainedValue()
        let bitmap = NSBitmapImageRep(cgImage: image)
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(filePath: folder).appending(path: name + ".png"))
        return bitmap
    }
}

/// Behaves as the key window without taking focus, and counts full screen instead of taking over the display.
final class ReaderWindow: NSWindow {
    var fullScreenRequests = 0
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
    override func toggleFullScreen(_ sender: Any?) { fullScreenRequests += 1 }
    /// The application offers shortcuts to the key window, which this one only claims to be. Input methods ignore a
    /// background app, so a text field gets the command that Escape or Return would send.
    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            if !event.modifierFlags.isDisjoint(with: [.command, .control]) || event.keyCode == 53, performKeyEquivalent(with: event) { return }
            if event.keyCode == 53, let text = firstResponder as? NSTextView { return text.doCommand(by: #selector(cancelOperation)) }
            if event.keyCode == 36, let field = firstResponder as? NSTextView, field.isFieldEditor {
                // The field asks the application whether Shift was down.
                NSApp.postEvent(event, atStart: true)
                _ = NSApp.nextEvent(matching: .keyDown, until: .distantPast, inMode: .default, dequeue: true)
                return field.doCommand(by: #selector(insertNewline))
            }
        }
        super.sendEvent(event)
    }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
