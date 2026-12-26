import AppKit
import PDFKit
import SwiftUI

/// PDFView with two changes: links inside the document are offered to `onLink` instead of being followed,
/// and plain clicks are reported.
final class ReaderPDFView: PDFView {
    var onLink: ((PDFAnnotation, PDFDestination, PDFPage) -> Void)?
    var onClick: ((CGPoint, PDFPage) -> Void)?
    var onResize: (() -> Void)?
    var onWindowChange: ((NSWindow?) -> Void)?
    /// Pages turned dark or light, by the reader's choice or with the app.
    var onPaperChange: ((Bool) -> Void)?
    private var shownDark: Bool?

    private enum Press { case link(PDFAnnotation, PDFDestination, PDFPage), text }
    private var press: (kind: Press, start: CGPoint)?
    private var appIsDark: Bool?
    var paperAppearance: PaperAppearance = .matchApp {
        didSet {
            if oldValue != paperAppearance { syncAppearance() }
        }
    }

    var isDarkPaper: Bool {
        paperAppearance.isDark(appIsDark: appIsDark ?? LookMode(effectiveAppearance).isDark)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { onResize?() }
    }

    override func layout() {
        super.layout()
        syncPageLayers()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncAppearance()
        onWindowChange?(window)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncAppearance()
    }

    func syncAppearance(isDark overrideAppDark: Bool? = nil) {
        if let overrideAppDark { appIsDark = overrideAppDark }
        let isDark = isDarkPaper
        DarkPaper.apply(to: self, isDark: isDark)
        guard shownDark != isDark else { return }
        shownDark = isDark
        onPaperChange?(isDark)
    }

    func syncPageLayers() {
        DarkPaper.apply(to: self, isDark: isDarkPaper)
    }

    override func mouseDown(with event: NSEvent) {
        press = nil
        let isPlain = event.clickCount == 1 && event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty
        guard isPlain else { return super.mouseDown(with: event) }
        window?.makeFirstResponder(self)
        if let (annotation, destination, page) = internalLink(at: convert(event.locationInWindow, from: nil)) {
            press = (.link(annotation, destination, page), event.locationInWindow)
            return
        }
        super.mouseDown(with: event)
        press = (.text, event.locationInWindow)
        // PDFView usually tracks the drag itself and swallows the mouse-up.
        if let last = NSApp?.currentEvent, last.type == .leftMouseUp, last.window === window { finishPress(at: last.locationInWindow) }
    }

    override func mouseDragged(with event: NSEvent) {
        if case .link = press?.kind { return }
        super.mouseDragged(with: event)
    }

    override func mouseUp(with event: NSEvent) {
        if case .link = press?.kind {} else { super.mouseUp(with: event) }
        finishPress(at: event.locationInWindow)
    }

    private func finishPress(at location: CGPoint) {
        guard let (kind, start) = press else { return }
        press = nil
        guard hypot(location.x - start.x, location.y - start.y) < 4 else { return }
        switch kind {
        case let .link(annotation, destination, page):
            onLink?(annotation, destination, page)
        case .text:
            guard currentSelection?.string?.isEmpty ?? true else { return }
            let point = convert(location, from: nil)
            if let page = page(for: point, nearest: false) { onClick?(convert(point, to: page), page) }
        }
    }

    /// Looks past other annotations, since a highlight may cover the link.
    private func internalLink(at point: CGPoint) -> (PDFAnnotation, PDFDestination, PDFPage)? {
        guard let page = page(for: point, nearest: false) else { return nil }
        let location = convert(point, to: page)
        for annotation in page.annotations.reversed() where annotation.type == "Link" && annotation.bounds.contains(location) {
            let destination = (annotation.action as? PDFActionGoTo)?.destination ?? annotation.destination
            if let destination, destination.page != nil { return (annotation, destination, page) }
        }
        return nil
    }

    /// PDFKit adds its own view modes here, which would disagree with the toolbar.
    override func menu(for event: NSEvent) -> NSMenu? {
        guard let menu = super.menu(for: event) else { return nil }
        for item in menu.items where item.action.map(Self.isViewModeAction) == true { menu.removeItem(item) }
        while menu.items.last?.isSeparatorItem == true { menu.items.removeLast() }
        while menu.items.first?.isSeparatorItem == true { menu.items.removeFirst() }
        return menu
    }

    private static func isViewModeAction(_ action: Selector) -> Bool {
        let name = NSStringFromSelector(action).lowercased()
        return ["zoom", "autosize", "singlepage", "doublepage", "nextpage", "previouspage", "actualsize"].contains { name.contains($0) }
    }
}

struct PDFCanvas: NSViewRepresentable {
    let view: ReaderPDFView
    @Environment(\.colorScheme) private var colorScheme
    func makeNSView(context: Context) -> ReaderPDFView {
        view.syncAppearance(isDark: colorScheme == .dark)
        return view
    }
    func updateNSView(_ view: ReaderPDFView, context: Context) {
        view.syncAppearance(isDark: colorScheme == .dark)
    }
}
