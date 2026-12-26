import AppKit
import Observation
import ScholarCore

enum SlidePicture {
    case image(CGImage)
    /// Damaged, or of a kind the Mac cannot show.
    case unavailable
}

/// Holds one open presentation and keeps `ReaderSession` in step with it.
@MainActor @Observable
final class SlidesController {
    enum Phase: Equatable { case loading, ready, failed(SlidesFailure) }

    private(set) var phase: Phase = .loading
    private(set) var deck: SlideDeck?
    /// Decoded pictures by slide, only for the current slide and its neighbours.
    private(set) var pictures: [Int: [Int: SlidePicture]] = [:]
    private(set) var isFullScreen = false
    /// Bumped to move keyboard focus to the find field.
    private(set) var findFieldFocus = 0

    let find = FindModel()
    let idle = IdleVisibility()

    @ObservationIgnored let session: ReaderSession
    @ObservationIgnored let model: AppModel

    @ObservationIgnored private var artist: SlideArtist?
    /// Apart, so that a strip full of large pictures never holds up the slide itself.
    @ObservationIgnored private var thumbnailArtist: SlideArtist?
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var windowObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var pendingPage: Int?
    @ObservationIgnored private var pendingPassage: SearchSnippet?
    @ObservationIgnored private var positionTask: Task<Void, Never>?
    @ObservationIgnored private var pictureTask: Task<Void, Never>?
    @ObservationIgnored private var lastLayout: (slide: Int, width: CGFloat, layout: SlideLayout)?
    @ObservationIgnored private var isClosed = false

    init(session: ReaderSession, model: AppModel) {
        self.session = session
        self.model = model
        find.onSelect = { [weak self] in self?.go(to: $0.page) }
        session.commands = self
    }

    // MARK: Opening

    func open() async {
        guard !isClosed, phase != .ready else { return }
        phase = .loading
        do {
            let deck = try await SlideDeck.open(session.fileURL)
            if !isClosed { finishOpening(deck) }
        } catch is CancellationError {
        } catch {
            if !isClosed { phase = .failed(SlidesFailure(error)) }
        }
    }

    private func finishOpening(_ deck: SlideDeck) {
        self.deck = deck
        session.pageCount = deck.slides.count
        session.setViewerSections(Presentation(slides: deck.slides).sections)
        phase = .ready
        guard !deck.slides.isEmpty else { return }
        session.currentPage = min(max(1, pendingPage ?? session.currentPage), deck.slides.count)
        pendingPage = nil

        let artist = SlideArtist(deck: deck), thumbnailArtist = SlideArtist(deck: deck)
        self.artist = artist
        self.thumbnailArtist = thumbnailArtist
        session.renderCurrentPage = { [weak self] in
            guard let page = self?.session.currentPage else { return nil }
            return await artist.png(ofSlide: page)
        }
        session.thumbnail = {
            let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return await thumbnailArtist.thumbnail(ofSlide: $0, pixelWidth: 240, isDark: isDark)
        }
        find.attach(worker: SlideSearch(slides: deck.slides), pageCount: deck.slides.count)
        pointOut(pendingPassage)
        pendingPassage = nil
        loadPictures()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        find.close()
        idle.finish()
        pictureTask?.cancel()
        if positionTask != nil || phase == .ready && session.currentPage != model.readingPositions[session.document.id] ?? 1 {
            positionTask?.cancel()
            savePosition()
        }
        detach()
        session.renderCurrentPage = nil
        session.thumbnail = nil
        if session.commands === self { session.commands = nil }
        session.isFullScreen = false
        artist = nil
        thumbnailArtist = nil
        pictures = [:]
        lastLayout = nil
        deck = nil
    }

    // MARK: Slides

    var slideCount: Int { deck?.slides.count ?? 0 }
    var number: Int { session.currentPage }
    var slide: Presentation.Slide? {
        guard let deck, deck.slides.indices.contains(number - 1) else { return nil }
        return deck.slides[number - 1]
    }
    var canGoBack: Bool { slide != nil && number > 1 }
    var canGoForward: Bool { slide != nil && number < slideCount }

    func previousSlide() { if canGoBack { go(to: number - 1) } }
    func nextSlide() { if canGoForward { go(to: number + 1) } }

    func go(to page: Int, showing passage: SearchSnippet?) {
        go(to: page)
        if phase == .ready { pointOut(passage) } else { pendingPassage = passage }
    }

    private func pointOut(_ passage: SearchSnippet?) {
        guard let passage, let slide else { return }
        find.pointOut(PassageFinder.matches(of: passage, on: number, in: SlideSearch.text(of: slide)))
    }

