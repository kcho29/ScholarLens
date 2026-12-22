import AppKit
import SwiftUI

/// Text on a slide or in its notes. It can be selected and copied, and shows find matches.
struct SlideTextView: NSViewRepresentable {
    let text: NSAttributedString
    let highlights: SlidesController.Highlights
    let label: String

    func makeNSView(context: Context) -> SlideNSTextView { SlideNSTextView.make() }

    func updateNSView(_ view: SlideNSTextView, context: Context) {
        view.setAccessibilityLabel(label)
        view.show(text, highlights: highlights)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SlideNSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return CGSize(width: width, height: proposal.height ?? SlideText.height(of: text, width: width))
    }
}

final class SlideNSTextView: NSTextView {
    private var highlights = SlidesController.Highlights()
    /// A text view built from its parts does not keep them.
    private var ownedStorage: NSTextStorage?

    /// The same text system that measured the layout, so that lines break in the same places.
    static func make() -> SlideNSTextView {
        let (storage, _, container) = SlideText.textKit(for: NSAttributedString(), width: 100)
        container.widthTracksTextView = true
        let view = SlideNSTextView(frame: .zero, textContainer: container)
        view.ownedStorage = storage
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        return view
    }

    func show(_ text: NSAttributedString, highlights: SlidesController.Highlights) {
        guard let textStorage, let layoutManager else { return }
        let isNewText = !textStorage.isEqual(to: text)
        if isNewText { textStorage.setAttributedString(text) }
        guard isNewText || highlights != self.highlights else { return }
        let hasMoved = highlights.current != nil && (isNewText || highlights.current != self.highlights.current)
        self.highlights = highlights
        let whole = NSRange(location: 0, length: textStorage.length)
        layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: whole)
        layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: whole)
        for range in highlights.ranges where NSMaxRange(range) <= whole.length {
            let color: NSColor = range == highlights.current ? .systemOrange.withAlphaComponent(0.85) : .systemYellow.withAlphaComponent(0.4)
            layoutManager.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range)
            // White on orange is hard to read.
            if range == highlights.current { layoutManager.addTemporaryAttribute(.foregroundColor, value: NSColor.black, forCharacterRange: range) }
        }
        // Once this view has its place in the scroll view.
        if hasMoved { Task { [weak self] in self?.revealCurrentMatch() } }
    }

    private func revealCurrentMatch() {
        guard let range = highlights.current, NSMaxRange(range) <= string.utf16.count, let layoutManager, let textContainer else { return }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        scrollToVisible(layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer).insetBy(dx: -20, dy: -40))
    }
}

/// Tells the controller which window it is in.
struct SlidesWindowReader: NSViewRepresentable {
    let onChange: (NSWindow?) -> Void

    final class Probe: NSView {
        var onChange: ((NSWindow?) -> Void)?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onChange?(window)
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Probe {
        let view = Probe()
        view.onChange = onChange
        return view
    }
    func updateNSView(_ view: Probe, context: Context) {}
}
