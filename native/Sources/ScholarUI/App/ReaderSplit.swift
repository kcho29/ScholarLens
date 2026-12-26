import AppKit
import SwiftUI

/// Keep the document view alive through every resize and panel change. Rebuilding the viewer loses the scroll position.
struct ReaderSplit<Content: View, Rail: View>: View {
    let showsRail: Bool
    @Binding var railWidth: CGFloat
    @ViewBuilder let content: Content
    @ViewBuilder let rail: Rail

    var body: some View {
        GeometryReader { geometry in
            let total = geometry.size.width
            let width = RailWidth.fitting(railWidth, in: total)
            HStack(spacing: 0) {
                content.frame(width: showsRail ? max(0, total - width - Shell.divider) : total)
                if showsRail {
                    PanelDivider(side: .rail, width: width, reset: RailWidth.standard) { wanted in
                        railWidth = RailWidth.fitting(wanted, in: total)
                    }
                    .resizeTarget()
                    rail.frame(width: width).transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .frame(width: total, height: geometry.size.height, alignment: .leading)
        }
    }
}

enum RailWidth {
    static let standard: CGFloat = 344
    static let range: ClosedRange<CGFloat> = 300...600
    /// Reserve close to a page at actual size even when the rail is dragged all the way left.
    static let document: CGFloat = 600
    static let threeColumnMinimum = SidebarWidth.range.lowerBound + document + range.lowerBound + 2 * Shell.divider + Shell.gap

    static func fitting(_ wanted: CGFloat, in total: CGFloat) -> CGFloat {
        let room = max(range.lowerBound, total - document - Shell.divider)
        return min(max(wanted, range.lowerBound), range.upperBound, room, max(0, total))
    }
}

/// A one-point rule with a wider hit area. Both sides provide the same cursor, double click, and VoiceOver actions.
struct PanelDivider: NSViewRepresentable {
    enum Side { case sidebar, rail }
    let side: Side
    let width: CGFloat
    let reset: CGFloat
    let onChange: (CGFloat) -> Void

    func resizeTarget() -> some View {
        frame(width: Shell.grip)
            .padding(.horizontal, (Shell.divider - Shell.grip) / 2)
            .zIndex(1)
    }

    func makeNSView(context: Context) -> PanelDividerView { PanelDividerView(frame: .zero) }

    func updateNSView(_ view: PanelDividerView, context: Context) {
        view.side = side
        view.setAccessibilityLabel(side == .sidebar ? "Sidebar width" : "Side panel width")
        view.panelWidth = width
        view.standard = reset
        view.onChange = onChange
    }
}

final class PanelDividerView: NSView {
    var side = PanelDivider.Side.rail
    var panelWidth: CGFloat = 0
    var standard: CGFloat = 0
    var onChange: ((CGFloat) -> Void)?
    private var grip: (x: CGFloat, width: CGFloat)?
    private var isHovering = false
    private var tracker: NSTrackingArea?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracker { removeTrackingArea(tracker) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracker = area
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { isHovering = false; needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        guard isHovering || grip != nil else { return }
        NSColor.controlBorder.setFill()
        let pill = CGRect(x: bounds.midX - 1.5, y: bounds.midY - 18, width: 3, height: 36)
        NSBezierPath(roundedRect: pill, xRadius: 1.5, yRadius: 1.5).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onChange?(standard) }
        grip = event.clickCount == 2 ? nil : (event.locationInWindow.x, panelWidth)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip else { return }
        let delta = event.locationInWindow.x - grip.x
        onChange?(grip.width + (side == .sidebar ? delta : -delta))
    }

    override func mouseUp(with event: NSEvent) { grip = nil }

    override func accessibilityValue() -> Any? { Int(panelWidth) }
    override func accessibilityPerformIncrement() -> Bool { step(20) }
    override func accessibilityPerformDecrement() -> Bool { step(-20) }
    private func step(_ change: CGFloat) -> Bool {
        onChange?(panelWidth + change)
        return true
    }
}
