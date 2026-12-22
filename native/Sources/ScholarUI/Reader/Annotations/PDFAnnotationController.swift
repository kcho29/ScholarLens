import Observation
import PDFKit
import ScholarCore

/// Annotations for one PDF view: draws them, offers actions for the selection, and edits notes.
/// Nothing is written into the PDF.
///
/// Create it before giving the PDF view its document: PDFKit asks for page overlays only when a
/// document is set, so a document that is already there has to be set again. Keep a strong
/// reference, and call `invalidate()` when the reader closes.
@MainActor @Observable
public final class PDFAnnotationController {
    /// While true, the next click on a page places a note. Bind the toolbar button to this.
    public var isPlacingNote = false {
        didSet { if oldValue != isPlacingNote { placingNoteChanged() } }
    }

    @ObservationIgnored public let editor: AnnotationEditor

    @ObservationIgnored private weak var pdfView: PDFView?
    @ObservationIgnored private let session: ReaderSession
    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let bridge = PDFViewBridge()
    @ObservationIgnored private var actions: SelectionActionsPresenter?

    /// Overlays on screen, by zero-based page index.
    @ObservationIgnored private(set) var overlays: [Int: PageOverlayView] = [:]
    @ObservationIgnored private var pages: [Int: PageAnnotations] = [:]
    @ObservationIgnored private var shown: (annotations: [Annotation], activeID: String?) = ([], nil)

    /// The settled selection.
    @ObservationIgnored private var selection: CapturedSelection?
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private var isMenuOpen = false
    @ObservationIgnored private var escapeMonitor: Any?
    @ObservationIgnored var isMouseDown: @MainActor () -> Bool = { NSEvent.pressedMouseButtons != 0 }

    var actionsPresenter: SelectionActionsPresenter? { actions }

    public init(pdfView: PDFView, session: ReaderSession, model: AppModel) {
        self.pdfView = pdfView
        self.session = session
        self.model = model
        editor = AnnotationEditor(model: model, session: session) { [weak pdfView] in pdfView?.window?.undoManager }
        actions = SelectionActionsPresenter(host: pdfView) { [weak self] in self?.perform($0) }

        bridge.controller = self
        bridge.attach(to: pdfView)
        refresh()
        observe()

        if let document = pdfView.document {
            let position = pdfView.currentDestination, scale = pdfView.scaleFactor, autoScales = pdfView.autoScales
            pdfView.document = nil
            pdfView.document = document
            pdfView.scaleFactor = scale
            pdfView.autoScales = autoScales
            if let position { pdfView.go(to: position) }
        }
    }

    /// Saves an open note and lets go of the PDF view and the undo history.
    public func invalidate() {
        overlays.values.forEach { $0.commitEditing() }
        isPlacingNote = false
        settling?.cancel()
        actions?.remove()
        editor.invalidate()
        bridge.detach()
        overlays = [:]
        pdfView = nil
    }

    // MARK: Commands, for menus and toolbars

    public var hasSelection: Bool { selection != nil }

    /// Runs an action on the current selection.
    public func perform(_ action: SelectionAction) {
        // The selection may be newer than the last settled one when this comes from a shortcut.
        settleNow()
        guard let selection else { return }
        editor.perform(action, on: selection.first, continuation: selection.rest)
        if action != .copy { pdfView?.clearSelection() }
    }

    /// Opens the actions beside the selection, ready for typing when `input` is given.
    public func showActions(input: SelectionInput? = nil) {
        settleNow()
        guard selection != nil else { return }
        actions?.show(for: selectionRects(), input: input)
    }

    /// Adds a note in the middle of the visible part of the page. The keyboard route to a note.
    public func addNoteInView() {
        guard let pdfView else { return }
        let center = CGPoint(x: pdfView.bounds.midX, y: pdfView.bounds.midY)
        guard let page = pdfView.page(for: center, nearest: true) else { return }
        beginNote(on: page, at: AnnotationGeometry(page: page).percentPoint(from: pdfView.convert(center, to: page)))
    }

    // MARK: Drawing

    private func observe() {
        withObservationTracking {
            _ = model.annotations[session.document.id]
            _ = session.activeAnnotationID
        } onChange: { [weak self] in
            // Fires before the change lands, so read the new values on the next turn.
            Task { @MainActor in
                self?.refresh()
                self?.observe()
            }
        }
    }

