import AppKit
import SwiftUI

/// The document with the side panel beside it. It sets the widths itself, because `inspector` ends the app when the
/// window gets too narrow for the panel's ideal width, and its limits can be reached by dragging alone.
struct ReaderSplit<Content: View, Rail: View>: View {
    let showsRail: Bool
    /// What the reader chose. The panel is narrower while the window has no room for that.
    @Binding var railWidth: CGFloat
    @ViewBuilder let content: Content
    @ViewBuilder let rail: Rail

    var body: some View {
        GeometryReader { geometry in
            let width = RailWidth.fitting(railWidth, in: geometry.size.width)
            HStack(spacing: 0) {
                content
                    .frame(width: showsRail ? max(0, geometry.size.width - width - RailWidth.divider) : geometry.size.width)
                    .clipped()
                if showsRail {
                    RailDivider(width: width, available: geometry.size.width) { railWidth = $0 }
                        .frame(width: RailWidth.grip)
                        // Wider than the line it shows, so that it can be caught, and above both sides.
                        .padding(.horizontal, (RailWidth.divider - RailWidth.grip) / 2)
                        .zIndex(1)
                    rail.frame(width: width).clipped()
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
        }
    }
}

enum RailWidth {
    static let standard: CGFloat = 380
    static let range: ClosedRange<CGFloat> = 300...600
    static let divider: CGFloat = 1, grip: CGFloat = 9
    /// The document gives way to the panel only down to this.
    static let document: CGFloat = 260

    static func fitting(_ wanted: CGFloat, in total: CGFloat) -> CGFloat {
        let room = max(0, total - document - divider)
        // With no room for both, the document gives way: the panel's controls need their least width.
        return min(min(max(wanted, range.lowerBound), max(room, range.lowerBound)), range.upperBound, max(0, total))
    }
}

private struct RailDivider: NSViewRepresentable {
    let width: CGFloat
    let available: CGFloat
    let onChange: (CGFloat) -> Void

    func makeNSView(context: Context) -> RailDividerView { RailDividerView() }
    func updateNSView(_ view: RailDividerView, context: Context) {
        view.railWidth = width
        view.available = available
        view.onChange = onChange
    }
}

final class RailDividerView: NSView {
    var railWidth: CGFloat = 0
    var available: CGFloat = 0
    var onChange: ((CGFloat) -> Void)?
    private var grip: (x: CGFloat, width: CGFloat)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel("Side panel width")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used from a nib") }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        CGRect(x: bounds.midX - RailWidth.divider / 2, y: 0, width: RailWidth.divider, height: bounds.height).fill()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// Dragging it must not move the window.
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onChange?(RailWidth.standard) }
        grip = event.clickCount == 2 ? nil : (event.locationInWindow.x, railWidth)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let grip else { return }
        onChange?(RailWidth.fitting(grip.width + grip.x - event.locationInWindow.x, in: available))
    }

    override func mouseUp(with event: NSEvent) { grip = nil }

    override func accessibilityValue() -> Any? { Int(railWidth) }
    override func accessibilityPerformIncrement() -> Bool { step(20) }
    override func accessibilityPerformDecrement() -> Bool { step(-20) }
    private func step(_ change: CGFloat) -> Bool {
        onChange?(RailWidth.fitting(railWidth + change, in: available))
        return true
    }
}
