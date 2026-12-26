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

    struct ProcessingProgress: Equatable {
        var title: String
        var done: Int
        var total: Int

        var label: String {
            total > 0 ? "\(title) — page \(min(done + 1, total)) of \(total)" : title
        }
    }

    private(set) var phase: Phase = .loading
    private(set) var layout: PageLayout
    private(set) var paperAppearance: PaperAppearance
    private(set) var zoom: PageZoom { didSet { Self.sharedZoom = zoom } }
    private(set) var scale: CGFloat = 1
    /// Percent of the page hidden, 0 to 15.
    private(set) var crop: Double
    /// Between the two pages of a spread; see `PageDistance`.
    private(set) var distance: Double
    private(set) var isFullScreen = false
    /// Active OCR or dark-mode PDF export progress.
    private(set) var processing: ProcessingProgress?
    private(set) var processingError: String?
    var dismissedOCRBanner = false
    /// Bumped to move keyboard focus to the page field.
    private(set) var pageFieldFocus = 0
    /// Bumped to move keyboard focus to the find field.
    private(set) var findFieldFocus = 0
    /// One place to return to after following a reference, a note, a heading, or a string of search results.
    /// Keep the anchor in page coordinates so a change of zoom or panel width does not change the passage.
    private struct ReadingPlace {
        let page: Int
        let center: CGPoint?
        let section: Int?
    }
    private var origin: ReadingPlace?
    var returnPage: Int? { origin?.page }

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
    /// What is at the top of the view: a point on a page, or the top of that page when there is none. PDFKit scales around
    /// the middle, so this is put back after anything that changes the layout.
    @ObservationIgnored private var top: (page: Int, point: CGPoint?)?
    /// The page that fit width and fit page go by. Scrolling into a page of another size must not change the zoom.
    @ObservationIgnored private var fittedPage = 1
    /// The view's size when it was last laid out. In between, PDFKit moves the pages by itself.
    @ObservationIgnored private var laidOutSize = CGSize.zero
    @ObservationIgnored private var selectionTask: Task<Void, Never>?
    @ObservationIgnored private var headingTask: Task<Void, Never>?
    @ObservationIgnored private var positionTask: Task<Void, Never>?
    @ObservationIgnored private var processingTask: Task<Void, Never>?
    @ObservationIgnored private var processingID = 0
    @ObservationIgnored private var unlockedPassword: String?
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
        paperAppearance = preferences.paperAppearance
        zoom = Self.sharedZoom
        crop = preferences.crop
        distance = preferences.distance(for: session.document.id)
        configureView()
        session.commands = self
    }

    private func configureView() {
        pdfView.autoScales = false
        pdfView.displaysPageBreaks = true
        pdfView.pageShadowsEnabled = true
        pdfView.backgroundColor = .desk
        pdfView.paperAppearance = paperAppearance
        pdfView.minScaleFactor = PageZoom.range.lowerBound
        pdfView.maxScaleFactor = PageZoom.range.upperBound
        pdfView.setAccessibilityLabel("Page")
        pdfView.onResize = { [weak self] in self?.resized() }
        pdfView.onWindowChange = { [weak self] in self?.attach(to: $0) }
        pdfView.onLink = { [weak self] in self?.peek(link: $0, to: $1, on: $2) }
        pdfView.onPaperChange = { [weak self] in
            guard let self else { return }
            session.isDarkPaper = $0
            annotations?.pagesChanged()
        }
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
        unlockedPassword = password
        let worker = PDFWorker(url: session.fileURL, password: password)
        self.worker = worker
        let count = document.pageCount
        let start = min(max(1, pendingPage ?? session.currentPage), count)
        pendingPage = nil

        session.pageCount = count
        session.currentPage = start
        session.isDarkPaper = pdfView.isDarkPaper
        fittedPage = start
        top = (start, nil)
        phase = .ready
        applyCrop(to: document)
        attachAnnotations()
        settle {
            applyLayout()
            pdfView.document = document
            pdfView.syncAppearance()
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
        session.thumbnail = { [weak self] page in
            let isDark = self?.pdfView.isDarkPaper ?? LookMode(NSApp.effectiveAppearance).isDark
            return await worker.image(ofPage: page, side: 240, isDark: isDark)
        }
    }

    private(set) var annotations: PDFAnnotationController?

    /// Runs before the view gets its document, because PDFKit asks for page overlays only then.
    private func attachAnnotations() {
        annotations = PDFAnnotationController(pdfView: pdfView, session: session, model: model)
        annotations?.scrollToPassage = { [weak self] in self?.show(passage: $0, on: $1) }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        origin = nil
        if model.reader == nil { Self.sharedZoom = .fitWidth }
        find.close()
        idle.finish()
        selectionTask?.cancel()
        headingTask?.cancel()
        processingTask?.cancel()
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
        DarkPaper.apply(to: pdfView, isDark: false)
        pdfView.document = nil
    }

    private func observe() {
        func on(_ name: Notification.Name, _ handle: @escaping @MainActor (PDFReaderController) -> Void) {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: pdfView, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { if let self { handle(self) } }
            })
        }
        on(.PDFViewPageChanged) {
            $0.pdfView.syncPageLayers()
            $0.scrolled()
        }
        on(.PDFViewVisiblePagesChanged) {
            $0.pdfView.syncPageLayers()
            $0.refreshHighlights()
        }
        on(.PDFViewScaleChanged) { $0.scaleChanged() }
        on(.PDFViewSelectionChanged) { $0.selectionChanged() }
        if let clip = pdfView.documentView?.enclosingScrollView?.contentView {
            clip.postsBoundsChangedNotifications = true
            observers.append(NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scrolled()
                    self?.scheduleHeadingUpdate()
                }
            })
        }
    }

    /// Wait for scrolling to settle. PDFKit can issue many changes for one step of a trackpad or a zoom.
    private func scheduleHeadingUpdate(isSettled: Bool = false) {
        guard !isClosed, isSettled || !isSettingUp, !session.sections.isEmpty else { return }
        headingTask?.cancel()
        headingTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            self?.updateHeading()
        }
    }

    func updateHeading() {
        guard phase == .ready, !isClosed, let page = pdfView.document?.page(at: session.currentPage - 1),
              !session.sections.isEmpty else { return }
        let visible = PageGeometry(page: page).percentRect(from: pdfView.convert(pdfView.bounds, to: page))
        let top = max(0, visible.y), bottom = min(100, visible.y + visible.height)
        guard top < bottom else { return }
        // At the bottom of a tall page the final heading cannot be scrolled all the way to the top.
        let focus = bottom > 99 && top > 1 ? bottom : top + (bottom - top) / 3
        let index = session.sections.heading(at: session.currentPage, offset: focus)
        if index != session.visibleSection { session.visibleSection = index }
    }

    /// Changes how pages are laid out, then shows the same passage again. Never writes the position.
    private func settle(_ change: () -> Void) {
        isSettingUp = true
        defer { isSettingUp = false }
        let kept = top
        change()
        applyZoom()
        if let kept { show(top: kept) }
        refreshHighlights()
    }

    private func resized() {
        guard phase == .ready else { return }
        settle {}
    }

    // MARK: Scrolling

    private var topEdge: CGPoint { CGPoint(x: pdfView.bounds.midX, y: pdfView.isFlipped ? pdfView.bounds.minY : pdfView.bounds.maxY) }
    private var clip: NSClipView? { pdfView.documentView?.enclosingScrollView?.contentView }

    /// PDFKit reports a page only once scrolling stops, and then the one in the middle of the view. Reading goes from the top,
    /// so the page is worked out here, while the pages move.
    private func scrolled() {
        guard phase == .ready, !isClosed, !isSettingUp, !isApplyingScale, let document = pdfView.document, let clip,
              pdfView.bounds.size == laidOutSize, pdfView.bounds.height > 1 else { return }
        // What was asked for decides the page until the reader moves away from it.
        if let top, let page = document.page(at: top.page - 1),
           let place = top.point.flatMap({ clipOrigin(placing: $0, of: page) }) ?? clipOrigin(showingTopOf: page),
           abs(place.y - clip.bounds.minY) < 2 { return }
        guard let page = readingPage(in: document, clip) else { return }
        let index = document.index(for: page)
        guard index != NSNotFound else { return }
        top = (index + 1, pdfView.convert(topEdge, to: page))
        // Either page of a spread counts. Keep ours while it is showing.
        if !spread.contains(index + 1) { setCurrentPage(layout.spread(containing: index + 1, of: pageCount).lowerBound) }
        refreshHighlights()
    }

    /// The page a third of the way down, or higher up when pages are small. At the very end it is the last one, which may never
    /// get that far.
    private func readingPage(in document: PDFDocument, _ clip: NSClipView) -> PDFPage? {
        guard let all = clip.documentView?.frame else { return nil }
        let isAtEnd = clip.isFlipped ? clip.bounds.maxY >= all.maxY - 1 : clip.bounds.minY <= all.minY + 1
        let isAtStart = clip.isFlipped ? clip.bounds.minY <= all.minY + 1 : clip.bounds.maxY >= all.maxY - 1
        if isAtEnd, !isAtStart { return document.page(at: document.pageCount - 1) }
        let pageHeight = document.page(at: session.currentPage - 1).map { pdfView.convert($0.bounds(for: pdfView.displayBox), from: $0).height } ?? .infinity
        let down = min(pdfView.bounds.height / 3, pageHeight / 2)
        let y = pdfView.isFlipped ? pdfView.bounds.minY + down : pdfView.bounds.maxY - down
        return pdfView.page(for: CGPoint(x: pdfView.bounds.midX, y: y), nearest: true)
    }

    /// Where the clip view has to be to show a page from its top, with the desk above it. PDFKit's own choice too, so that it
    /// has nothing to correct a moment later.
    private func clipOrigin(showingTopOf page: PDFPage) -> CGPoint? {
        let geometry = PageGeometry(box: page.bounds(for: pdfView.displayBox), rotation: page.rotation)
        let gap = PDFReaderController.pageGap * 2 / max(1, geometry.displaySize.height) * 100
        return clipOrigin(placing: geometry.pagePoint(fromPercent: CGPoint(x: 50, y: -gap)), of: page)
    }

    /// Where the clip view has to be for a point of a page to lie at the top of it.
    private func clipOrigin(placing point: CGPoint, of page: PDFPage) -> CGPoint? {
        guard let clip else { return nil }
        let place = clip.convert(pdfView.convert(point, from: page), from: pdfView)
        // Sideways only where there is more than fits.
        let isWide = (clip.documentView?.frame.width ?? 0) > clip.bounds.width + 1
        let x = isWide ? place.x - clip.bounds.width / 2 : clip.bounds.minX
        let y = clip.isFlipped ? place.y : place.y - clip.bounds.height
        return clip.constrainBoundsRect(CGRect(origin: CGPoint(x: x, y: y), size: clip.bounds.size)).origin
    }

    private func show(top place: (page: Int, point: CGPoint?)) {
        top = place
        guard let page = pdfView.document?.page(at: place.page - 1), pdfView.bounds.height > 1 else { return }
        pdfView.go(to: page)
        pdfView.layoutDocumentView()
        guard let target = place.point.flatMap({ clipOrigin(placing: $0, of: page) }) ?? clipOrigin(showingTopOf: page), let clip else { return }
        clip.scroll(to: target)
        clip.enclosingScrollView?.reflectScrolledClipView(clip)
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

    /// Explicit jumps save a place. Ordinary page turns, opening a document and resizes never start a detour.
    func jump(to page: Int) {
        guard phase == .ready else { return go(to: page) }
        let target = min(max(1, page), pageCount)
        // Back to its top, if that has been scrolled away.
        guard target != session.currentPage else { return go(to: target) }
        if target == origin?.page { return returnToReading() }
        rememberPlace()
        go(to: target)
    }

    private func rememberPlace() {
        if origin == nil, pageCount > 1 || isFullScreen { origin = readingPlace }
    }

    private var readingPlace: ReadingPlace {
        ReadingPlace(page: session.currentPage, center: visibleCenter, section: session.currentSection)
    }

    private var visibleCenter: CGPoint? {
        guard let page = pdfView.document?.page(at: session.currentPage - 1),
              let clip = pdfView.documentView?.enclosingScrollView?.contentView else { return nil }
        let center = CGPoint(x: clip.bounds.midX, y: clip.bounds.midY)
        return pdfView.convert(pdfView.convert(center, from: clip), to: page)
    }

    func keepReadingHere() { origin = nil }

    func returnToReading() {
        guard let place = origin, phase == .ready else { return }
        origin = nil
        go(to: place.page)
        guard let point = place.center, let page = pdfView.document?.page(at: place.page - 1),
              let scroll = pdfView.documentView?.enclosingScrollView else { return }
        pdfView.layoutDocumentView()
        let clip = scroll.contentView
        let center = clip.convert(pdfView.convert(point, from: page), from: pdfView)
        let viewport = clip.bounds.offsetBy(dx: center.x - clip.bounds.midX, dy: center.y - clip.bounds.midY)
        clip.scroll(to: clip.constrainBoundsRect(viewport).origin)
        scroll.reflectScrolledClipView(clip)
        headingTask?.cancel()
        session.visibleSection = place.section
    }

    /// Outline destinations can distinguish two headings on the very same page. Keep the zoom the reader chose.
    private func goToHeading(_ index: Int) {
        guard session.sections.indices.contains(index) else { return }
        let section = session.sections[index]
        guard phase == .ready, let page = pdfView.document?.page(at: section.startPage - 1) else {
            go(to: section.startPage)
            return
        }
        let place = readingPlace
        if section.startPage != session.currentPage { jump(to: section.startPage) }
        if let offset = section.startOffset, let scroll = pdfView.documentView?.enclosingScrollView {
            pdfView.layoutDocumentView()
            let clip = scroll.contentView
            let point = PageGeometry(page: page).pagePoint(fromPercent: CGPoint(x: 50, y: offset))
            let anchor = clip.convert(pdfView.convert(point, from: page), from: pdfView)
            let inset = min(40, clip.bounds.height * 0.15)
            let line = clip.isFlipped ? clip.bounds.minY + inset : clip.bounds.maxY - inset
            let viewport = clip.constrainBoundsRect(clip.bounds.offsetBy(dx: 0, dy: anchor.y - line))
            if abs(viewport.minY - clip.bounds.minY) > 1 {
                if origin == nil, place.page == section.startPage { origin = place }
                // Low on a page, a heading leaves more of the next one showing. The page is still that of the heading.
                isSettingUp = true
                defer { isSettingUp = false }
                clip.scroll(to: viewport.origin)
                scroll.reflectScrolledClipView(clip)
                top = (section.startPage, pdfView.convert(topEdge, to: page))
                refreshHighlights()
            }
        }
        headingTask?.cancel()
        session.visibleSection = index
    }

    /// Before the document is open the request is kept and becomes the opening page.
    func go(to page: Int) {
        guard phase == .ready else { return pendingPage = page }
        let page = min(max(1, page), pageCount)
        isSettingUp = true
        defer { isSettingUp = false }
        setCurrentPage(page)
        // Pages can differ in size.
        fittedPage = page
        if zoom == .fitWidth || zoom == .fitPage { applyZoom() }
        show(top: (page, nil))
        refreshHighlights()
        scheduleHeadingUpdate(isSettled: true)
    }

    func go(to page: Int, showing passage: SearchSnippet?, section: Int? = nil) {
        if let section { goToHeading(section) } else { jump(to: page) }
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
        if let page = Int(digits) { jump(to: page) }
    }

    private func setCurrentPage(_ page: Int) {
        guard session.currentPage != page else { return }
        session.currentPage = page
        if origin?.page == page { origin = nil }
        peekPopover?.close()
        peekTask?.cancel()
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

    func setPaperAppearance(_ appearance: PaperAppearance) {
        guard appearance != paperAppearance else { return }
        paperAppearance = appearance
        preferences.paperAppearance = appearance
        pdfView.paperAppearance = appearance
    }

    var needsOCR: Bool {
        phase == .ready && session.loading == .ready && session.text?.hasText == false && !dismissedOCRBanner && processing == nil
    }

    func cancelProcessing() {
        processingTask?.cancel()
        processingTask = nil
        processing = nil
    }

    func dismissProcessingError() {
        processingError = nil
    }

    /// One job at a time. Progress comes from another thread and can arrive after the job has ended or a new one has begun,
    /// so only the task that is still ours may say anything.
    private func process(_ title: String, _ work: @escaping @MainActor (PDFReaderController, URL, String?, @escaping @Sendable (Int, Int) -> Void) async throws -> Void) {
        guard phase == .ready, processing == nil else { return }
        processingError = nil
        processing = ProcessingProgress(title: title, done: 0, total: 0)
        processingID += 1
        let id = processingID, url = session.fileURL, password = unlockedPassword
        let onProgress: @Sendable (Int, Int) -> Void = { [weak self] done, total in
            Task { @MainActor in
                guard let self, self.processingID == id, let shown = self.processing, done >= shown.done else { return }
                self.processing = ProcessingProgress(title: title, done: done, total: total)
            }
        }
        processingTask = Task { [weak self] in
            var failure: String?
            do {
                guard let self else { return }
                try await work(self, url, password, onProgress)
            } catch is CancellationError {
            } catch {
                failure = error.localizedDescription
            }
            guard let self, processingID == id, !Task.isCancelled else { return }
            processingError = failure
            processing = nil
            processingTask = nil
        }
    }

    /// Adds text to the scanned pages of the stored copy, and opens it again.
    func runOCR() {
        process("Recognizing text") { reader, url, password, onProgress in
            let result = try await PDFOCR.recognize(url: url, password: password, onProgress: onProgress)
            try Task.checkCancellation()
            // It may have been renamed or deleted meanwhile.
            guard !reader.isClosed, let document = reader.model.documents.first(where: { $0.id == reader.session.document.id }) else { return }
            reader.annotations?.commitNotes()
            reader.savePosition()
            try await reader.model.replaceContents(of: document, with: result.data)
        }
    }

    /// A dark copy for other apps, where the reader's own dark paper does not reach.
    func exportDarkPDF() {
        guard phase == .ready, processing == nil else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\((model.documents.first { $0.id == session.document.id } ?? session.document).shortName) (dark).pdf"
        panel.prompt = "Export"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        process("Making a dark copy") { _, url, password, onProgress in
            let data = try await PDFDarkConverter.convert(url: url, password: password, onProgress: onProgress)
            try Task.checkCancellation()
            try await PDFPageSwap.inBackground { try data.write(to: destination, options: .atomic) }
            NSWorkspace.shared.activateFileViewerSelecting([destination])
        }
    }

    /// Half of the desk that shows around a page: PDFKit doubles it.
    private static let pageGap: CGFloat = 10

    private func applyLayout() {
        pdfView.displayMode = layout == .single ? .singlePageContinuous : .twoUpContinuous
        pdfView.displaysAsBook = layout == .book
        pdfView.displayBox = isTrimmed ? .trimBox : .cropBox
        let side = layout == .single ? Self.pageGap : PageDistance.gap(distance)
        pdfView.pageBreakMargins = NSEdgeInsets(top: Self.pageGap, left: side, bottom: Self.pageGap, right: side)
    }

    func setCrop(_ percent: Double) {
        let percent = min(max(percent.rounded(), 0), 15)
        guard percent != crop else { return }
        crop = percent
        preferences.crop = percent
        trimAgain()
    }

    func setDistance(_ distance: Double) {
        let distance = min(max(distance.rounded(), PageDistance.range.lowerBound), PageDistance.range.upperBound)
        guard distance != self.distance else { return }
        self.distance = distance
        preferences.setDistance(distance, for: session.document.id)
        if layout != .single { trimAgain() }
    }

    private func trimAgain() {
        guard let document = pdfView.document else { return }
        applyCrop(to: document)
        settle {
            applyLayout()
            pdfView.layoutDocumentView()
        }
    }

    private var overlap: Double { layout == .single ? 0 : PageDistance.overlap(distance) }
    private var isTrimmed: Bool { crop > 0 || overlap > 0 }

    /// Cropping lives in the trim box, in memory only. The crop box stays as the file has it, because
    /// annotation positions are measured against it.
    private func applyCrop(to document: PDFDocument) {
        guard isTrimmed else { return }
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let area = layout.visibleArea(of: index + 1, croppedBy: crop, overlap: overlap)
            page.setBounds(PageGeometry(page: page).pageRect(from: area), for: .trimBox)
        }
    }

    func zoomIn() { setZoom(.scale(PageZoom.larger(than: pdfView.scaleFactor))) }
    func zoomOut() { setZoom(.scale(PageZoom.smaller(than: pdfView.scaleFactor))) }

    func setZoom(_ zoom: PageZoom) {
        self.zoom = zoom
        fittedPage = session.currentPage
        applyZoom()
        // Zooming out shows more of the pages before, but the reader has not gone back to them.
        if let page = pdfView.document?.page(at: session.currentPage - 1), pdfView.visiblePages.contains(page) {
            top = (session.currentPage, pdfView.convert(topEdge, to: page))
        } else {
            scrolled()
        }
    }

    private func applyZoom() {
        guard phase == .ready, let target = targetScale() else { return }
        isApplyingScale = true
        defer { isApplyingScale = false }
        if abs(pdfView.scaleFactor - target) > 0.0001 { pdfView.scaleFactor = target }
        scale = pdfView.scaleFactor
        laidOutSize = pdfView.bounds.size
    }

    private func targetScale() -> CGFloat? {
        if case let .scale(scale) = zoom { return PageZoom.clamp(scale) }
        guard let document = pdfView.document, pdfView.bounds.width > 1, pdfView.bounds.height > 1 else { return nil }
        let box = pdfView.displayBox, spread = layout.spread(containing: fittedPage, of: pageCount)
        let sizes = spread.compactMap { document.page(at: $0 - 1) }
            .map { PageGeometry(box: $0.bounds(for: box), rotation: $0.rotation).displaySize }
        let margins = pdfView.pageBreakMargins
        // A cover alone still gets the room of a spread, so turning past it does not change the zoom.
        let columns: CGFloat = layout == .single ? 1 : 2
        // It keeps its inner margin, which the pages of a spread may have lost.
        let share = layout == .book && spread.lowerBound == 1 ? (100 - crop / 2 - overlap) / (100 - crop) : 1
        let content = sizes.count == 1 ? (sizes.first?.width ?? 0) * columns * share : sizes.map(\.width).reduce(0, +)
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
        jump(to: match.page)
        // A new match on the page already in view does not cause a PDFKit page-change notification.
        refreshHighlights()
        guard let page = pdfView.document?.page(at: match.page - 1), let selection = page.selection(for: match.range) else { return }
        let bounds = selection.bounds(for: page)
        // Leave some room around the match when zoomed in.
        if !pdfView.convert(pdfView.bounds, to: page).contains(bounds) { show(passage: bounds.insetBy(dx: -40, dy: -80), on: page) }
    }

    /// The passage decides the current page, also when most of the view shows the next one.
    private func show(passage: CGRect, on page: PDFPage) {
        guard let index = pdfView.document?.index(for: page), index != NSNotFound else { return }
        rememberPlace()
        isSettingUp = true
        defer { isSettingUp = false }
        pdfView.go(to: passage, on: page)
        top = (index + 1, pdfView.convert(topEdge, to: page))
        if !spread.contains(index + 1) { setCurrentPage(index + 1) }
        refreshHighlights()
    }

    /// Only the pages showing: a common letter can match a hundred thousand times. Setting highlights is slow
    /// in PDFKit, and slower with each separate selection, so it is done only when they change and the
    /// matches share one.
    private var visiblePageRange: ClosedRange<Int> {
        guard let document = pdfView.document else { return spread }
        let pages = pdfView.visiblePages.compactMap { page -> Int? in
            let index = document.index(for: page)
            return index == NSNotFound ? nil : index + 1
        }
        guard let first = pages.min(), let last = pages.max() else { return spread }
        return min(first, spread.lowerBound)...max(last, spread.upperBound)
    }

    private func refreshHighlights() {
        let matches = Array(find.matches(on: visiblePageRange)), current = find.current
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
        let bounds = link.bounds, isDark = pdfView.isDarkPaper
        peekTask?.cancel()
        peekTask = Task { [weak self, worker] in
            if let numbers = citation?.1, let entries = await worker?.references(numbers), entries.allSatisfy({ $0.page == number }) {
                if !Task.isCancelled { self?.present(Self.content(for: entries), at: bounds, on: page) }
                return
            }
            let image = await worker?.image(ofPage: number, side: 1800, isDark: isDark)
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
            self?.jump(to: content.page)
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
            guard pageCount > 1 || isFullScreen else { return false }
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
        case .goToPage: pageCount > 1 || isFullScreen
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
