import AppKit
import Observation
import ScholarCore
import WebKit

struct ArticleHeading: Equatable {
    var title: String
    var level: Int
    var offset: Int
}

/// Drives the page that shows one article, Markdown, HTML or text file, and keeps `ReaderSession` in step with it.
/// Each of these documents is a single page to the rest of the app, as in the web app.
@MainActor @Observable
final class ArticleController {
    enum Phase: Equatable { case loading, ready, failed(ArticleError) }

    private(set) var phase: Phase = .loading
    private(set) var headings: [ArticleHeading] = []
    private(set) var textSize: Double { didSet { Self.sharedTextSize = textSize } }
    private(set) var isFullScreen = false
    /// Bumped to move keyboard focus to the find field.
    private(set) var findFieldFocus = 0

    let find = FindModel()

    @ObservationIgnored let session: ReaderSession
    @ObservationIgnored let model: AppModel
    @ObservationIgnored let editor: AnnotationEditor
    @ObservationIgnored let canvas: ArticleCanvas
    /// Opens a link outside the app.
    @ObservationIgnored var openLink: (URL) -> Void = { NSWorkspace.shared.open($0) }
    @ObservationIgnored var isMouseDown: @MainActor () -> Bool = { MouseButtons.pressed() & 1 != 0 }

    @ObservationIgnored private let positions: ArticlePositions
    @ObservationIgnored private let bridge = ArticleBridge()
    @ObservationIgnored private(set) var actions: SelectionActionsPresenter?
    @ObservationIgnored private(set) var index: PassageIndex?
    @ObservationIgnored private var pageLoad: CheckedContinuation<Void, any Error>?
    @ObservationIgnored private var isClosed = false
    /// Counts openings, so that one that was replaced stops.
    @ObservationIgnored private var opening = 0
    @ObservationIgnored private var lastStop: ContinuousClock.Instant?

    /// The part of the text on screen.
    @ObservationIgnored private(set) var visible = 0..<0
    @ObservationIgnored private var positionTask: Task<Void, Never>?
    @ObservationIgnored private var selected: (range: Range<Int>, selection: TextSelection)?
    @ObservationIgnored private var selectionRects: [CGRect] = []
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// The selection is being put back after typing elsewhere, which should not offer the actions again.
    @ObservationIgnored private var isRestoring = false
    @ObservationIgnored private var isMenuOpen = false
    @ObservationIgnored private var menuTarget: (offset: Int?, link: String?, hasSelection: Bool) = (nil, nil, false)

    /// Where annotations are in the text, by id. Those whose passage is gone are left out.
    @ObservationIgnored private(set) var passages: [String: Range<Int>] = [:]
    @ObservationIgnored private var shownAnnotations: [Annotation] = []
    /// Finding a passage takes a moment in a long document. nil inside means that it is not there.
    @ObservationIgnored private var located: [Passage: Range<Int>?] = [:]
    @ObservationIgnored private var painting: Task<Void, Never>?
    @ObservationIgnored private var handledNavigation = 0
    @ObservationIgnored private var paintedMatches: [TextMatch] = []
    @ObservationIgnored private var paintedCurrent: TextMatch?

    @ObservationIgnored private var observers: [any NSObjectProtocol] = []
    @ObservationIgnored private var windowObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private weak var window: NSWindow?

    /// Text size carries over from one article to the next until the reader is left or shows something else.
    static var sharedTextSize = 1.0

    private var webView: ArticleWebView { canvas.webView }
    private var documentID: String { session.document.id }

