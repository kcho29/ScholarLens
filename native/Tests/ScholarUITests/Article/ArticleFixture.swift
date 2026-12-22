import AppKit
import ScholarCore
import SwiftUI
import Testing
import WebKit
@testable import ScholarUI

/// A document in a real reader, in a window far off screen.
@MainActor
final class ArticleFixture {
    let model: AppModel
    let session: ReaderSession
    let article: ArticleController
    let window: NSWindow
    let folder: URL
    var opened: [URL] = []

    var webView: ArticleWebView { article.canvas.webView }
    var documentID: String { session.document.id }
    var annotations: [Annotation] { model.annotations(for: documentID) }

    init(_ contents: Data, _ kind: DocumentKind, info: ArticleInfo? = nil, saved: [Annotation] = [], positions: ArticlePositions = .init(), id: String = "doc-test", size: CGSize = CGSize(width: 900, height: 700), dark: Bool = false, chrome: Bool = false) async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "article-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "document")
        try contents.write(to: file)
        model = AppModel(services: .stub())
        await model.load()
        let document = Document(id: id, name: "An article", kind: kind, article: info)
        _ = await model.addDocument(document, data: Data())
        model.setAnnotations(saved, for: id)
        session = ReaderSession(document: document, fileURL: file, page: 1)
        article = ArticleController(session: session, model: model, positions: positions)
        article.isMouseDown = { false }
        window = KeyWindow(contentRect: CGRect(origin: CGPoint(x: -6000, y: -6000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if chrome {
            window.contentView = NSHostingView(rootView: ArticleContentView(article: article).environment(model))
        } else {
            article.canvas.frame = CGRect(origin: .zero, size: size)
            window.contentView!.addSubview(article.canvas)
        }
        window.orderBack(nil)
        article.openLink = { [weak self] in self?.opened.append($0) }
        if chrome { try await until { self.article.phase != .loading } } else { await article.open() }
    }

    convenience init(_ text: String, _ kind: DocumentKind, info: ArticleInfo? = nil, saved: [Annotation] = [], positions: ArticlePositions = .init(), dark: Bool = false, chrome: Bool = false) async throws {
        try await self.init(Data(text.utf8), kind, info: info, saved: saved, positions: positions, dark: dark, chrome: chrome)
    }

    func close() {
        article.close()
        window.orderOut(nil)
        window.contentView = nil
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Waits for something slow, so a busy machine does not fail the test.
    func until(_ condition: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        for _ in 0..<400 {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        let marks = await js("[...CSS.highlights.keys()].map(k => k + CSS.highlights.get(k).size)")
        Issue.record("Timed out. Phase \(article.phase), find \(article.find.status), marks \(marks), active \(session.activeAnnotationID ?? "none")", sourceLocation: sourceLocation)
    }

    /// Runs in the reader's world and returns a string.
    func js(_ expression: String) async -> String {
        await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript("return String(\(expression))", arguments: [:], in: nil, in: ArticleWebView.world) { result in
                switch result {
                case .success(let value): continuation.resume(returning: value as? String ?? "nil")
                case .failure(let error): continuation.resume(returning: "failed: \(error)")
                }
            }
        }
    }

    var bodyHTML: String { get async { await js("document.getElementById('article').innerHTML") } }
    func text() async -> String { await article.index?.string(0..<Int.max) ?? "" }

    /// Selects the nth occurrence and waits until the actions offer themselves.
    func select(_ text: String, occurrence: Int = 1) async throws {
        let all = await self.text() as NSString
        var range = NSRange(location: 0, length: 0)
        for _ in 0..<occurrence {
            range = all.range(of: text, range: NSRange(location: NSMaxRange(range), length: all.length - NSMaxRange(range)))
            try #require(range.location != NSNotFound)
        }
        try await select(range.location..<NSMaxRange(range))
    }

    func select(_ range: Range<Int>) async throws {
        _ = await js("reader.select(\(range.lowerBound), \(range.upperBound))")
        try await until { self.article.actions?.isVisible == true && self.article.hasSelection }
    }

    /// What the page highlights under a name.
    func painted(_ name: String) async -> [String] {
        let joined = await js("[...(CSS.highlights.get('\(name)') ?? [])].map(r => r.toString()).join('|')")
        return joined.isEmpty ? [] : joined.components(separatedBy: "|")
    }

    /// The middle of a character, in the web view.
    func point(at offset: Int) async -> CGPoint {
        _ = await js("reader.reveal(\(offset), \(offset + 1), 0.3, false)")
        let numbers = await js("(() => { getSelection().removeAllRanges(); reader.select(\(offset), \(offset + 1)); const r = getSelection().getRangeAt(0).getBoundingClientRect(); getSelection().removeAllRanges(); return [r.x + r.width / 2, r.y + r.height / 2]; })()")
            .split(separator: ",").compactMap { Double($0) }
        return CGPoint(x: numbers.first ?? -1, y: numbers.last ?? -1)
    }

    func click(_ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: webView.convert(point, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
            type == .leftMouseDown ? webView.mouseDown(with: event) : webView.mouseUp(with: event)
        }
    }

    func picture() async throws -> NSImage { try await webView.takeSnapshot(configuration: nil) }

    /// Writes a picture when SCHOLARLENS_SNAPSHOTS names a folder.
    func snapshot(_ name: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["SCHOLARLENS_SNAPSHOTS"] else { return }
        try await Task.sleep(for: .milliseconds(300))
        let page = try await picture()
        let host = window.contentView!
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(host.bounds.width) * 2, pixelsHigh: Int(host.bounds.height) * 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        bitmap.size = host.bounds.size
        host.cacheDisplay(in: host.bounds, to: bitmap)
        // The web view draws in another process, so its picture is put in place, with what floats over it on top.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        page.draw(in: webView.convert(webView.bounds, to: nil))
        if let bar = article.actions?.barView, !bar.isHidden, let part = bar.bitmapImageRepForCachingDisplay(in: bar.bounds) {
            bar.cacheDisplay(in: bar.bounds, to: part)
            part.draw(in: bar.convert(bar.bounds, to: nil))
        }
        NSGraphicsContext.restoreGraphicsState()
        try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
}

/// Behaves as the key window without taking focus from the person using this Mac.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    override var canBecomeKey: Bool { true }
}