    func refresh() {
        let annotations = model.annotations(for: session.document.id), activeID = session.activeAnnotationID
        guard annotations != shown.annotations || activeID != shown.activeID else { return }
        if annotations != shown.annotations { pages = PageAnnotations.index(annotations) }
        shown = (annotations, activeID)
        for (index, overlay) in overlays { overlay.show(pages[index + 1] ?? .init(), activeID: activeID) }
    }

    fileprivate func overlay(for page: PDFPage) -> NSView? {
        guard let pdfView, let index = pdfView.document?.index(for: page), index != NSNotFound else { return nil }
        let overlay = PageOverlayView(page: page, displayBox: pdfView.displayBox, zoom: pdfView.scaleFactor, noteActions: noteActions(pageIndex: index))
        overlay.isPlacingNote = isPlacingNote
        overlay.placeNote = { [weak self, weak page] in if let page { self?.beginNote(on: page, at: $0) } }
        overlay.contextMenu = { [weak self] in self?.contextMenu(for: $0) }
        overlay.activate = { [weak self] in self?.activate($0) }
        overlay.show(pages[index + 1] ?? .init(), activeID: shown.activeID)
        overlays[index]?.commitEditing()
        overlays[index] = overlay
        return overlay
    }

    fileprivate func endDisplaying(_ view: NSView) {
        guard let overlay = view as? PageOverlayView else { return }
        overlay.commitEditing()
        // PDFKit may already have asked for this page's next overlay.
        if let index = overlays.first(where: { $0.value === overlay })?.key { overlays[index] = nil }
    }

    fileprivate func scaleChanged() {
        guard let pdfView else { return }
        for overlay in overlays.values { overlay.setZoom(pdfView.scaleFactor) }
        followSelection()
    }

    fileprivate func documentChanged() {
        overlays.values.forEach { $0.commitEditing() }
        overlays = [:]
        clearSelection()
    }

    // MARK: Selection

