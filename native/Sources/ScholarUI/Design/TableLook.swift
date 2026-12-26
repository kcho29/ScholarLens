import AppKit
import SwiftUI

/// What SwiftUI's table does not offer: the row under the pointer answers to it. Put it behind the table.
struct TableLook: NSViewRepresentable {
    func makeNSView(context: Context) -> TableLookView { TableLookView() }
    func updateNSView(_ view: TableLookView, context: Context) { view.refresh() }
}

final class TableLookView: NSView {
    private weak var table: NSTableView?
    private var tracking: NSTrackingArea?
    /// Lies on the table, so scrolling moves it along at no cost.
    private let highlight = CALayer()
    private var hovered = -1

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh()
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { release() }
    }

    func refresh() {
        // The table joins the window after this view does.
        DispatchQueue.main.async { [weak self] in self?.attach() }
    }

    private func attach() {
        guard window != nil else { return }
        if table?.window == nil { release() }
        if table == nil, let found = findTable() {
            table = found
            highlight.actions = ["position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "backgroundColor": NSNull()]
            highlight.cornerCurve = .continuous
            highlight.cornerRadius = Radius.control
            // Over the rows, which AppKit adds and removes as it likes. The fill is see-through.
            highlight.zPosition = 1000
            highlight.isHidden = true
            found.wantsLayer = true
            found.layer?.addSublayer(highlight)
            let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
            found.addTrackingArea(area)
            tracking = area
        }
        // The rows may have changed under the pointer.
        show(row: -1)
    }

    private func release() {
        if let tracking { table?.removeTrackingArea(tracking) }
        highlight.removeFromSuperlayer()
        tracking = nil
        table = nil
        hovered = -1
    }

    /// The table that covers the same place as this view.
    private func findTable() -> NSTableView? {
        func tables(in view: NSView) -> [NSTableView] { (view as? NSTableView).map { [$0] } ?? view.subviews.flatMap(tables) }
        var parent = superview
        while let view = parent {
            if let table = tables(in: view).first(where: { $0.tableColumns.count > 1 }) { return table }
            parent = view.superview
        }
        return nil
    }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { show(row: -1) }
    override func mouseMoved(with event: NSEvent) {
        guard let table else { return }
        show(row: table.row(at: table.convert(event.locationInWindow, from: nil)))
    }

    func show(row: Int) {
        guard let table, row != hovered else { return }
        hovered = row
        guard row >= 0, row < table.numberOfRows, !table.selectedRowIndexes.contains(row) else { return highlight.isHidden = true }
        // As wide as the system's own mark of a selected row.
        highlight.frame = table.rect(ofRow: row).insetBy(dx: 10, dy: 0)
        table.effectiveAppearance.performAsCurrentDrawingAppearance { highlight.backgroundColor = NSColor.hoverFill.cgColor }
        highlight.isHidden = false
    }
}
