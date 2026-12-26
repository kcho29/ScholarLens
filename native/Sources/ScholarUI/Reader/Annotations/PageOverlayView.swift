import PDFKit
import ScholarCore

/// Everything drawn over one page. PDFKit places it on the page, in points and turned with the
/// page, so scrolling and zooming move it without redrawing.
final class PageOverlayView: NSView {
    private(set) weak var page: PDFPage?
    /// Read live: the reader's margin crop switches to another box.
    private let displayBox: @MainActor () -> PDFDisplayBox
    private var laidOut: (box: CGRect, rotation: Int)?
    private(set) var content = PageAnnotations()
    private(set) var activeID: String?
    private(set) var notes: [String: NoteView] = [:]

    var isPlacingNote = false { didSet { if oldValue != isPlacingNote { window?.invalidateCursorRects(for: self) } } }
    var placeNote: @MainActor (_ percent: CGPoint) -> Void = { _ in }
    var contextMenu: @MainActor (_ event: NSEvent) -> NSMenu? = { _ in nil }
    var activate: @MainActor (_ id: String) -> Void = { _ in }

    private let marks = MarksView()
    private(set) var shapes: [MarkShape] = []
    /// Upright even on a turned page, so notes stay readable.
    private let noteLayer = NSView()
    private var noteActions: NoteView.Actions
    private var zoom: CGFloat
    private(set) var hovered: (id: String, passage: String)?