    fileprivate func selectionChanged() {
        settling?.cancel()
        guard let current = pdfView?.currentSelection, current.string?.isEmpty == false else { return clearSelection() }
        actions?.hide()
        // Wait for the drag, the double click or the run of shift-arrows to finish.
        settling = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let self else { return }
                if !isMouseDown(), !isMenuOpen { break }
            } while true
            self?.selectionSettled()
        }
    }

    private func selectionSettled() {
        settleNow()
        // Stepping through search results also changes the selection, but focus stays in the search field.
        guard selection != nil, let pdfView, let responder = pdfView.window?.firstResponder as? NSView, responder.isDescendant(of: pdfView) else { return }
        actions?.show(for: selectionRects())
    }

    private func settleNow() {
        settling?.cancel()
        guard let pdfView, let captured = pdfView.currentSelection.flatMap({ CapturedSelection($0, in: pdfView.document) }) else { return clearSelection() }
        selection = captured
        if session.selection != captured.first { session.selection = captured.first }
    }

    private func clearSelection() {
        settling?.cancel()
        selection = nil
        if session.selection != nil { session.selection = nil }
        actions?.hide()
    }

    fileprivate func followSelection() {
        guard actions?.isVisible == true else { return }
        actions?.move(to: selectionRects())
    }

    /// The selected lines in the PDF view's coordinates.
    private func selectionRects() -> [CGRect] {
        guard let pdfView, let selection, let document = pdfView.document else { return [] }
        let onScreen = Set(overlays.keys)
        return ([PageRects(page: selection.first.page, rects: selection.first.rects)] + selection.rest)
            .filter { onScreen.contains($0.page - 1) }
            .flatMap { part -> [CGRect] in
                guard let page = document.page(at: part.page - 1) else { return [] }
                let geometry = AnnotationGeometry(page: page)
                return part.rects.map { pdfView.convert(geometry.pageRect(from: $0), from: page) }
            }
    }

    // MARK: Clicks

    fileprivate func shouldHandleClick(_ event: NSEvent) -> Bool {
        guard !isPlacingNote, let pdfView, let superview = pdfView.superview,
              let hit = pdfView.hitTest(superview.convert(event.locationInWindow, from: nil))
        else { return false }
        if let bar = actions?.barView, hit.isDescendant(of: bar) { return false }
        return !overlays.values.contains { hit.isDescendant(of: $0) }
    }

    fileprivate func click(at point: CGPoint) {
        guard let pdfView, !pdfView.areaOfInterest(for: point).contains(.linkArea) else { return }
        let ids = marks(at: point)
        guard let first = ids.first else { return }
        // Clicking again steps through highlights that lie on top of each other.
        let next = session.activeAnnotationID.flatMap { ids.firstIndex(of: $0) }.map { ids[($0 + 1) % ids.count] }
        activate(next ?? first)
    }

    private func marks(at point: CGPoint) -> [String] {
        guard let pdfView, let page = pdfView.page(for: point, nearest: false),
              let index = pdfView.document?.index(for: page), let overlay = overlays[index]
        else { return [] }
        return overlay.markIDs(at: AnnotationGeometry(page: page).percentPoint(from: pdfView.convert(point, to: page)))
    }

    private func activate(_ id: String) {
        session.activeAnnotationID = id
        session.railTab = .marginalia
    }

    /// The PDF view's own menu with items for what was clicked in front.
    private func contextMenu(for event: NSEvent) -> NSMenu? {
        guard let pdfView else { return nil }
        let point = pdfView.convert(event.locationInWindow, from: nil)
        // Built first: right-clicking a word selects it.
        let menu = pdfView.menu(for: event) ?? NSMenu()
        var items: [NSMenuItem] = []
        if pdfView.currentSelection?.string?.isEmpty == false {
            items += SelectionActionsMenu.items { [weak self] in
                self?.perform($0)
            } requestInput: { [weak self] input in
                self?.showActions(input: input)
            } + [.separator()]
        }
        if let id = marks(at: point).first, let annotation = editor.annotation(id) {
            items.append(ClosureMenuItem("Show in Notes") { [weak self] in self?.activate(id) })
            if !annotation.kind.isAssistant {
                let color = NSMenuItem(title: "Highlight Color", action: nil, keyEquivalent: "")
                color.submenu = SelectionActionsMenu.colorMenu(selected: annotation.color) { [weak self] in self?.editor.setColor($0, of: id) }
                items.append(color)
            }
            items += [ClosureMenuItem("Delete Annotation") { [weak self] in self?.editor.delete(id) }, .separator()]
        }
        if let page = pdfView.page(for: point, nearest: false) {
            let percent = AnnotationGeometry(page: page).percentPoint(from: pdfView.convert(point, to: page))
            items += [ClosureMenuItem("Add Note Here") { [weak self] in self?.beginNote(on: page, at: percent) }, .separator()]
        }
        for (index, item) in items.enumerated() { menu.insertItem(item, at: index) }
        actions?.hide()
        isMenuOpen = true
        return menu
    }

    fileprivate func menuClosed() { isMenuOpen = false }

    // MARK: Notes

    private func placingNoteChanged() {
        for overlay in overlays.values { overlay.isPlacingNote = isPlacingNote }
        if isPlacingNote {
            actions?.hide()
            escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard event.keyCode == 53 else { return event }
                return MainActor.assumeIsolated {
                    guard let self, event.window === self.pdfView?.window else { return false }
                    self.isPlacingNote = false
                    return true
                } ? nil : event
            }
        } else if let escapeMonitor {
            NSEvent.removeMonitor(escapeMonitor)
            self.escapeMonitor = nil
        }
    }

    private func beginNote(on page: PDFPage, at percent: CGPoint) {
        isPlacingNote = false
        guard let index = pdfView?.document?.index(for: page), let overlay = overlays[index] else { return }
        let origin = CGPoint(x: max(0, min(percent.x, 100)), y: max(0, min(percent.y, 100)))
        overlay.beginDraft(id: Annotation(kind: .textBox, page: index + 1).id, at: origin)
    }

    private func noteActions(pageIndex: Int) -> NoteView.Actions {
        .init(
            save: { [weak self] id, text in
                guard let self else { return }
                if editor.annotation(id) != nil { return editor.setNote(text, of: id) }
                guard let note = overlays[pageIndex]?.notes[id], note.isDraft else { return }
                note.markSaved()
                editor.add(Annotation(id: id, kind: .textBox, page: pageIndex + 1, frame: Self.frame(note.origin), note: text), actionName: "Add Note")
            },
            move: { [weak self] id, origin in self?.editor.setFrame(Self.frame(origin), of: id) },
            delete: { [weak self] in self?.editor.delete($0) },
            discard: { [weak self] in self?.overlays[pageIndex]?.discardDraft($0) }
        )
    }

    /// Only the corner is stored. The size follows the text.
    private static func frame(_ origin: CGPoint) -> PercentRect { PercentRect(x: origin.x, y: origin.y, width: 0, height: 0) }
}

