import AppKit
import Observation
import PDFKit
import ScholarCore

/// What a peek shows: entries when the bibliography is certain, otherwise a picture of the destination.
struct PeekContent {
    var title: String
    var entries: [ReferenceEntry] = []
    var image: CGImage?
    var page: Int
}

/// Drives one PDFView and keeps `ReaderSession` in step with it.
@MainActor @Observable
final class PDFReaderController {
    enum Phase: Equatable {
        case loading
        case locked(wrongPassword: Bool)
        case ready
        case failed(PDFOpenError)
    }

    private(set) var phase: Phase = .loading
    private(set) var layout: PageLayout
    private(set) var zoom: PageZoom { didSet { Self.sharedZoom = zoom } }
    private(set) var scale: CGFloat = 1
    /// Percent of the page hidden, 0 to 15.
    private(set) var crop: Double
    private(set) var isFullScreen = false
    /// Bumped to move keyboard focus to the page field.
    private(set) var pageFieldFocus = 0
    /// Bumped to move keyboard focus to the find field.
    private(set) var findFieldFocus = 0

    let find = FindModel()
    let idle = IdleVisibility()

    @ObservationIgnored let session: ReaderSession
    @ObservationIgnored let model: AppModel
    @ObservationIgnored let pdfView = ReaderPDFView()
    @ObservationIgnored private(set) var worker: PDFWorker?

    @ObservationIgnored private let preferences: ReaderPreferences
    @ObservationIgnored private var pendingPage: Int?
    @ObservationIgnored private var pendingPassage: SearchSnippet?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var windowObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var isApplyingScale = false
    /// PDFKit reports page changes of its own while a document or layout is being set.
    @ObservationIgnored private var isSettingUp = false
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var positionTask: Task<Void, Never>?
    @ObservationIgnored private var peekTask: Task<Void, Never>?
    @ObservationIgnored private var peekPopover: NSPopover?
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private var shownMatches: [TextMatch] = []
    @ObservationIgnored private var shownCurrent: TextMatch?

    /// Zoom carries over from one document to the next until the reader is left.
    static var sharedZoom: PageZoom = .fitWidth

    init(session: ReaderSession, model: AppModel, preferences: ReaderPreferences = .standard) {
        self.session = session
        self.model = model
        self.preferences = preferences
        layout = preferences.layout
        zoom = Self.sharedZoom
        crop = preferences.crop
        configureView()
        session.commands = self
    }

    private func configureView() {
        pdfView.autoScales = false
        pdfView.displaysPageBreaks = true
        pdfView.pageShadowsEnabled = true
        pdfView.backgroundColor = .desk
        pdfView.minScaleFactor = PageZoom.range.lowerBound
        pdfView.maxScaleFactor = PageZoom.range.upperBound
        pdfView.setAccessibilityLabel("Page")
        pdfView.onResize = { [weak self] in self?.applyZoom() }
        pdfView.onWindowChange = { [weak self] in self?.attach(to: $0) }
        pdfView.onLink = { [weak self] in self?.peek(link: $0, to: $1, on: $2) }
        pdfView.onClick = { [weak self] in self?.peekCitation(at: $0, on: $1) }
        pdfView.delegate = linkOpener
        find.onSelect = { [weak self] in self?.show($0) }
        find.onChange = { [weak self] in self?.refreshHighlights() }
        // So that the page can be scrolled from the keyboard again.
        find.onClose = { [weak self] in
            guard let self else { return }
            pdfView.window?.makeFirstResponder(pdfView)
        }
    }

    @ObservationIgnored private let linkOpener = LinkOpener()

    // MARK: Opening

    func open() async {
        phase = .loading
        do {
            let document = try await PDFOpening.open(session.fileURL)
            guard !isClosed else { return }
            if document.isLocked {
                locked = document
                phase = .locked(wrongPassword: false)
            } else {
                finishOpening(document, password: nil)
            }
        } catch {
            phase = .failed(error as? PDFOpenError ?? .unreadable)
        }
    }

    @ObservationIgnored private var locked: PDFDocument?