    /// Before the deck is open the request is kept and becomes the opening slide.
    func go(to page: Int) {
        guard phase == .ready else { return pendingPage = page }
        let page = min(max(1, page), max(1, slideCount))
        guard slideCount > 0, session.currentPage != page else { return }
        session.currentPage = page
        loadPictures()
        schedulePositionSave()
    }

    func layout(width: CGFloat) -> SlideLayout? {
        guard let deck, let slide else { return nil }
        if let lastLayout, lastLayout.slide == number, lastLayout.width == width { return lastLayout.layout }
        let layout = SlideLayout.make(for: slide, pictureSizes: deck.pictureSizes[number - 1], width: width)
        lastLayout = (number, width, layout)
        return layout
    }

    func thumbnail(_ number: Int, isDark: Bool) async -> CGImage? {
        await thumbnailArtist?.thumbnail(ofSlide: number, pixelWidth: 160, isDark: isDark)
    }

    /// The current slide first, then the ones a key press away. Everything further off is let go.
    private func loadPictures() {
        pictureTask?.cancel()
        guard let deck, let artist else { return }
        let near = [number, number + 1, number - 1].filter { deck.slides.indices.contains($0 - 1) }
        pictures = pictures.filter { near.contains($0.key) }
        pictureTask = Task { [weak self] in
            for number in near {
                for index in deck.slides[number - 1].images.indices {
                    if self?.pictures[number]?[index] != nil { continue }
                    let image = await artist.picture(index, onSlide: number)
                    guard !Task.isCancelled else { return }
                    self?.pictures[number, default: [:]][index] = image.map(SlidePicture.image) ?? .unavailable
                }
            }
        }
    }

    /// For tests: waits for the pictures around the current slide.
    func picturesLoaded() async { await pictureTask?.value }

    /// Writes at once, then at most twice a second while slides keep changing.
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

    // MARK: Find

    func showFind() {
        find.isPresented = true
        findFieldFocus += 1
        // Command-F again selects what is there, once the field has focus.
        Task { [weak self] in (self?.window?.firstResponder as? NSTextView)?.selectAll(nil) }
    }

    struct Highlights: Equatable {
        var ranges: [NSRange] = []
        var current: NSRange?
    }

    /// Matches on the current slide, in its text and in its notes.
    var highlights: (text: Highlights, notes: Highlights) {
        guard let slide else { return (.init(), .init()) }
        let all = SlideSearch.split(find.matches(on: number...number), on: slide)
        let current = SlideSearch.split([find.current].compactMap { $0 }.filter { $0.page == number }, on: slide)
        return (.init(ranges: all.text, current: current.text.first), .init(ranges: all.notes, current: current.notes.first))
    }

    // MARK: Window and keys

    func attach(to window: NSWindow?) {
        // SwiftUI can put a new view in the window before it takes the old one out, so leaving is not news: `close` detaches.
        guard let window, !isClosed else { return }
        detach()
        self.window = window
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

    private func detach() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        window = nil
    }

    func fullScreenChanged(_ value: Bool) {
        guard !isClosed, isFullScreen != value else { return }
        isFullScreen = value
        session.isFullScreen = value
        value ? idle.start() : idle.finish()
    }

    func toggleFullScreen() { window?.toggleFullScreen(nil) }

    /// True when the key was used.
    func handle(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, window.attachedSheet == nil else { return false }
        guard let shortcut = ReaderShortcut.resolve(
            characters: event.shortcutCharacters, modifiers: event.modifierFlags,
            isTyping: ReaderShortcut.isTyping(in: window.firstResponder)) else { return false }
        return perform(shortcut)
    }

    /// Returns false when the key should go on to whoever else wants it.
    @discardableResult
    func perform(_ shortcut: ReaderShortcut) -> Bool {
        // A deck that did not open must not hold the window in full screen.
        guard phase == .ready || shortcut == .toggleFullScreen || shortcut == .escape else { return false }
        switch shortcut {
        case .previousPage: previousSlide()
        case .nextPage: nextSlide()
        case .toggleFullScreen: toggleFullScreen()
        case .escape:
            if find.isPresented { find.close() }
            else if isFullScreen { toggleFullScreen() }
            else { return false }
        case .find: showFind()
        case .findNext, .findPrevious:
            guard !find.matches.isEmpty else { showFind(); break }
            shortcut == .findNext ? find.next() : find.previous()
        // Slides always fit the window and show one at a time.
        case .zoomIn, .zoomOut, .actualSize, .fitWidth, .fitPage, .layout, .goToPage: return false
        }
        return true
    }
}

extension SlidesController: ReaderCommands {
    func can(_ shortcut: ReaderShortcut) -> Bool {
        guard phase == .ready else { return false }
        return switch shortcut {
        case .previousPage: canGoBack
        case .nextPage: canGoForward
        case .find: true
        case .findNext, .findPrevious: !find.matches.isEmpty
        default: false
        }
    }
}