    init(session: ReaderSession, model: AppModel, positions: ArticlePositions = .standard) {
        self.session = session
        self.model = model
        self.positions = positions
        textSize = Self.sharedTextSize
        let webView = ArticleWebView()
        canvas = ArticleCanvas(webView: webView)
        editor = AnnotationEditor(model: model, session: session) { [weak webView] in webView?.window?.undoManager }
        actions = SelectionActionsPresenter(host: canvas) { [weak self] in self?.perform($0) }
        actions?.onDismiss = { [weak self] in self?.focusText() }

        webView.configuration.userContentController.add(bridge, contentWorld: ArticleWebView.world, name: "reader")
        webView.navigationDelegate = bridge
        webView.prepareMenu = { [weak self] in self?.prepare($0) }
        bridge.onEvent = { [weak self] in self?.handle($0) }
        bridge.onLink = { [weak self] in if LinkOpener.allows($0) { self?.openLink($0) } }
        bridge.onLoad = { [weak self] in self?.pageLoaded($0) }
        bridge.onStop = { [weak self] in self?.pageStopped() }
        canvas.onWindowChange = { [weak self] in self?.attach(to: $0) }
        find.onSelect = { [weak self] in self?.show($0) }
        find.onChange = { [weak self] in self?.paintMatches() }
        session.commands = self

        observers = [
            NotificationCenter.default.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.isMenuOpen = false }
            },
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.savePosition() }
            },
        ]
    }

    // MARK: Opening

    func open() async {
        guard !isClosed else { return }
        opening += 1
        let turn = opening
        phase = .loading
        do {
            let content = try await ArticleContent.load(session.document.kind, at: session.fileURL)
            var arguments: [String: Any] = ["kind": session.document.kind.rawValue, "source": content.source]
            if let formulas = content.formulas { arguments["formulas"] = await ArticleFormulas.draw(formulas) }
            if let header = sourceHeader { arguments["header"] = header }
            guard turn == opening, !isClosed else { return }

            // Markdown pictures from the web are links, so nothing needs loading there.
            try await loadPage(ArticlePage.shell(loadsPictures: [.web, .html].contains(session.document.kind)))
            guard turn == opening, !isClosed else { return }
            let shown = await ask("reader.setSize(size); return reader.show(document)", ["document": arguments, "size": textSize], Shown.init)
            guard turn == opening, !isClosed else { return }
            guard let shown else { throw ArticleError.stopped }
            guard !shown.isEmpty else { throw ArticleError.empty }
            await finishOpening(shown, turn: turn)
        } catch {
            guard turn == opening, !isClosed else { return }
            phase = .failed(error as? ArticleError ?? .stopped)
        }
    }

    private struct Shown {
        var text: String
        var headings: [[Int]]
        var isEmpty: Bool

        init?(_ value: Any?) {
            guard let value = value as? [String: Any], let text = value["text"] as? String, let isEmpty = value["isEmpty"] as? Bool else { return nil }
            self.text = text
            self.isEmpty = isEmpty
            headings = (value["headings"] as? [[Int]] ?? []).filter { $0.count == 3 && $0[1] < $0[2] }
        }
    }

    private func finishOpening(_ shown: Shown, turn: Int) async {
        let index = await Task.detached(priority: .userInitiated) { PassageIndex(shown.text) }.value
        var found: [ArticleHeading] = []
        for heading in shown.headings {
            let title = await index.string(heading[1]..<min(heading[2], heading[1] + 300)).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !title.isEmpty { found.append(ArticleHeading(title: title, level: heading[0], offset: heading[1])) }
        }
        guard turn == opening, !isClosed else { return }
        self.index = index
        headings = found
        publishOutline()
        session.pageCount = 1
        session.currentPage = 1
        let position = positions[documentID]
        visible = position..<position
        updateVisibleHeading(at: position)
        phase = .ready
        run("reader.restore(offset)", ["offset": position])
        located = [:]
        refresh()
        observe()
        find.attach(worker: index, pageCount: 1)
        focusTextIfIdle()
    }

    /// Web articles start with where they come from.
    private var sourceHeader: [String: String]? {
        guard session.document.kind == .web else { return nil }
        let article = session.document.article
        let byline = [article?.byline, article?.siteName].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " · ")
        return ["title": session.document.name, "byline": byline, "link": originalURL?.absoluteString ?? ""]
    }

    /// Imported libraries can hold anything here, so only web addresses count.
    var originalURL: URL? {
        guard session.document.kind == .web, let url = session.document.article?.url.flatMap(URL.init(string:)), ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url
    }

    var siteName: String? {
        guard session.document.kind == .web else { return nil }
        let name = session.document.article?.siteName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? originalURL?.host() : name
    }

    private func loadPage(_ html: String) async throws {
        pageLoad?.resume(throwing: CancellationError())
        pageLoad = nil
        try await withCheckedThrowingContinuation { continuation in
            pageLoad = continuation
            webView.loadHTMLString(html, baseURL: nil)
        }
    }

    private func pageLoaded(_ error: (any Error)?) {
        if let error { pageLoad?.resume(throwing: error) } else { pageLoad?.resume() }
        pageLoad = nil
    }

    /// WebKit draws in a process of its own. If that ends, draw the document again, but not over and over.
    private func pageStopped() {
        guard !isClosed else { return }
        if let pageLoad {
            self.pageLoad = nil
            return pageLoad.resume(throwing: ArticleError.stopped)
        }
        guard phase == .ready else { return }
        savePosition()
        let isRepeated = lastStop.map { ContinuousClock.now - $0 < .seconds(30) } ?? false
        lastStop = .now
        clearSelection()
        if isRepeated { phase = .failed(.stopped) } else { Task { await open() } }
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        let next = model.reader?.document.kind
        if next == nil || next == .pdf || next == .pptx { Self.sharedTextSize = 1 }
        savePosition()
        [positionTask, settling, painting].forEach { $0?.cancel() }
        pageLoad?.resume(throwing: CancellationError())
        pageLoad = nil
        find.close()
        find.onSelect = nil
        find.onChange = nil
        (observers + windowObservers).forEach(NotificationCenter.default.removeObserver)
        observers = []
        windowObservers = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        editor.invalidate()
        actions?.remove()
        actions = nil
        if session.commands === self { session.commands = nil }
        session.onSectionSelect = nil
        session.selection = nil
        session.isFullScreen = false
        canvas.onWindowChange = nil
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.prepareMenu = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.configuration.userContentController.removeAllUserScripts()
        index = nil
    }

    // MARK: Talking to the page

    private func run(_ script: String, _ arguments: [String: Any] = [:]) {
        webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: ArticleWebView.world, completionHandler: nil)
    }

    private func ask<Answer: Sendable>(_ script: String, _ arguments: [String: Any] = [:], _ read: @escaping @MainActor (Any?) -> Answer?) async -> Answer? {
        await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(script, arguments: arguments, in: nil, in: ArticleWebView.world) { result in
                switch result {
                case .success(let value): continuation.resume(returning: read(value))
                case .failure: continuation.resume(returning: nil)
                }
            }
        }
    }

    private func handle(_ event: ArticleEvent) {
        guard !isClosed, phase == .ready else { return }
        switch event {
        case let .scrolled(top, bottom, heading, rects):
            let hasMoved = top != visible.lowerBound
            visible = top..<max(top, bottom)
            if hasMoved { schedulePositionSave() }
            updateVisibleHeading(at: heading)
            selectionRects = rects
            if actions?.isVisible == true { actions?.move(to: rects) }
            paintMatches()
        case .selectionChanged(let isEmpty): selectionChanged(isEmpty: isEmpty)
        case .clicked(let offset): click(at: offset)
        case .note(let id): activate(id)
        case let .menu(offset, link, selection):
            menuTarget = (offset, link, selection != nil)
        }
    }

    // MARK: Position and text size

    /// Writes at once, then at most twice a second while scrolling goes on.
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
        // Until it is shown, where the reader was is not known.
        guard phase == .ready else { return }
        positions.save(visible.lowerBound, for: documentID, keeping: Set(model.documents.map(\.id)))
    }

    func go(to heading: ArticleHeading) {
        run("reader.reveal(start, start + 1, 24, true, true)", ["start": heading.offset])
        focusText()
    }

    private func publishOutline() {
        guard !headings.isEmpty else { return }
        let top = headings.map(\.level).min() ?? 1
        let outline = headings.map { heading in
            DocumentSection(title: heading.title, startPage: 1, endPage: 1, level: max(0, heading.level - top))
        }
        session.setViewerSections(outline) { [weak self] index in
            guard let self, self.headings.indices.contains(index) else { return }
            self.go(to: self.headings[index])
        }
    }

    private func updateVisibleHeading(at offset: Int) {
        guard !headings.isEmpty else { return }
        let active = headings.lastIndex { $0.offset <= offset } ?? 0
        if session.visibleSection != active { session.visibleSection = active }
    }

    func enlargeText() { setTextSize(ArticleTextSize.larger(than: textSize)) }
    func reduceText() { setTextSize(ArticleTextSize.smaller(than: textSize)) }

    func setTextSize(_ size: Double) {
        guard size != textSize else { return }
        textSize = size
        run("reader.setSize(size)", ["size": size])
    }

    // MARK: Selection

    var hasSelection: Bool { selected != nil }

    /// False from a change of the selection until it has been read.
    @ObservationIgnored private var isSettled = true

    private func selectionChanged(isEmpty: Bool) {
        if isEmpty, let selected, let window = webView.window, window.firstResponder !== webView {
            // The keyboard went elsewhere, not the reader's interest in the passage.
            return run("reader.pick(start, end)", ["start": selected.range.lowerBound, "end": selected.range.upperBound])
        }
        if isRestoring, !isEmpty {
            isRestoring = false
            return
        }
        settling?.cancel()
        isSettled = false
        actions?.hide()
        // Wait for the drag, the double click or the run of shift-arrows to finish.
        settling = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .milliseconds(60))
                guard !Task.isCancelled, let self else { return }
                if !isMouseDown(), !isMenuOpen { break }
            } while true
            guard let self, await settle() else { return }
            actions?.show(for: selectionRects)
        }
    }

    /// Reads the selection from the page. Returns false when there is none.
    @discardableResult
    private func settle() async -> Bool {
        let found = await ask("return reader.selection()") { value -> (Range<Int>, [CGRect])? in
            guard let value = value as? [String: Any], let start = value["start"] as? Int, let end = value["end"] as? Int, start < end else { return nil }
            return (start..<end, ArticleEvent.rects(value["rects"]))
        }
        guard !Task.isCancelled, !isClosed else { return false }
        guard let (range, rects) = found, let captured = await index?.selection(range), !Task.isCancelled, !isClosed else {
            if !Task.isCancelled, !isClosed { clearSelection() }
            return false
        }
        selected = (captured.range, captured.selection)
        isSettled = true
        selectionRects = rects
        if session.selection != captured.selection { session.selection = captured.selection }
        return true
    }

    private func clearSelection() {
        selected = nil
        isSettled = true
        isRestoring = false
        if session.selection != nil { session.selection = nil }
        actions?.hide()
    }

    /// Runs an action on the current selection.
    func perform(_ action: SelectionAction) {
        // A shortcut may come while the selection is still changing. It means the new one.
        guard isSettled else {
            settling?.cancel()
            settling = Task { [weak self] in if await self?.settle() == true { self?.perform(action) } }
            return
        }
        guard let selected else { return }
        if let added = editor.perform(action, on: selected.selection) { located[Passage(added)] = selected.range }
        if action != .copy {
            clearSelection()
            run("reader.clearSelection()")
        }
        focusText()
    }

    /// Opens the actions beside the selection, ready for typing when `input` is given.
    func showActions(input: SelectionInput? = nil) {
        settling?.cancel()
        settling = Task { [weak self] in
            guard let self, await settle() else { return }
            actions?.show(for: selectionRects, input: input)
        }
    }

    /// Opening a document must not take the keyboard from a chat or from the list it was picked in.
    private func focusTextIfIdle() {
        guard let window = webView.window, window.firstResponder == nil || window.firstResponder === window else { return }
        focusText()
    }

    private func focusText() {
        guard let window = webView.window, !find.isPresented, window.firstResponder !== webView else { return }
        window.makeFirstResponder(webView)
        guard selected != nil else { return }
        isRestoring = true
        run("reader.unpick()")
    }

    // MARK: Annotations

    private struct Passage: Hashable {
        var text: String, before: String?
        init(_ annotation: Annotation) { (text, before) = (annotation.text, annotation.before) }
    }

    private func observe() {
        let turn = opening
        withObservationTracking {
            _ = model.annotations[documentID]
            _ = session.activeAnnotationID
            _ = session.navigation?.token
        } onChange: { [weak self] in
            // Fires before the change lands, so read the new values on the next turn.
            Task { @MainActor in
                guard let self, !self.isClosed, turn == self.opening else { return }
                self.refresh()
                self.observe()
            }
        }
    }

    private func refresh() {
        let annotations = model.annotations(for: documentID)
        shownAnnotations = annotations
        painting?.cancel()
        painting = Task { [weak self, index] in
            guard let index else { return }
            var found: [String: Range<Int>] = [:]
            for annotation in annotations where annotation.kind != .textBox && !annotation.text.isEmpty {
                let passage = Passage(annotation)
                if let known = self?.located[passage] {
                    found[annotation.id] = known
                    continue
                }
                let range = await index.locate(annotation.text, before: annotation.before)
                if Task.isCancelled { return }
                self?.located[passage] = .some(range)
                found[annotation.id] = range
            }
            guard let self, !isClosed else { return }
            passages = found
            paint(annotations)
            revealIfRequested()
        }
    }

    private func paint(_ annotations: [Annotation]) {
        var offsets: [String: [Int]] = [:]
        var notes: [[String: Any]] = []
        for annotation in annotations {
            guard let range = passages[annotation.id] else { continue }
            let name = annotation.kind.isAssistant ? "thread" : annotation.color.rawValue
            offsets[annotation.id == session.activeAnnotationID ? name + "-active" : name, default: []] += [range.lowerBound, range.upperBound]
            if !annotation.note.isEmpty { notes.append(["id": annotation.id, "start": range.lowerBound, "end": range.upperBound]) }
        }
        let names = ["thread"] + HighlightColor.allCases.map(\.rawValue)
        // Every name each time, so that what was removed goes away. The active passage lies on top.
        let groups: [[Any]] = (names + names.map { $0 + "-active" }).map { [$0, offsets[$0] ?? []] }
        run("reader.paint('mark', groups); reader.showNotes(notes)", ["groups": groups, "notes": notes])
    }

    /// Opening an annotation from the rail asks for its page. Here that means the passage.
    private func revealIfRequested() {
        guard let navigation = session.navigation, navigation.token != handledNavigation else { return }
        handledNavigation = navigation.token
        if let passage = session.passage, let index {
            Task { [weak self] in
                let found = await index.matches(of: passage)
                guard let self, !isClosed, handledNavigation == navigation.token else { return }
                find.pointOut(found)
            }
            return
        }
        guard let range = session.navigationTarget.flatMap({ passages[$0] }) else { return }
        run("reader.reveal(start, end, 0.3, false)", ["start": range.lowerBound, "end": range.upperBound])
    }

    private func annotations(at offset: Int) -> [String] {
        shownAnnotations.reversed().map(\.id).filter { passages[$0]?.contains(offset) == true }
    }

    private func click(at offset: Int) {
        let ids = annotations(at: offset)
        guard let first = ids.first else { return }
        // Clicking again steps through highlights that lie on top of each other.
        let next = session.activeAnnotationID.flatMap { ids.firstIndex(of: $0) }.map { ids[($0 + 1) % ids.count] }
        activate(next ?? first)
    }

    private func activate(_ id: String) { session.activate(id) }

    /// Adds items for what was clicked to the menu, which keeps only WebKit's own Copy, Look Up and the like.
    func prepare(_ menu: NSMenu) {
        var items: [NSMenuItem] = []
        if menuTarget.hasSelection {
            items += SelectionActionsMenu.items { [weak self] action in
                // Right-clicking a word selects it, which may not have been read yet.
                Task { [weak self] in if await self?.settle() == true { self?.perform(action) } }
            } requestInput: { [weak self] in
                self?.showActions(input: $0)
            } + [.separator()]
        }
        if let url = menuTarget.link.flatMap(URL.init(string:)), LinkOpener.allows(url) {
            items += [
                ClosureMenuItem("Open Link") { [weak self] in self?.openLink(url) },
                ClosureMenuItem("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                },
                .separator(),
            ]
        }
        if let id = menuTarget.offset.flatMap({ annotations(at: $0).first }), let annotation = editor.annotation(id) {
            items.append(ClosureMenuItem("Show in Notes") { [weak self] in self?.activate(id) })
            if !annotation.kind.isAssistant {
                let color = NSMenuItem(title: "Highlight Color", action: nil, keyEquivalent: "")
                color.submenu = SelectionActionsMenu.colorMenu(selected: annotation.color) { [weak self] in self?.editor.setColor($0, of: id) }
                items.append(color)
            }
            items += [ClosureMenuItem("Delete Annotation") { [weak self] in self?.editor.delete(id) }, .separator()]
        }
        for (index, item) in items.enumerated() { menu.insertItem(item, at: index) }
        actions?.hide()
        isMenuOpen = true
    }

    // MARK: Find

    func showFind() {
        actions?.hide()
        find.isPresented = true
        findFieldFocus += 1
        // Command-F again selects what is there, once the field has focus.
        Task { [weak self] in (self?.webView.window?.firstResponder as? NSTextView)?.selectAll(nil) }
    }

    func closeFind() {
        find.close()
        focusText()
    }

    private func show(_ match: TextMatch) {
        paintMatches()
        run("reader.reveal(start, end, 0.3, false)", ["start": match.range.location, "end": NSMaxRange(match.range)])
    }

    /// Only what is near the screen: a common letter can match a hundred thousand times.
    private func paintMatches() {
        guard phase == .ready else { return }
        let reach = max(2000, visible.count)
        let start = firstMatch(from: visible.lowerBound - reach), end = firstMatch(from: visible.upperBound + reach)
        var matches = Array(find.matches[start..<max(start, end)].prefix(4000))
        let current = find.current
        matches.removeAll { $0 == current }
        guard matches != paintedMatches || current != paintedCurrent else { return }
        paintedMatches = matches
        paintedCurrent = current
        func offsets(_ matches: [TextMatch]) -> [Int] { matches.flatMap { [$0.range.location, NSMaxRange($0.range)] } }
        let groups: [[Any]] = [["found", offsets(matches)], ["current", offsets(current.map { [$0] } ?? [])]]
        run("reader.paint('find', groups)", ["groups": groups])
    }

    private func firstMatch(from offset: Int) -> Int {
        var low = 0, high = find.matches.count
        while low < high {
            let middle = (low + high) / 2
            if find.matches[middle].range.location < offset { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // MARK: Window and keys

    /// The page is not in the window while a message shows in its place, but keys and full screen still matter then.
    func attach(to window: NSWindow?) {
        guard let window, window !== self.window, !isClosed else { return }
        self.window = window
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }

        func on(_ name: Notification.Name, _ value: Bool) {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.fullScreenChanged(value) }
            })
        }
        on(NSWindow.willEnterFullScreenNotification, true)
        on(NSWindow.willExitFullScreenNotification, false)
        // Set after the view update that attached us.
        Task { [weak self, weak window] in
            guard let self, let window else { return }
            fullScreenChanged(window.styleMask.contains(.fullScreen))
            if phase == .ready { focusTextIfIdle() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) == true } ? nil : event
        }
    }

    private func fullScreenChanged(_ value: Bool) {
        guard !isClosed, isFullScreen != value else { return }
        isFullScreen = value
        session.isFullScreen = value
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    private func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil else { return false }
        // The web view can take text input, but nothing in the page does.
        let isTyping = window.firstResponder !== webView && ReaderShortcut.isTyping(in: window.firstResponder)
        guard let shortcut = ReaderShortcut.resolve(characters: event.shortcutCharacters, modifiers: event.modifierFlags, isTyping: isTyping) else { return false }
        return perform(shortcut)
    }

    /// Returns false when the key should go on to whoever else wants it.
    @discardableResult
    func perform(_ shortcut: ReaderShortcut) -> Bool {
        // A document that did not open must not hold the window in full screen.
        guard phase == .ready || shortcut == .toggleFullScreen || shortcut == .escape else { return false }
        switch shortcut {
        case .toggleFullScreen: toggleFullScreen()
        case .escape:
            // The selection actions close themselves.
            if actions?.isVisible == true { return false }
            if find.isPresented { closeFind() } else if isFullScreen { toggleFullScreen() } else { return false }
        case .find: showFind()
        case .findNext, .findPrevious:
            guard !find.matches.isEmpty else { showFind(); break }
            shortcut == .findNext ? find.next() : find.previous()
        case .zoomIn: enlargeText()
        case .zoomOut: reduceText()
        case .actualSize: setTextSize(1)
        // There are no pages to turn or lay out.
        case .previousPage, .nextPage, .fitWidth, .fitPage, .layout, .goToPage: return false
        }
        return true
    }
}

extension ArticleController: ReaderCommands {
    func can(_ shortcut: ReaderShortcut) -> Bool {
        guard phase == .ready else { return false }
        return switch shortcut {
        case .find: true
        case .findNext, .findPrevious: !find.matches.isEmpty
        case .zoomIn: textSize < ArticleTextSize.range.upperBound
        case .zoomOut: textSize > ArticleTextSize.range.lowerBound
        case .actualSize: textSize != 1
        default: false
        }
    }
}