    func unlock(_ password: String) {
        guard let document = locked else { return }
        document.unlock(withPassword: password)
        guard !document.isLocked else { return phase = .locked(wrongPassword: true) }
        locked = nil
        guard document.pageCount > 0 else { return phase = .failed(.empty) }
        finishOpening(document, password: password)
        // The app's extractor had no password, so the rail has no text yet.
        let session = session
        Task {
            do { session.finishLoading(try await DocumentExtractor.extractPDF(at: session.fileURL, password: password)) }
            catch { session.failLoading(error) }
        }
    }

    private func finishOpening(_ document: PDFDocument, password: String?) {
        let worker = PDFWorker(url: session.fileURL, password: password)
        self.worker = worker
        let count = document.pageCount
        let start = min(max(1, pendingPage ?? session.currentPage), count)
        pendingPage = nil

        session.pageCount = count
        session.currentPage = start
        phase = .ready
        applyCrop(to: document)
        attachAnnotations()
        settle {
            applyLayout()
            pdfView.document = document
        }
        observe()

        session.renderCurrentPage = { [weak self] in
            guard let page = self?.session.currentPage else { return nil }
            return await worker.pngOfPage(page, side: 1600)
        }
        session.saveOpenWork = { [weak self] in
            self?.annotations?.commitNotes()
            self?.savePosition()
        }
        find.attach(worker: worker, pageCount: count)
        pointOut(pendingPassage)
        pendingPassage = nil
        session.thumbnail = { await worker.image(ofPage: $0, side: 240) }
    }

    private(set) var annotations: PDFAnnotationController?

    /// Runs before the view gets its document, because PDFKit asks for page overlays only then.
    private func attachAnnotations() {
        annotations = PDFAnnotationController(pdfView: pdfView, session: session, model: model)
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        if model.reader == nil { Self.sharedZoom = .fitWidth }
        find.close()
        idle.finish()
        selectionTask?.cancel()
        peekTask?.cancel()
        peekPopover?.close()
        // It may also have been opened at another page than the one it was left at.
        if positionTask != nil || phase == .ready && session.currentPage != model.readingPositions[session.document.id] ?? 1 { savePosition() }
        (observers + windowObservers).forEach(NotificationCenter.default.removeObserver)
        observers = []
        windowObservers = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        session.renderCurrentPage = nil
        session.saveOpenWork = nil
        session.thumbnail = nil
        if session.commands === self { session.commands = nil }
        session.selection = nil
        session.isFullScreen = false
        annotations?.invalidate()
        annotations = nil
        pdfView.document = nil
    }

