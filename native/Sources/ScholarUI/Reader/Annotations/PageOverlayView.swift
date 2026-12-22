import PDFKit
import ScholarCore

/// Everything drawn over one page. PDFKit places it on the page, in points and turned with the
/// page, so scrolling and zooming move it without redrawing.
final class PageOverlayView: NSView {
    private(set) weak var page: PDFPage?
    let displayBox: PDFDisplayBox
    private(set) var content = PageAnnotations()
    private(set) var activeID: String?
    private(set) var notes: [String: NoteView] = [:]

    var isPlacingNote = false { didSet { if oldValue != isPlacingNote { window?.invalidateCursorRects(for: self) } } }
    var placeNote: @MainActor (_ percent: CGPoint) -> Void = { _ in }
    var contextMenu: @MainActor (_ event: NSEvent) -> NSMenu? = { _ in nil }
    var activate: @MainActor (_ id: String) -> Void = { _ in }

    private let marks = MarksView()
    private let badges = BadgesView()
    /// Upright even on a turned page, so notes stay readable.
    private let noteLayer = NSView()
    private var noteActions: NoteView.Actions
    private var zoom: CGFloat
    private var toolTips: [NSView.ToolTipTag: String] = [:]

    init(page: PDFPage, displayBox: PDFDisplayBox, zoom: CGFloat, noteActions: NoteView.Actions) {
        self.page = page
        self.displayBox = displayBox
        self.zoom = zoom
        self.noteActions = noteActions
        super.init(frame: .zero)
        wantsLayer = true
        autoresizesSubviews = false
        marks.wantsLayer = true
        marks.layer?.compositingFilter = "multiplyBlendMode"
        marks.layerContentsRedrawPolicy = .onSetNeedsDisplay
        badges.layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(marks)
        addSubview(badges)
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
        let box = page.bounds(for: displayBox).intersection(media)
        return box.isEmpty ? media : box
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func layout() {
        super.layout()
        guard let page else { return }
        marks.frame = bounds
        badges.frame = bounds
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
        let shapes = content.marks.map { mark in
            MarkShape(
                id: mark.id,
                rects: mark.rects.map { geometry.pageRect(from: $0).offsetBy(dx: -origin.x, dy: -origin.y) },
                badge: mark.showsNoteBadge ? Self.badgeRect(for: mark, geometry: geometry).offsetBy(dx: -origin.x, dy: -origin.y) : nil,
                fill: mark.fill(active: mark.id == activeID),
                isActive: mark.id == activeID
            )
        }
        marks.shapes = shapes
        // Hovering shows the whole passage, as in the web app.
        removeAllToolTips()
        toolTips = [:]
        for (shape, mark) in zip(shapes, content.marks) where !mark.passage.isEmpty {
            for rect in shape.rects { toolTips[addToolTip(rect, owner: self, userData: nil)] = mark.passage }
        }
        badges.shapes = shapes.filter { $0.badge != nil || $0.isActive }
        badges.pageRotation = CGFloat(geometry.rotation)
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

    /// AppKit asks the owner for a tooltip's text by this selector.
    @objc func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        toolTips[tag] ?? ""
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

/// Highlights only. Its layer multiplies with the page, which keeps black text black.
private final class MarksView: NSView {
    var shapes: [MarkShape] = [] { didSet { if oldValue != shapes { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        // Overlapping highlights darken, so both stay visible.
        context.setBlendMode(.multiply)
        for shape in shapes where shape.rects.contains(where: { $0.intersects(dirtyRect) }) {
            context.addPath(shape.path)
            context.setFillColor(shape.fill.cgColor)
            context.fillPath()
        }
    }
}

/// Comment marks and the outline of the open annotation, drawn normally on top.
private final class BadgesView: NSView {
    var shapes: [MarkShape] = [] { didSet { if oldValue != shapes { needsDisplay = true } } }
    var pageRotation: CGFloat = 0

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for shape in shapes where shape.isActive {
            context.setStrokeColor(HighlightPalette.outline(shape.fill).cgColor)
            context.setLineWidth(1)
            for rect in shape.rects { context.stroke(rect) }
        }
        for shape in shapes {
            guard let badge = shape.badge, badge.intersects(dirtyRect) else { continue }
            let color = HighlightPalette.outline(shape.fill)
            let configuration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular).applying(.init(paletteColors: [color]))
            guard let symbol = NSImage(systemSymbolName: "text.bubble.fill", accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { continue }
            NSGraphicsContext.saveGraphicsState()
            context.translateBy(x: badge.midX, y: badge.midY)
            context.rotate(by: pageRotation * .pi / 180)
            symbol.draw(in: CGRect(x: -badge.width / 2, y: -badge.height / 2, width: badge.width, height: badge.height))
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
