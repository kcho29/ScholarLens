import AppKit
import SwiftUI
import WebKit

/// A web view that shows one page and never leaves it.
final class ArticleWebView: WKWebView {
    static let world = WKContentWorld.world(name: "ScholarLensReader")

    /// Changes WebKit's context menu before it opens.
    var prepareMenu: ((NSMenu) -> Void)?

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.preferences.isElementFullscreenEnabled = false
        // Runs apart from the page, which has no scripts of its own.
        configuration.userContentController.addUserScript(WKUserScript(source: articlePageScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: Self.world))
        super.init(frame: .zero, configuration: configuration)
        allowsLinkPreview = false
        syncSheetBackground()
        setAccessibilityLabel("Document")
        // Dropped files belong to the library, not the page.
        unregisterDraggedTypes()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncSheetBackground()
    }

    func syncSheetBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            underPageBackgroundColor = .sheet
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        // Everything else reloads, downloads or opens windows.
        let kept: Set = ["WKMenuItemIdentifierCopy", "WKMenuItemIdentifierLookUp", "WKMenuItemIdentifierTranslate", "WKMenuItemIdentifierSearchWeb", "WKMenuItemIdentifierShareMenu", "WKMenuItemIdentifierSpeechMenu"]
        for item in menu.items where !item.isSeparatorItem && !kept.contains(item.identifier?.rawValue ?? "") { menu.removeItem(item) }
        prepareMenu?(menu)
        for (index, item) in menu.items.enumerated().reversed() where item.isSeparatorItem {
            if index == menu.items.count - 1 || index == 0 || menu.items[index + 1].isSeparatorItem { menu.removeItem(at: index) }
        }
    }
}

/// Holds the web view and what floats over it, with the origin at the top left as in the page.
final class ArticleCanvas: NSView {
    let webView: ArticleWebView
    var onWindowChange: ((NSWindow?) -> Void)?

    init(webView: ArticleWebView) {
        self.webView = webView
        super.init(frame: .zero)
        webView.autoresizingMask = [.width, .height]
        addSubview(webView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    /// Focus that comes back from the selection actions belongs to the text.
    override func becomeFirstResponder() -> Bool {
        DispatchQueue.main.async { [weak self] in
            guard let self, window?.firstResponder === self else { return }
            window?.makeFirstResponder(webView)
        }
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChange?(window)
    }
}

struct ArticleCanvasView: NSViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme
    let view: ArticleCanvas
    func makeNSView(context: Context) -> ArticleCanvas {
        syncAppearance(of: view)
        return view
    }
    func updateNSView(_ view: ArticleCanvas, context: Context) {
        syncAppearance(of: view)
    }
    private func syncAppearance(of view: ArticleCanvas) {
        guard let wanted = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) else { return }
        if view.webView.appearance?.name != wanted.name {
            view.webView.appearance = wanted
            view.webView.syncSheetBackground()
        }
    }
}

/// What the page reports.
enum ArticleEvent {
    case scrolled(top: Int, bottom: Int, heading: Int, selection: [CGRect])
    case selectionChanged(isEmpty: Bool)
    case clicked(offset: Int)
    case note(id: String)
    case menu(offset: Int?, link: String?, selection: Range<Int>?)

    init?(_ body: Any) {
        guard let body = body as? [String: Any], let type = body["type"] as? String else { return nil }
        switch type {
        case "scroll":
            guard let top = body["top"] as? Int, let bottom = body["bottom"] as? Int, let heading = body["heading"] as? Int else { return nil }
            self = .scrolled(top: top, bottom: bottom, heading: heading, selection: Self.rects(body["rects"]))
        case "selection": self = .selectionChanged(isEmpty: body["isEmpty"] as? Bool ?? false)
        case "click":
            guard let offset = body["offset"] as? Int else { return nil }
            self = .clicked(offset: offset)
        case "note":
            guard let id = body["id"] as? String else { return nil }
            self = .note(id: id)
        case "menu":
            let offset = body["offset"] as? Int ?? -1, link = body["link"] as? String ?? ""
            let ends = body["selection"] as? [Int] ?? []
            self = .menu(offset: offset < 0 ? nil : offset, link: link.isEmpty ? nil : link, selection: ends.count == 2 && ends[0] < ends[1] ? ends[0]..<ends[1] : nil)
        default: return nil
        }
    }

    static func rects(_ value: Any?) -> [CGRect] {
        (value as? [[Double]] ?? []).filter { $0.count == 4 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
    }
}

/// Receives WebKit's callbacks without keeping the controller alive.
@MainActor
final class ArticleBridge: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    var onEvent: ((ArticleEvent) -> Void)?
    var onLink: ((URL) -> Void)?
    /// nil when the page loaded, and an error when it could not be.
    var onLoad: (((any Error)?) -> Void)?
    var onStop: (() -> Void)?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if let event = ArticleEvent(message.body) { onEvent?(event) }
    }

    /// Only the empty page itself is ever loaded.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.navigationType == .linkActivated {
            onLink?(url)
            return .cancel
        }
        return url.absoluteString == "about:blank" && action.targetFrame?.isMainFrame == true ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onLoad?(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { onLoad?(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { onLoad?(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { onStop?() }
}
