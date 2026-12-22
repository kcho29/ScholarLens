import AppKit
import ScholarCore

/// A text note on the page. Drag it anywhere but the text of an open editor; click it to edit.
/// It keeps one size on screen whatever the zoom, as in the web app.
///
/// The text is drawn directly and the editor exists only while it is open: a text view per note
/// would cost milliseconds each time a page scrolls into view.
final class NoteView: NSView, NSTextViewDelegate {
    static let width: CGFloat = 200
    static let headerHeight: CGFloat = 16
    private static let inset: CGFloat = 8
    private static let maximumTextHeight: CGFloat = 320

    struct Actions {
        var save: @MainActor (_ id: String, _ text: String) -> Void
        var move: @MainActor (_ id: String, _ origin: CGPoint) -> Void
        var delete: @MainActor (_ id: String) -> Void
        /// A new note was closed before anything was written.
        var discard: @MainActor (_ id: String) -> Void
    }

    let id: String
    /// True until the first save. Drafts are not stored, so an abandoned note leaves nothing behind.
    private(set) var isDraft: Bool
    private(set) var isEditing = false
    private(set) var isDragging = false
    /// Top left corner, in percent of the shown page.
    private(set) var origin: CGPoint
    var isActive = false { didSet { if oldValue != isActive { redraw() } } }

    private(set) var text: String
    private let actions: Actions
    private var editor: (scroll: NSScrollView, textView: NSTextView)?
    private let editingUndo = UndoManager()
    private var zoom: CGFloat = 1
    private var dragStart: (mouse: CGPoint, origin: CGPoint)?
    private var didDrag = false