    init(page: PDFPage, displayBox: @escaping @MainActor () -> PDFDisplayBox, zoom: CGFloat, noteActions: NoteView.Actions) {
        self.page = page
        self.displayBox = displayBox
        self.zoom = zoom
        self.noteActions = noteActions
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        addSubview(marks)
        addSubview(noteLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    // MARK: Content

    func show(_ content: PageAnnotations, activeID: String?) {
        let marksChanged = content.marks != self.content.marks || isActiveMark(activeID) != isActiveMark(self.activeID)
        self.content = content
        self.activeID = activeID
        if marksChanged { redrawMarks() }
        updateNotes()
    }

    private func isActiveMark(_ id: String?) -> String? {
        content.marks.contains { $0.id == id } ? id : nil
    }

    private func updateNotes() {
        let saved = Set(content.notes.map(\.id))
        for (id, note) in notes where !saved.contains(id) && !note.isDraft {
            // Clear first: removing an open editor ends editing, which must not save a deleted note.
            notes[id] = nil
            note.removeFromSuperview()
        }
        for annotation in content.notes {
            let origin = CGPoint(x: annotation.frame?.x ?? 0, y: annotation.frame?.y ?? 0)
            let note = notes[annotation.id] ?? addNoteView(id: annotation.id, text: annotation.note, origin: origin, isDraft: false)
            note.markSaved()
            note.update(text: annotation.note, origin: origin)
            note.isActive = annotation.id == activeID
            if !note.isDragging { note.place(zoom: zoom) }
        }
    }

    private func addNoteView(id: String, text: String, origin: CGPoint, isDraft: Bool) -> NoteView {
        let note = NoteView(id: id, text: text, origin: origin, isDraft: isDraft, actions: noteActions)
        notes[id] = note
        noteLayer.addSubview(note)
        note.place(zoom: zoom)
        return note
    }

    func beginDraft(id: String, at origin: CGPoint) {
        addNoteView(id: id, text: "", origin: origin, isDraft: true).beginEditing()
    }

    func discardDraft(_ id: String) {
        guard let note = notes[id], note.isDraft else { return }
        notes[id] = nil
        // Called from inside the text view's own callbacks.
        DispatchQueue.main.async { note.removeFromSuperview() }
    }

    func commitEditing() { notes.values.forEach { $0.commit() } }

    func setZoom(_ zoom: CGFloat) {
        guard zoom != self.zoom else { return }
        self.zoom = zoom
        for note in notes.values { note.place(zoom: zoom) }
    }

    // MARK: Geometry

    /// This view's bounds cover the displayed box; stored percentages refer to the crop box.
    private var shownBox: CGRect {
        guard let page else { return .zero }
        let media = page.bounds(for: .mediaBox)
        let box = page.bounds(for: displayBox()).intersection(media)
        return box.isEmpty ? media : box
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        syncPageBackground()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        syncPageBackground()
    }

    private var isDarkPaper: Bool {
        var ancestor = superview
        while let current = ancestor {
            if let readerView = current as? ReaderPDFView { return readerView.isDarkPaper }
            ancestor = current.superview
        }
        return LookMode(effectiveAppearance).isDark
    }

    func syncPageBackground() {
        let dark = isDarkPaper
        DarkPaper.apply(toPageView: superview, isDark: dark)
        marks.setDarkPaper(dark)
    }

    /// The page's box or rotation can change while the view keeps its size.
    func syncGeometry() {
        if let page, let laidOut, laidOut.box != shownBox || laidOut.rotation != page.rotation { layOut() }
    }

    override func layout() {
        super.layout()
        layOut()
    }

    private func layOut() {
        guard let page else { return }
        laidOut = (shownBox, page.rotation)
        marks.frame = bounds
        let geometry = AnnotationGeometry(page: page)
        let size = geometry.displaySize
        // The bottom left corner of the page as shown, in this view.
        let corner = geometry.pagePoint(fromPercent: CGPoint(x: 0, y: 100))
        noteLayer.frameRotation = 0
        noteLayer.frame = CGRect(origin: .zero, size: size)
        noteLayer.setFrameOrigin(CGPoint(x: corner.x - shownBox.minX, y: corner.y - shownBox.minY))
        noteLayer.frameRotation = CGFloat(geometry.rotation)
        for note in notes.values where !note.isDragging { note.place(zoom: zoom) }
        redrawMarks()
    }

    private func redrawMarks() {
        guard let page else { return }
        let geometry = AnnotationGeometry(page: page), origin = shownBox.origin
        let new = content.marks.map { mark in
            MarkShape(
                id: mark.id,
                rects: mark.rects.map { geometry.pageRect(from: $0).offsetBy(dx: -origin.x, dy: -origin.y) },
                badge: mark.showsNoteBadge ? Self.badgeRect(for: mark, geometry: geometry).offsetBy(dx: -origin.x, dy: -origin.y) : nil,
                fill: mark.fill(active: mark.id == activeID),
                isActive: mark.id == activeID
            )
        }
        guard new != shapes else { return }
        shapes = new
        marks.show(new, pageRotation: CGFloat(geometry.rotation))
        hover(nil)
    }

    private static let badgeSize: CGFloat = 12

    /// Just above the end of the first line.
    private static func badgeRect(for mark: HighlightMark, geometry: AnnotationGeometry) -> CGRect {
        guard let line = mark.rects.first else { return .null }
        let size = geometry.displaySize
        let corner = CGPoint(x: min((line.x + line.width) / 100 * size.width, size.width - badgeSize), y: max(0, line.y / 100 * size.height - badgeSize * 0.75))
        return geometry.pageRect(from: PercentRect(x: corner.x / size.width * 100, y: corner.y / size.height * 100, width: badgeSize / size.width * 100, height: badgeSize / size.height * 100))
    }

    /// Everything under a point, the most specific passage first.
    func markIDs(at percent: CGPoint) -> [String] {
        guard let page else { return [] }
        let geometry = AnnotationGeometry(page: page)
        let point = geometry.pagePoint(fromPercent: percent)
        let hits = content.marks.enumerated().filter { _, mark in
            mark.rects.contains { $0.contains(percent) } || (mark.showsNoteBadge && Self.badgeRect(for: mark, geometry: geometry).contains(point))
        }
        return hits.sorted { a, b in
            let (p, q) = (a.element.rects.reduce(0) { $0 + $1.area }, b.element.rects.reduce(0) { $0 + $1.area })
            return p == q ? a.offset > b.offset : p < q
        }.map(\.element.id)
    }

    // MARK: Events

    /// Notes take their own events. Everything else falls through to the PDF view, so text under a
    /// highlight can still be selected and links still work.
    override func hitTest(_ point: NSPoint) -> NSView? {
        if let hit = super.hitTest(point), hit.isDescendant(of: noteLayer), hit !== noteLayer { return hit }
        guard frame.contains(point) || bounds.contains(convert(point, from: superview)) else { return nil }
        if isPlacingNote { return self }
        guard let event = NSApp.currentEvent else { return nil }
        let isMenuClick = event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
        return isMenuClick ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        guard isPlacingNote, let page else { return super.mouseDown(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        placeNote(AnnotationGeometry(page: page).percentPoint(from: CGPoint(x: point.x + shownBox.minX, y: point.y + shownBox.minY)))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isPlacingNote }

    override func menu(for event: NSEvent) -> NSMenu? { contextMenu(event) }

    override func resetCursorRects() {
        if isPlacingNote { addCursorRect(bounds, cursor: .crosshair) }
    }

    // Hovering shows the whole passage, as in the web app. Only the passage under the pointer gets
    // a tooltip: registering hundreds of areas per page makes scrolling stutter.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self && $0.options.contains(.mouseMoved) }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        hover(shapes.last { shape in shape.rects.contains { $0.contains(point) } })
    }

    private func hover(_ shape: MarkShape?) {
        guard shape?.id != hovered?.id else { return }
        removeAllToolTips()
        hovered = nil
        guard let shape, let passage = content.marks.first(where: { $0.id == shape.id })?.passage, !passage.isEmpty else { return }
        hovered = (shape.id, passage)
        for rect in shape.rects { addToolTip(rect, owner: self, userData: nil) }
    }

    /// AppKit asks the owner for a tooltip's text by this selector.
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        hovered?.passage ?? ""
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { false }

    override func accessibilityChildren() -> [Any]? {
        guard let page else { return nil }
        let geometry = AnnotationGeometry(page: page), origin = shownBox.origin
        let elements = content.marks.compactMap { mark -> NSAccessibilityElement? in
            guard let first = mark.rects.first else { return nil }
            let element = MarkAccessibilityElement()
            element.setAccessibilityRole(.button)
            element.setAccessibilityLabel(mark.label)
            element.setAccessibilityParent(self)
            let rect = geometry.pageRect(from: mark.rects.dropFirst().reduce(first) { $0.union($1) })
            element.setAccessibilityFrameInParentSpace(rect.offsetBy(dx: -origin.x, dy: -origin.y))
            element.press = { [weak self] in self?.activate(mark.id) }
            return element
        }
        return elements + notes.values.sorted { $0.frame.maxY > $1.frame.maxY }
    }
}

private final class MarkAccessibilityElement: NSAccessibilityElement {
    var press: @MainActor () -> Void = {}
    override func accessibilityPerformPress() -> Bool {
        let press = press
        MainActor.assumeIsolated { press() }
        return true
    }
}

struct MarkShape: Equatable {
    var id: String
    var rects: [CGRect]
    var badge: CGRect?
    var fill: NSColor
    var isActive: Bool

    /// One path per annotation, so lines that touch do not darken each other.
    var path: CGPath {
        let path = CGMutablePath()
        for rect in rects {
            let radius = min(1.5, rect.width / 2, rect.height / 2)
            path.addRoundedRect(in: rect, cornerWidth: radius, cornerHeight: radius)
        }
        return path
    }
}

/// Highlights, comment marks and the outline of the open annotation, as shape layers. PDFKit
/// redraws every view on the page at each scroll step, but layers are left alone, stay sharp at
/// any zoom and need no bitmaps.
private final class MarksView: NSView {
    private var lastShapes: [MarkShape] = []
    private var lastRotation: CGFloat = 0
    private var darkPaperOverride: Bool?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    func setDarkPaper(_ isDark: Bool) {
        guard darkPaperOverride != isDark else { return }
        darkPaperOverride = isDark
        if !lastShapes.isEmpty { show(lastShapes, pageRotation: lastRotation) }
    }

    func show(_ shapes: [MarkShape], pageRotation: CGFloat) {
        lastShapes = shapes
        lastRotation = pageRotation
        layer?.sublayers = highlights(shapes) + badges(shapes, pageRotation: pageRotation) + outlines(shapes)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if !lastShapes.isEmpty { show(lastShapes, pageRotation: lastRotation) }
    }

    /// One layer per colour, multiplied on light paper or screened gently on dark paper so text stays readable.
    private func highlights(_ shapes: [MarkShape]) -> [CALayer] {
        var groups: [(fill: NSColor, path: CGMutablePath, boxes: [CGRect])] = []
        for shape in shapes {
            guard let first = shape.rects.first else { continue }
            let box = shape.rects.dropFirst().reduce(first) { $0.union($1) }
            if let index = groups.firstIndex(where: { group in group.fill == shape.fill && !group.boxes.contains { $0.intersects(box) } }) {
                groups[index].path.addPath(shape.path)
                groups[index].boxes.append(box)
            } else {
                let path = CGMutablePath()
                path.addPath(shape.path)
                groups.append((shape.fill, path, [box]))
            }
        }
        let isDark = darkPaperOverride ?? LookMode(effectiveAppearance).isDark
        return groups.map { group in
            let layer = CAShapeLayer()
            layer.path = group.path
            layer.fillColor = group.fill.cgColor
            if isDark {
                layer.compositingFilter = "screenBlendMode"
                layer.opacity = 0.36
            } else {
                layer.compositingFilter = "multiplyBlendMode"
            }
            return layer
        }
    }

    private func badges(_ shapes: [MarkShape], pageRotation: CGFloat) -> [CALayer] {
        var paths: [NSColor: CGMutablePath] = [:]
        for shape in shapes {
            guard let badge = shape.badge else { continue }
            let place = CGAffineTransform(translationX: badge.midX, y: badge.midY).rotated(by: pageRotation * .pi / 180)
            let color = HighlightPalette.outline(shape.fill), path = paths[color] ?? CGMutablePath()
            path.addPath(Self.bubble, transform: place)
            paths[color] = path
        }
        return paths.map { color, path in
            let layer = CAShapeLayer()
            layer.path = path
            layer.fillColor = color.cgColor
            return layer
        }
    }

    private func outlines(_ shapes: [MarkShape]) -> [CALayer] {
        shapes.filter(\.isActive).map { shape in
            let layer = CAShapeLayer()
            layer.path = shape.path
            layer.fillColor = nil
            layer.strokeColor = HighlightPalette.outline(shape.fill).cgColor
            layer.lineWidth = 1
            return layer
        }
    }

    /// A speech bubble centred on the origin.
    private static let bubble: CGPath = {
        let path = CGMutablePath()
        path.addRoundedRect(in: CGRect(x: -5, y: -2.5, width: 10, height: 7.5), cornerWidth: 2, cornerHeight: 2)
        path.move(to: CGPoint(x: -3, y: -2.5))
        path.addLine(to: CGPoint(x: -3, y: -5))
        path.addLine(to: CGPoint(x: 0, y: -2.5))
        path.closeSubpath()
        return path
    }()
}
