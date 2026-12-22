import ScholarCore
import SwiftUI

/// Floats `SelectionActionsView` over a viewer, next to the selection.
@MainActor
public final class SelectionActionsPresenter {
    private weak var host: NSView?
    private let perform: (SelectionAction) -> Void
    private let state = SelectionActionsState()
    private var bar: SelectionActionsBar?
    private var selection: [CGRect] = []

    public var isVisible: Bool { bar?.isHidden == false }
    var barView: NSView? { bar }

    /// Runs when the reader closes the bar with Escape.
    public var onDismiss: () -> Void = {}

    /// `perform` runs after the bar closes.
    public init(host: NSView, perform: @escaping (SelectionAction) -> Void) {
        self.host = host
        self.perform = perform
    }

    /// `selection` is one rectangle per line, in the host's coordinates.
    public func show(for selection: [CGRect], input: SelectionInput? = nil) {
        guard let host else { return }
        state.input = input
        state.text = ""
        let bar = bar ?? makeBar(in: host)
        self.bar = bar
        bar.isHidden = false
        move(to: selection)
    }

    /// Follows the selection while the page scrolls or zooms.
    public func move(to selection: [CGRect]) {
        self.selection = selection
        place()
    }

    public func hide() {
        guard let bar, !bar.isHidden else { return }
        let hadFocus = (bar.window?.firstResponder as? NSView)?.isDescendant(of: bar) == true
        bar.isHidden = true
        state.input = nil
        state.text = ""
        if hadFocus, let host { host.window?.makeFirstResponder(host) }
    }

    public func remove() {
        hide()
        bar?.removeFromSuperview()
        bar = nil
    }

    private func makeBar(in host: NSView) -> SelectionActionsBar {
        let view = SelectionActionsView(state: state) { [weak self] action in
            self?.hide()
            self?.perform(action)
        } dismiss: { [weak self] in
            self?.hide()
            self?.onDismiss()
        }
        let bar = SelectionActionsBar(rootView: view)
        bar.sizeChanged = { [weak self] in self?.place() }
        host.addSubview(bar)
        return bar
    }

    private func place() {
        guard let host, let bar, isVisible else { return }
        let bounds = host.bounds
        let compact = bounds.width < 500
        if state.isCompact != compact { state.isCompact = compact }
        func flipped(_ rect: CGRect) -> CGRect {
            host.isFlipped ? rect : CGRect(x: rect.minX, y: bounds.height - rect.maxY, width: rect.width, height: rect.height)
        }
        let local = bounds.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
        let lines = selection.map { flipped($0.offsetBy(dx: -bounds.minX, dy: -bounds.minY)) }
        let frame = SelectionActionsPlacement.frame(size: bar.fittingSize, selection: lines, bounds: local)
        bar.frame = flipped(frame).offsetBy(dx: bounds.minX, dy: bounds.minY)
    }
}

/// Where the bar goes, with the origin at the top left.
enum SelectionActionsPlacement {
    static let gap: CGFloat = 8

    /// Below the selection, else above it, else beside it. Always inside `bounds`; covers the
    /// selection only when the selection leaves no free space, and then as little as possible.
    static func frame(size: CGSize, selection: [CGRect], bounds: CGRect) -> CGRect {
        let area = bounds.insetBy(dx: gap, dy: gap)
        let visible = selection.map { $0.intersection(bounds) }.filter { !$0.isEmpty }
        guard let first = visible.first else { return clamp(CGRect(origin: area.origin, size: size), to: area) }
        let all = visible.dropFirst().reduce(first) { $0.union($1) }

        let candidates = [
            CGPoint(x: all.midX - size.width / 2, y: all.maxY + gap),
            CGPoint(x: all.midX - size.width / 2, y: all.minY - gap - size.height),
            CGPoint(x: all.maxX + gap, y: all.midY - size.height / 2),
            CGPoint(x: all.minX - gap - size.width, y: all.midY - size.height / 2),
        ].map { clamp(CGRect(origin: $0, size: size), to: area) }

        func covered(_ frame: CGRect) -> CGFloat {
            visible.reduce(0) { total, line in
                let overlap = frame.intersection(line)
                return total + (overlap.isNull ? 0 : overlap.width * overlap.height)
            }
        }
        return candidates.first { covered($0) == 0 } ?? candidates.min { covered($0) < covered($1) }!
    }

    private static func clamp(_ frame: CGRect, to area: CGRect) -> CGRect {
        var frame = frame
        frame.origin.x = max(area.minX, min(frame.minX, area.maxX - frame.width))
        frame.origin.y = max(area.minY, min(frame.minY, area.maxY - frame.height))
        return frame
    }
}

extension NSApplication {
    /// True while an input method holds text that is not final.
    var isComposingText: Bool {
        ((currentEvent?.window ?? keyWindow)?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }
}

final class SelectionActionsBar: NSHostingView<SelectionActionsView> {
    var sizeChanged: () -> Void = {}
    private var isUpdateScheduled = false

    required init(rootView: SelectionActionsView) {
        super.init(rootView: rootView)
        sizingOptions = [.intrinsicContentSize]
        autoresizingMask = []
        wantsLayer = true
        let shadow = NSShadow()
        shadow.shadowColor = .black.withAlphaComponent(0.22)
        shadow.shadowBlurRadius = 10
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        self.shadow = shadow
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    // Clicks on the bar act at once, even when the window was in the background.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // The viewer underneath must not see clicks on the bar's padding: they would clear the selection.
    override func mouseDown(with event: NSEvent) {}
    override func menu(for event: NSEvent) -> NSMenu? { nil }

    // Shortcuts, Escape above all, belong to the input method until the syllable is finished.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        NSApp.isComposingText ? false : super.performKeyEquivalent(with: event)
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        guard !isUpdateScheduled else { return }
        isUpdateScheduled = true
        // Reading the new size during SwiftUI's own layout pass would recurse.
        DispatchQueue.main.async { [weak self] in
            self?.isUpdateScheduled = false
            self?.sizeChanged()
        }
    }
}