    private func observe() {
        func on(_ name: Notification.Name, _ handle: @escaping @MainActor (PDFReaderController) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: pdfView, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { if let self { handle(self) } }
            })
        }
        on(.PDFViewPageChanged) { $0.pageChanged() }
        on(.PDFViewScaleChanged) { $0.scaleChanged() }
        on(.PDFViewSelectionChanged) { $0.selectionChanged() }
    }

    /// Changes how pages are laid out, then shows the current page again. Never writes the position.
    private func settle(_ change: () -> Void) {
        isSettingUp = true
        defer { isSettingUp = false }
        change()
        applyZoom()
        if let page = pdfView.document?.page(at: session.currentPage - 1) { pdfView.go(to: page) }
        refreshHighlights()
    }

    // MARK: Pages

    var pageCount: Int { session.pageCount }
    var spread: ClosedRange<Int> { layout.spread(containing: session.currentPage, of: pageCount) }
    var canGoBack: Bool { phase == .ready && layout.page(before: session.currentPage, of: pageCount) != nil }
    var canGoForward: Bool { phase == .ready && layout.page(after: session.currentPage, of: pageCount) != nil }

    func previousPage() {
        if canGoBack, let page = layout.page(before: session.currentPage, of: pageCount) { go(to: page) }
    }

    func nextPage() {
        if canGoForward, let page = layout.page(after: session.currentPage, of: pageCount) { go(to: page) }
    }

    /// Before the document is open the request is kept and becomes the opening page.
    func go(to page: Int) {
        guard phase == .ready else { return pendingPage = page }
        let page = min(max(1, page), pageCount)
        guard let target = pdfView.document?.page(at: page - 1) else { return }
        setCurrentPage(page)
        pdfView.go(to: target)
        showTop(of: target)
        refreshHighlights()
    }

    /// With pages taller than the window, PDFKit keeps the height of the page before and would show the new one's end.
    private func showTop(of page: PDFPage) {
        guard let scroll = pdfView.documentView?.enclosingScrollView else { return }
        pdfView.layoutDocumentView()
        let hidden = pdfView.convert(page.bounds(for: pdfView.displayBox), from: page).maxY - pdfView.bounds.maxY
        guard hidden > 0 else { return }
        let clip = scroll.contentView, up = hidden + PDFReaderController.pageGap * 2
        clip.scroll(to: clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: clip.isFlipped ? -up : up)).origin)
        scroll.reflectScrolledClipView(clip)
    }

    func go(to page: Int, showing passage: SearchSnippet?) {
        go(to: page)
        if phase == .ready { pointOut(passage) } else { pendingPassage = passage }
    }

    private func pointOut(_ passage: SearchSnippet?) {
        let number = session.currentPage
        guard let passage, let text = pdfView.document?.page(at: number - 1)?.string else { return }
        find.pointOut(PassageFinder.matches(of: passage, on: number, in: text))
    }

    /// Accepts what the page field shows, such as “3–4”.
    func go(toTyped text: String) {
        let digits = text.drop { !$0.isNumber }.prefix { $0.isNumber }
        if let page = Int(digits) { go(to: page) }
    }

    private func pageChanged() {
        guard phase == .ready, !isSettingUp, let document = pdfView.document, let page = pdfView.currentPage else { return }
        let index = document.index(for: page)
        guard index != NSNotFound else { return }
        // Either page of a spread can be PDFKit's current one. Keep ours while it is showing.
        if !spread.contains(index + 1) { setCurrentPage(layout.spread(containing: index + 1, of: pageCount).lowerBound) }
        refreshHighlights()
    }

    private func setCurrentPage(_ page: Int) {
        guard session.currentPage != page else { return }
        session.currentPage = page
        peekPopover?.close()
        peekTask?.cancel()
        // Pages can differ in size.
        if zoom == .fitWidth || zoom == .fitPage { applyZoom() }
        schedulePositionSave()
    }

    /// Writes at once, then at most twice a second while pages keep turning.
    private func schedulePositionSave() {
        guard positionTask == nil else { return }
        savePosition()
        positionTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled, let self else { return }
            positionTask = nil
            savePosition()
        }
    }

    private func savePosition() {
        // The document may have just been deleted; saving would bring its position back.
        guard model.documents.contains(where: { $0.id == session.document.id }) else { return }
        model.setReadingPosition(session.currentPage, for: session.document.id)
    }

    // MARK: Layout, zoom and crop

    func setLayout(_ layout: PageLayout) {
        guard layout != self.layout else { return }
        self.layout = layout
        preferences.layout = layout
        guard let document = pdfView.document else { return }
        applyCrop(to: document)
        settle { applyLayout() }
    }

    /// Half of the desk that shows around a page: PDFKit doubles it.
    private static let pageGap: CGFloat = 10

    private func applyLayout() {
        pdfView.displayMode = layout == .single ? .singlePage : .twoUp
        pdfView.displaysAsBook = layout == .book
        pdfView.displayBox = crop > 0 ? .trimBox : .cropBox
        // Cropped pages meet in the middle.
        let side: CGFloat = crop > 0 && layout != .single ? 0 : Self.pageGap
        pdfView.pageBreakMargins = NSEdgeInsets(top: Self.pageGap, left: side, bottom: Self.pageGap, right: side)
    }

    func setCrop(_ percent: Double) {
        let percent = min(max(percent.rounded(), 0), 15)
        guard percent != crop else { return }
        crop = percent
        preferences.crop = percent
        guard let document = pdfView.document else { return }
        applyCrop(to: document)
        settle {
            applyLayout()
            pdfView.layoutDocumentView()
        }
    }

    /// Cropping lives in the trim box, in memory only. The crop box stays as the file has it, because
    /// annotation positions are measured against it.
    private func applyCrop(to document: PDFDocument) {
        guard crop > 0 else { return }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let area = layout.visibleArea(of: index + 1, croppedBy: crop)
            page.setBounds(PageGeometry(page: page).pageRect(from: area), for: .trimBox)
        }
    }

    func zoomIn() { setZoom(.scale(PageZoom.larger(than: pdfView.scaleFactor))) }
    func zoomOut() { setZoom(.scale(PageZoom.smaller(than: pdfView.scaleFactor))) }

    func setZoom(_ zoom: PageZoom) {
        self.zoom = zoom
        applyZoom()
    }

    private func applyZoom() {
        guard phase == .ready, let target = targetScale() else { return }
        isApplyingScale = true
        defer { isApplyingScale = false }
        if abs(pdfView.scaleFactor - target) > 0.0001 { pdfView.scaleFactor = target }
        scale = pdfView.scaleFactor
    }

    private func targetScale() -> CGFloat? {
        if case let .scale(scale) = zoom { return PageZoom.clamp(scale) }
        guard let document = pdfView.document, pdfView.bounds.width > 1, pdfView.bounds.height > 1 else { return nil }
        let box = pdfView.displayBox
        let sizes = spread.compactMap { document.page(at: $0 - 1) }
            .map { PageGeometry(box: $0.bounds(for: box), rotation: $0.rotation).displaySize }
        let margins = pdfView.pageBreakMargins
        // A cover alone still gets the room of a spread, so turning past it does not change the zoom.
        let columns: CGFloat = layout == .single ? 1 : 2
        let content = sizes.count == 1 ? (sizes.first?.width ?? 0) * columns : sizes.map(\.width).reduce(0, +)
        // PDFKit doubles the margins, at the edges and between pages.
        let width = content + (margins.left + margins.right) * (columns + 1)
        let height = (sizes.map(\.height).max() ?? 0) + (margins.top + margins.bottom) * 2
        guard width > 0, height > 0 else { return nil }
        // Only scroll bars that are always visible take room away.
        let bar = NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        let byWidth = (pdfView.bounds.width - bar) / width
        return PageZoom.clamp(zoom == .fitWidth ? byWidth : min(byWidth, pdfView.bounds.height / height))
    }

    /// Pinching changes the scale behind our back.
    private func scaleChanged() {
        guard !isApplyingScale, phase == .ready else { return }
        scale = pdfView.scaleFactor
        zoom = .scale(scale)
    }

    // MARK: Selection

    private func selectionChanged() {
        selectionTask?.cancel()
        guard let selection = pdfView.currentSelection, !selection.pages.isEmpty else {
            if session.selection != nil { session.selection = nil }
            return
        }
        // Wait for the drag to end: reading a long selection on every mouse move would stutter.
        selectionTask = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(60))
                if Task.isCancelled { return }
            } while MouseButtons.pressed() & 1 != 0
            self?.publishSelection()
        }
    }

    func publishSelection() {
        let selection = pdfView.currentSelection.flatMap { Self.textSelection($0, in: pdfView.document) }
        if session.selection != selection { session.selection = selection }
    }

    /// A selection across pages belongs to the page it starts on; only that page's lines get rects.
    static func textSelection(_ selection: PDFSelection, in document: PDFDocument?) -> TextSelection? {
        guard let document, let text = selection.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let first = selection.pages.min(by: { document.index(for: $0) < document.index(for: $1) }),
              var result = TextSelection(selection, on: first, in: document) else { return nil }
        result.text = text
        return result
    }

    // MARK: Find

    func showFind() {
        _ = annotations?.dismiss()
        find.isPresented = true
        findFieldFocus += 1
        // Command-F again selects what is there, once the field has focus.
        Task { [weak self] in (self?.pdfView.window?.firstResponder as? NSTextView)?.selectAll(nil) }
    }

    private func show(_ match: TextMatch) {
        go(to: match.page)
        guard let page = pdfView.document?.page(at: match.page - 1), let selection = page.selection(for: match.range) else { return }
        let bounds = selection.bounds(for: page)
        // Leave some room around the match when zoomed in.
        if !pdfView.convert(pdfView.bounds, to: page).contains(bounds) { pdfView.go(to: bounds.insetBy(dx: -40, dy: -80), on: page) }
    }

    /// Only the pages showing: a common letter can match a hundred thousand times. Setting highlights is slow
    /// in PDFKit, and slower with each separate selection, so it is done only when they change and the
    /// matches share one.
    private func refreshHighlights() {
        let matches = Array(find.matches(on: spread)), current = find.current
        guard matches != shownMatches || current != shownCurrent else { return }
        shownMatches = matches
        shownCurrent = current
        guard let document = pdfView.document, !matches.isEmpty else { return pdfView.highlightedSelections = nil }
        func selection(_ matches: [TextMatch], _ color: NSColor) -> PDFSelection? {
            let parts = matches.compactMap { document.page(at: $0.page - 1)?.selection(for: $0.range) }
            guard !parts.isEmpty else { return nil }
            let joined = PDFSelection(document: document)
            joined.add(parts)
            joined.color = color
            return joined
        }
        pdfView.highlightedSelections = [
            selection(matches.filter { $0 != current }, .systemYellow.withAlphaComponent(0.4)),
            selection(matches.filter { $0 == current }, .systemOrange.withAlphaComponent(0.85)),
        ].compactMap { $0 }
    }

    // MARK: Peek

    /// Resolves a click on plain text such as [12].
    func peekCitation(at point: CGPoint, on page: PDFPage) {
        guard let document = pdfView.document, let (marker, numbers, bounds) = Self.citation(at: point, on: page) else { return }
        let number = document.index(for: page) + 1
        peekTask?.cancel()
        peekTask = Task { [weak self, worker] in
            guard let entries = await worker?.references(numbers), !Task.isCancelled else { return }
            // The label of an entry in the list itself, not a citation of it.
            if marker.startsLine, entries.contains(where: { $0.page == number }) { return }
            self?.present(Self.content(for: entries), at: bounds, on: page)
        }
    }

    static func citation(at point: CGPoint, on page: PDFPage) -> (CitationMarker, [Int], CGRect)? {
        guard let text = page.string else { return nil }
        func bounds(_ range: NSRange) -> CGRect? {
            page.selection(for: range)?.selectionsByLine().map { $0.bounds(for: page).insetBy(dx: -1, dy: -2) }.first { $0.contains(point) }
        }
        for marker in CitationMarker.all(in: text) {
            guard let whole = bounds(marker.range) else { continue }
            if let part = marker.parts.first(where: { bounds($0.range) != nil }) { return (marker, [part.number], whole) }
            return (marker, marker.numbers, whole)
        }
        return nil
    }

    private static func content(for entries: [ReferenceEntry]) -> PeekContent {
        PeekContent(title: entries.count == 1 ? "Reference \(entries[0].number)" : "References", entries: entries, page: entries.first?.page ?? 1)
    }

    /// A link inside the document. The bibliography entry is used only when the link points at its page.
    func peek(link: PDFAnnotation, to destination: PDFDestination, on page: PDFPage) {
        guard let document = pdfView.document, let target = destination.page else { return }
        let index = document.index(for: target)
        guard index != NSNotFound else { return }
        let number = index + 1
        let citation = Self.citation(at: CGPoint(x: link.bounds.midX, y: link.bounds.midY), on: page)
        let point = destination.point.specified
        let geometry = PageGeometry(page: target)
        let bounds = link.bounds
        peekTask?.cancel()
        peekTask = Task { [weak self, worker] in
            if let numbers = citation?.1, let entries = await worker?.references(numbers), entries.allSatisfy({ $0.page == number }) {
                if !Task.isCancelled { self?.present(Self.content(for: entries), at: bounds, on: page) }
                return
            }
            let image = await worker?.image(ofPage: number, side: 1800)
            guard !Task.isCancelled, let image else { return }
            let snippet = image.cropping(to: Self.snippet(around: point.map(geometry.percentPoint), in: CGSize(width: image.width, height: image.height)))
            self?.present(PeekContent(title: "Page \(number)", image: snippet, page: number), at: bounds, on: page)
        }
    }

    /// A full-width strip starting just above the destination.
    static func snippet(around percent: CGPoint?, in size: CGSize) -> CGRect {
        let height = min(size.height, size.width * 0.45)
        let top = (percent?.y ?? 0) / 100 * size.height - size.height * 0.015
        return CGRect(x: 0, y: min(max(0, top), size.height - height), width: size.width, height: height).integral
    }

    private(set) var lastPeek: PeekContent?

    private func present(_ content: PeekContent, at bounds: CGRect, on page: PDFPage) {
        lastPeek = content
        peekPopover?.close()
        guard pdfView.window != nil else { return }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = PeekViewController(content: content) { [weak self, weak popover] in
            popover?.close()
            self?.go(to: content.page)
        }
        popover.show(relativeTo: pdfView.convert(bounds, from: page), of: pdfView, preferredEdge: .maxY)
        peekPopover = popover
    }

    // MARK: Window and keys

    /// The page is not in the window while a message shows in its place, but keys and full screen still matter then.
    func attach(to window: NSWindow?) {
        guard let window, window !== self.window, !isClosed else { return }
        self.window = window
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil

        func on(_ name: Notification.Name, _ value: Bool) {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.fullScreenChanged(value) }
            })
        }
        on(NSWindow.willEnterFullScreenNotification, true)
        on(NSWindow.willExitFullScreenNotification, false)
        // Set after the view update that attached us.
        Task { [weak self, weak window] in
            if let window { self?.fullScreenChanged(window.styleMask.contains(.fullScreen)) }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
    }

    private func fullScreenChanged(_ value: Bool) {
        guard !isClosed, isFullScreen != value else { return }
        isFullScreen = value
        session.isFullScreen = value
        value ? idle.start() : idle.finish()
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil else { return false }
        guard let shortcut = ReaderShortcut.resolve(
            characters: event.shortcutCharacters, modifiers: event.modifierFlags,
            isTyping: ReaderShortcut.isTyping(in: window.firstResponder)) else { return false }
        return perform(shortcut)
    }

    /// Returns false when the key should go on to whoever else wants it.
    @discardableResult
    func perform(_ shortcut: ReaderShortcut) -> Bool {
        // A PDF that did not open must not hold the window in full screen.
        guard phase == .ready || shortcut == .toggleFullScreen || shortcut == .escape else { return false }
        switch shortcut {
        case .previousPage: previousPage()
        case .nextPage: nextPage()
        case .toggleFullScreen: toggleFullScreen()
        case .escape:
            if annotations?.dismiss() == true {}
            else if find.isPresented { find.close() }
            else if isFullScreen { toggleFullScreen() }
            else { return false }
        case .find: showFind()
        case .findNext, .findPrevious:
            guard !find.matches.isEmpty else { showFind(); break }
            shortcut == .findNext ? find.next() : find.previous()
        case .zoomIn: zoomIn()
        case .zoomOut: zoomOut()
        case .actualSize: setZoom(.scale(1))
        case .fitWidth: setZoom(.fitWidth)
        case .fitPage: setZoom(.fitPage)
        case let .layout(layout): setLayout(layout)
        case .goToPage:
            idle.pointerMoved()
            pageFieldFocus += 1
        }
        return true
    }
}

extension PDFReaderController: ReaderCommands {
    func can(_ shortcut: ReaderShortcut) -> Bool {
        guard phase == .ready else { return false }
        return switch shortcut {
        case .previousPage: canGoBack
        case .nextPage: canGoForward
        case .zoomIn: scale < PageZoom.range.upperBound
        case .zoomOut: scale > PageZoom.smallestStep
        case .findNext, .findPrevious: !find.matches.isEmpty
        default: true
        }
    }

    var shownLayout: PageLayout? { layout }
    var canAddNote: Bool { phase == .ready && annotations != nil }
    func addNote() { annotations?.addNoteInView() }
    func perform(_ action: SelectionAction) { annotations?.perform(action) }
    func showActions(input: SelectionInput?) { annotations?.showActions(input: input) }
}

/// Follows links out of the document. A PDF can name any scheme, so only web and mail links open.
@MainActor
final class LinkOpener: NSObject, @preconcurrency PDFViewDelegate {
    static func allows(_ url: URL) -> Bool { ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") }

    func pdfViewWillClick(onLink sender: PDFView, with url: URL) {
        if Self.allows(url) { NSWorkspace.shared.open(url) }
    }
}