/// The part of a selection each page holds, measured once it settles.
struct CapturedSelection {
    let first: TextSelection
    let rest: [PageRects]

    @MainActor
    init?(_ selection: PDFSelection, in document: PDFDocument?) {
        let text = (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let document else { return nil }
        var rects: [Int: [PercentRect]] = [:]
        var geometries: [Int: AnnotationGeometry] = [:]
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let bounds = line.bounds(for: page), index = document.index(for: page)
                guard index != NSNotFound, bounds.width > 0, bounds.height > 0 else { continue }
                let geometry = geometries[index] ?? AnnotationGeometry(page: page)
                geometries[index] = geometry
                rects[index, default: []].append(geometry.percentRect(from: bounds))
            }
        }
        let parts = rects.sorted { $0.key < $1.key }.map { PageRects(page: $0.key + 1, rects: PageAnnotations.mergedLines($0.value)) }
        if let start = parts.first {
            first = TextSelection(text: text, page: start.page, rects: start.rects)
        } else if let page = selection.pages.first, document.index(for: page) != NSNotFound {
            first = TextSelection(text: text, page: document.index(for: page) + 1)
        } else {
            return nil
        }
        rest = Array(parts.dropFirst())
    }
}

/// Receives PDFKit's Objective-C callbacks for the controller.
@MainActor
private final class PDFViewBridge: NSObject, @preconcurrency PDFPageOverlayViewProvider, NSGestureRecognizerDelegate {
    weak var controller: PDFAnnotationController?
    private weak var pdfView: PDFView?
    private var click: NSClickGestureRecognizer?

    func attach(to pdfView: PDFView) {
        self.pdfView = pdfView
        pdfView.pageOverlayViewProvider = self
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked))
        click.delaysPrimaryMouseButtonEvents = false
        click.delegate = self
        pdfView.addGestureRecognizer(click)
        self.click = click

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(selectionChanged), name: .PDFViewSelectionChanged, object: pdfView)
        center.addObserver(self, selector: #selector(scaleChanged), name: .PDFViewScaleChanged, object: pdfView)
        center.addObserver(self, selector: #selector(documentChanged), name: .PDFViewDocumentChanged, object: pdfView)
        center.addObserver(self, selector: #selector(viewChanged), name: NSView.frameDidChangeNotification, object: pdfView)
        center.addObserver(self, selector: #selector(menuClosed), name: NSMenu.didEndTrackingNotification, object: nil)
        observeScrolling()
    }

    func detach() {
        NotificationCenter.default.removeObserver(self)
        if let click { pdfView?.removeGestureRecognizer(click) }
        if pdfView?.pageOverlayViewProvider === self { pdfView?.pageOverlayViewProvider = nil }
    }

    /// PDFKit rebuilds its scroll view when the display mode changes, so look it up each time.
    private func observeScrolling() {
        guard let clip = pdfView?.documentView?.enclosingScrollView?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(viewChanged), name: NSView.boundsDidChangeNotification, object: clip)
    }

    @objc private func selectionChanged() { controller?.selectionChanged() }
    @objc private func scaleChanged() { controller?.scaleChanged() }
    @objc private func documentChanged() { controller?.documentChanged() }
    @objc private func viewChanged() { controller?.followSelection() }
    @objc private func menuClosed() { controller?.menuClosed() }
    @objc private func clicked(_ recognizer: NSClickGestureRecognizer) { controller?.click(at: recognizer.location(in: pdfView)) }

    func gestureRecognizer(_ recognizer: NSGestureRecognizer, shouldAttemptToRecognizeWith event: NSEvent) -> Bool {
        controller?.shouldHandleClick(event) ?? false
    }

    func pdfView(_ view: PDFView, overlayViewFor page: PDFPage) -> NSView? {
        observeScrolling()
        return controller?.overlay(for: page)
    }

    func pdfView(_ pdfView: PDFView, willEndDisplayingOverlayView overlayView: NSView, for page: PDFPage) {
        controller?.endDisplaying(overlayView)
    }
}