    init(id: String, text: String, origin: CGPoint, isDraft: Bool, actions: Actions) {
        self.id = id
        self.text = text
        self.origin = origin
        self.isDraft = isDraft
        self.actions = actions
        super.init(frame: CGRect(x: 0, y: 0, width: Self.width, height: 80))
        wantsLayer = true
        layer?.shadowOpacity = 0.2
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -1)

        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Note")
        setAccessibilityHelp("Press Return to edit and Delete to remove.")
        setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Delete note") { [weak self] in
            MainActor.assumeIsolated { self?.deleteNote() }
            return true
        }])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override var isFlipped: Bool { true }

    // MARK: State from the model

    func update(text: String, origin: CGPoint) {
        if !isDragging { self.origin = origin }
        guard !isEditing, self.text != text else { return }
        self.text = text
        redraw()
    }

    /// The model has this note now.
    func markSaved() { isDraft = false }

    // MARK: Geometry

    /// Lays the note out in its container, whose bounds are the shown page in points.
    func place(zoom: CGFloat) {
        self.zoom = zoom
        guard let page = superview?.bounds.size, page.width > 0, page.height > 0, zoom > 0 else { return }
        // Points on the page for one point on screen, unless the note would be wider than the page.
        let unit = min(1 / zoom, page.width / Self.width)
        let height = min(contentHeight, page.height / unit)
        let size = CGSize(width: Self.width * unit, height: height * unit)
        let corner = Self.clamp(CGPoint(x: origin.x / 100 * page.width, y: origin.y / 100 * page.height), size: size, page: page)
        frame = CGRect(x: corner.x, y: page.height - corner.y - size.height, width: size.width, height: size.height)
        setBoundsSize(CGSize(width: Self.width, height: height))
        editor?.scroll.frame = textRect
        // Without a path the shadow is worked out from the layer's pixels on every frame.
        layer?.shadowPath = CGPath(roundedRect: CGRect(origin: .zero, size: frame.size), cornerWidth: 6 * unit, cornerHeight: 6 * unit, transform: nil)
        layer?.shadowRadius = 4 * unit
        window?.invalidateCursorRects(for: self)
        redraw()
    }

    /// Keeps the whole note on the page.
    static func clamp(_ corner: CGPoint, size: CGSize, page: CGSize) -> CGPoint {
        CGPoint(x: max(0, min(corner.x, page.width - size.width)), y: max(0, min(corner.y, page.height - size.height)))
    }

    private var closeRect: CGRect { CGRect(x: Self.width - 20, y: 0, width: 20, height: Self.headerHeight) }

    private var textRect: CGRect {
        CGRect(x: Self.inset, y: Self.headerHeight + 5, width: Self.width - 2 * Self.inset, height: bounds.height - Self.headerHeight - 5 - Self.inset)
    }

    private var contentHeight: CGFloat {
        var height: CGFloat
        if let textView = editor?.textView, let manager = textView.layoutManager, let container = textView.textContainer {
            manager.ensureLayout(for: container)
            height = max(manager.usedRect(for: container).height, manager.extraLineFragmentRect.maxY, 48)
        } else {
            height = NSAttributedString(string: text, attributes: Self.attributes)
                .boundingRect(with: CGSize(width: Self.width - 2 * Self.inset, height: .greatestFiniteMagnitude), options: Self.drawing).height
        }
        height = max(17, min(height, Self.maximumTextHeight))
        return ceil(height) + Self.headerHeight + 5 + Self.inset
    }

    private static let drawing: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading, .truncatesLastVisibleLine]
    private static let font = NSFont.systemFont(ofSize: 13)
    private static var attributes: [NSAttributedString.Key: Any] { [.font: font, .foregroundColor: NSColor.labelColor] }

    // MARK: Drawing

    private var isStale = true

    private func redraw() {
        isStale = true
        needsDisplay = true
    }

    // PDFKit asks for a redraw at each scroll step. Drawn once and kept, that costs nothing.
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard isStale, bounds.width > 0 else { return }
        isStale = false
        // Drawn into a bitmap at once: an NSImage would draw later, in the wrong light or dark mode.
        let scale = window?.backingScaleFactor ?? 2
        guard let context = CGContext(data: nil, width: Int(ceil(bounds.width * scale)), height: Int(ceil(bounds.height * scale)), bitsPerComponent: 8, bytesPerRow: 0, space: window?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        effectiveAppearance.performAsCurrentDrawingAppearance { paint() }
        NSGraphicsContext.restoreGraphicsState()
        layer?.contents = context.makeImage()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        redraw()
    }

    private func paint() {
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.textBackgroundColor.setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        NSColor.quaternaryLabelColor.setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight).fill(using: .sourceOver)
        NSGraphicsContext.restoreGraphicsState()
        let isFocused = isEditing || isActive || window?.firstResponder === self
        (isFocused ? NSColor.controlAccentColor : .tertiaryLabelColor).setStroke()
        shape.lineWidth = isFocused ? 1.5 : 1
        shape.stroke()

        let cross = NSBezierPath(), center = CGPoint(x: closeRect.midX, y: closeRect.midY)
        cross.move(to: CGPoint(x: center.x - 3, y: center.y - 3))
        cross.line(to: CGPoint(x: center.x + 3, y: center.y + 3))
        cross.move(to: CGPoint(x: center.x - 3, y: center.y + 3))
        cross.line(to: CGPoint(x: center.x + 3, y: center.y - 3))
        cross.lineWidth = 1.3
        cross.lineCapStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        cross.stroke()

        if !isEditing { NSAttributedString(string: text, attributes: Self.attributes).draw(with: textRect, options: Self.drawing) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    override func resetCursorRects() {
        addCursorRect(CGRect(x: 0, y: 0, width: bounds.width, height: Self.headerHeight), cursor: .openHand)
        if !isEditing { addCursorRect(CGRect(x: 0, y: Self.headerHeight, width: bounds.width, height: bounds.height - Self.headerHeight), cursor: .iBeam) }
        addCursorRect(closeRect, cursor: .arrow)
    }

    // MARK: Mouse

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let container = superview else { return }
        if !isEditing { window?.makeFirstResponder(self) }
        dragStart = (container.convert(event.locationInWindow, from: nil), CGPoint(x: frame.minX, y: container.bounds.height - frame.maxY))
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let container = superview, let dragStart else { return }
        let mouse = container.convert(event.locationInWindow, from: nil)
        let delta = CGPoint(x: mouse.x - dragStart.mouse.x, y: dragStart.mouse.y - mouse.y)
        if !didDrag {
            // Measured on screen, so a shaky click at low zoom is still a click.
            guard hypot(delta.x, delta.y) * zoom >= 3 else { return }
            didDrag = true
            isDragging = true
            alphaValue = 0.85
            NSCursor.closedHand.push()
        }
        let page = container.bounds.size
        let corner = Self.clamp(CGPoint(x: dragStart.origin.x + delta.x, y: dragStart.origin.y + delta.y), size: frame.size, page: page)
        origin = CGPoint(x: corner.x / page.width * 100, y: corner.y / page.height * 100)
        setFrameOrigin(CGPoint(x: corner.x, y: page.height - corner.y - frame.height))
    }

    override func mouseUp(with event: NSEvent) {
        defer { dragStart = nil }
        guard dragStart != nil else { return }
        if didDrag {
            endDrag()
            if !isDraft { actions.move(id, origin) }
            return
        }
        let point = convert(event.locationInWindow, from: nil)
        if closeRect.contains(point) { deleteNote() } else if !isEditing, point.y > Self.headerHeight { beginEditing() }
    }

    private func endDrag() {
        isDragging = false
        didDrag = false
        alphaValue = 1
        NSCursor.pop()
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.items = [
            ClosureMenuItem("Edit Note") { [weak self] in self?.beginEditing() },
            ClosureMenuItem("Delete Note") { [weak self] in self?.deleteNote() },
        ]
        return menu
    }

    // MARK: Keyboard

    override var acceptsFirstResponder: Bool { !isEditing }
    override func becomeFirstResponder() -> Bool { redraw(); return true }
    override func resignFirstResponder() -> Bool { redraw(); return true }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: beginEditing() // Return, Enter
        case 51, 117: deleteNote() // Delete, Forward Delete
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityValue() -> Any? { text }
    override func accessibilityPerformPress() -> Bool { beginEditing(); return true }

    // MARK: Editing

    func beginEditing() {
        guard !isEditing, let window else { return }
        isEditing = true
        let (scroll, textView) = makeEditor()
        editor = (scroll, textView)
        addSubview(scroll)
        place(zoom: zoom)
        window.makeFirstResponder(textView)
        textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
    }

    private func makeEditor() -> (NSScrollView, NSTextView) {
        // The height is measured with a layout manager, which the newer text system does not have.
        let textView = NoteTextView(usingTextLayoutManager: false)
        textView.frame = CGRect(x: 0, y: 0, width: Self.width - 2 * Self.inset, height: 17)
        textView.delegate = self
        textView.string = text
        textView.font = Self.font
        textView.textColor = .labelColor
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.size = CGSize(width: textView.frame.width, height: .greatestFiniteMagnitude)
        textView.maxSize = CGSize(width: textView.frame.width, height: .greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.setAccessibilityLabel("Note")
        textView.finish = { [weak self] saving in saving ? self?.commit() : self?.cancel() }

        // Sized before it takes the text view, which would otherwise grow with it and stop wrapping.
        let scroll = NSScrollView(frame: textView.frame)
        scroll.documentView = textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        return (scroll, textView)
    }

    /// Saves and closes the editor. An empty note is deleted.
    func commit() {
        guard let written = finishEditing() else { return }
        if written.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isDraft ? actions.discard(id) : actions.delete(id)
        } else {
            text = written
            place(zoom: zoom)
            actions.save(id, written)
        }
    }

    /// Closes the editor and keeps what was there before.
    func cancel() {
        guard finishEditing() != nil else { return }
        place(zoom: zoom)
        if isDraft { actions.discard(id) }
    }

    /// Returns the typed text, or nil when the editor was not open.
    private func finishEditing() -> String? {
        guard isEditing, let editor else { return nil }
        isEditing = false
        self.editor = nil
        let written = editor.textView.string
        let hadFocus = window?.firstResponder === editor.textView
        editingUndo.removeAllActions()
        if hadFocus { window?.makeFirstResponder(self) }
        // This can be running inside the text view's own callback.
        editor.scroll.isHidden = true
        DispatchQueue.main.async { editor.scroll.removeFromSuperview() }
        return written
    }

    private func deleteNote() {
        if isEditing { _ = finishEditing() }
        isDraft ? actions.discard(id) : actions.delete(id)
    }

    func textDidChange(_ notification: Notification) { place(zoom: zoom) }
    func textDidEndEditing(_ notification: Notification) { commit() }

    // Typing has its own history, so Undo in the note never reaches past it into other annotations.
    func undoManager(for view: NSTextView) -> UndoManager? { editingUndo }
}

private final class NoteTextView: NSTextView {
    var finish: (_ saving: Bool) -> Void = { _ in }

    override func cancelOperation(_ sender: Any?) { finish(false) }

    override func keyDown(with event: NSEvent) {
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        if isReturn, !event.modifierFlags.isDisjoint(with: [.command, .control]) { finish(true) } else { super.keyDown(with: event) }
    }

    // Command-Return arrives here first when it is not a menu shortcut.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.keyCode == 36, event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        finish(true)
        return true
    }
}
