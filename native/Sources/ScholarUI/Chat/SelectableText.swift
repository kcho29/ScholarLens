import AppKit
import SwiftUI

/// What text inside a chat can ask the surrounding view to do.
struct ChatActions {
    var openPage: ((Int) -> Void)?
    var quote: ((String) -> Void)?
    /// For links that name their document.
    var openDocumentPage: ((String, Int) -> Void)?
}

extension EnvironmentValues {
    @Entry var chatActions = ChatActions()
    @Entry var chatSelection: ChatSelection?
    /// Width available to messages, for tables, code and formulas that scroll sideways.
    @Entry var messageWidth: CGFloat?
}

/// The text selected in a transcript. Only one message holds a selection at a time.
@MainActor @Observable
final class ChatSelection {
    private(set) var text: String?
    /// In the coordinates of `anchor`.
    private(set) var rect = CGRect.zero
    @ObservationIgnored weak var anchor: NSView?
    @ObservationIgnored private weak var owner: ChatTextView?

    func update(from view: ChatTextView) {
        let selected = view.selectedCopyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !selected.isEmpty else {
            if owner === view { hide() }
            return
        }
        if let owner, owner !== view {
            self.owner = nil
            owner.setSelectedRange(NSRange(location: 0, length: 0))
        }
        owner = view
        if let anchor, let window = view.window, window === anchor.window {
            rect = view.convert(view.selectionBounds, to: anchor)
        }
        text = selected
    }

    /// Hides the quote button and leaves the text selected.
    func hide() { if text != nil { text = nil } }

    func clear() {
        owner?.setSelectedRange(NSRange(location: 0, length: 0))
        owner = nil
        hide()
    }
}

/// Text that can be selected across paragraphs, with formulas, page links and quoting. Growing text
/// is appended, so earlier paragraphs are not laid out again and keep their selection.
struct SelectableText: NSViewRepresentable {
    var parts: [NSAttributedString]
    /// Reports only the width it uses, for text inside a bubble.
    var hugsWidth = false
    var wraps = true

    func makeNSView(context: Context) -> ChatTextView { ChatTextView.make() }

    func updateNSView(_ view: ChatTextView, context: Context) {
        view.actions = context.environment.chatActions
        view.selection = context.environment.chatSelection
        view.openAddress = { [openURL = context.environment.openURL] in openURL($0) }
        view.show(parts)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ChatTextView, context: Context) -> CGSize? {
        let width = wraps ? proposal.width.flatMap { $0.isFinite ? max($0, 1) : nil } : nil
        let used = nsView.measure(width: width, hugging: hugsWidth)
        return CGSize(width: hugsWidth ? used.width : width ?? used.width, height: used.height)
    }
}

final class ChatTextView: NSTextView, NSTextViewDelegate {
    var actions = ChatActions()
    weak var selection: ChatSelection?
    var openAddress: (URL) -> Void = { _ in }
    private var parts: [NSAttributedString] = []
    private var measured: (width: CGFloat?, size: CGSize)?
    private var isMeasuring = false

    static func make() -> ChatTextView {
        let storage = NSTextStorage(), layout = ChatLayoutManager(), container = NSTextContainer(size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        container.lineFragmentPadding = 0
        let view = ChatTextView(frame: .zero, textContainer: container)
        view.ownedStorage = storage
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.delegate = view
        view.displaysLinkToolTips = false
        view.linkTextAttributes = [.foregroundColor: NSColor.linkText, .cursor: NSCursor.pointingHand]
        view.setContentHuggingPriority(.required, for: .vertical)
        return view
    }

    /// The text system does not keep its storage alive when views are assembled by hand.
    private var ownedStorage: NSTextStorage?

    // MARK: Content

    func show(_ new: [NSAttributedString]) {
        guard let storage = textStorage else { return }
        var same = 0
        while same < min(parts.count, new.count), parts[same] === new[same] { same += 1 }
        guard same < max(parts.count, new.count) else { return }

        if same == parts.count - 1, new.count == parts.count, Self.appends(new[same], to: parts[same]) {
            // The usual case while streaming: the last paragraph grew.
            let added = NSRange(location: parts[same].length, length: new[same].length - parts[same].length)
            storage.append(new[same].attributedSubstring(from: added))
        } else {
            // Each part after the first is preceded by a paragraph break.
            let kept = parts[..<same].reduce(0) { $0 + $1.length } + max(0, same - 1)
            let tail = NSMutableAttributedString()
            for index in same..<max(same, new.count) {
                if index > 0 {
                    let previous = new[index - 1]
                    let attributes = previous.length > 0 ? previous.attributes(at: previous.length - 1, effectiveRange: nil).filter { [.font, .paragraphStyle, .quoteBars].contains($0.key) } : [:]
                    tail.append(NSAttributedString(string: "\n", attributes: attributes))
                }
                tail.append(new[index])
            }
            storage.replaceCharacters(in: NSRange(location: kept, length: storage.length - kept), with: tail)
        }
        parts = new
        measured = nil
        needsDisplay = true
    }

    private static func appends(_ new: NSAttributedString, to old: NSAttributedString) -> Bool {
        guard old.length > 0, new.length > old.length, new.string.hasPrefix(old.string) else { return false }
        return new.attributedSubstring(from: NSRange(location: 0, length: old.length)).isEqual(to: old)
    }

    func measure(width: CGFloat?, hugging: Bool = false) -> CGSize {
        if let measured, measured.width == width { return measured.size }
        guard let layoutManager, let textContainer else { return .zero }
        // A new container size makes the text view set its frame again, which must not measure in turn.
        isMeasuring = true
        defer { isMeasuring = false }
        let target = width ?? 100_000
        if textContainer.size.width != target { textContainer.size.width = target }
        layoutManager.ensureLayout(for: textContainer)
        let used = layoutManager.usedRect(for: textContainer)
        // A table ends in a line break, which adds an empty line below it.
        let bottom = layoutManager.extraLineFragmentTextContainer == nil ? used.maxY : min(used.maxY, layoutManager.extraLineFragmentRect.minY)
        var right = target
        if hugging || width == nil {
            // The used rectangle covers the whole container, so ask each line.
            right = 0
            layoutManager.enumerateLineFragments(forGlyphRange: layoutManager.glyphRange(for: textContainer)) { _, _, _, glyphs, _ in
                let line = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
                let last = layoutManager.boundingRect(forGlyphRange: NSRange(location: NSMaxRange(glyphs) - 1, length: 1), in: textContainer)
                let isBreak = layoutManager.textStorage.map { storage in
                    let index = layoutManager.characterIndexForGlyph(at: NSMaxRange(glyphs) - 1)
                    return index < storage.length && [0x0A, 0x2028].contains((storage.string as NSString).character(at: index))
                } ?? false
                right = max(right, isBreak ? last.minX : line.maxX)
            }
        }
        let size = CGSize(width: min(target, right.rounded(.up)), height: bottom.rounded(.up))
        measured = (width, size)
        // SwiftUI may only have wondered, and keep the frame as it is.
        needsLayout = true
        return size
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        fitFrame()
    }

    override func layout() {
        super.layout()
        fitFrame()
    }

    /// The last size asked about is not always the one given.
    private func fitFrame() {
        let width = frame.width
        guard !isMeasuring, width > 0, let measured else { return }
        let fits = measured.width.map { abs($0 - width) < 1 } ?? true
        if !fits, abs(measured.size.width - width) >= 1 { _ = measure(width: width, hugging: true) }
    }

    // MARK: Selection

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        if !stillSelecting { selection?.update(from: self) }
    }

    var selectedCopyText: String {
        let range = selectedRange()
        guard range.length > 0, let storage = textStorage, NSMaxRange(range) <= storage.length else { return "" }
        return storage.attributedSubstring(from: range).copyText
    }

    var selectionBounds: CGRect {
        guard let layoutManager, let textContainer else { return .zero }
        return layoutManager.boundingRect(forGlyphRange: layoutManager.glyphRange(forCharacterRange: selectedRange(), actualCharacterRange: nil), in: textContainer)
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        pboard.setString(selectedCopyText, forType: .string)
    }

    override func accessibilityValue() -> String? { textStorage?.copyText }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        if selectedRange().length > 0 {
            if actions.quote != nil {
                menu.addItem(withTitle: "Quote in reply", action: #selector(quoteSelection), keyEquivalent: "").target = self
            }
            menu.addItem(withTitle: "Copy", action: #selector(copy(_:)), keyEquivalent: "").target = self
        } else if let url = link(at: event), LinkFinder.page(url) == nil {
            let item = menu.addItem(withTitle: "Copy link", action: #selector(copyLink), keyEquivalent: "")
            item.target = self
            item.representedObject = url.absoluteString
        }
        // Without items of its own, the message underneath offers its menu.
        return menu.items.isEmpty ? superview?.menu(for: event) : menu
    }

    private func link(at event: NSEvent) -> URL? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let index = layoutManager.characterIndex(for: convert(event.locationInWindow, from: nil), in: textContainer, fractionOfDistanceBetweenInsertionPoints: nil)
        return index < storage.length ? storage.attribute(.link, at: index, effectiveRange: nil) as? URL : nil
    }

    @objc private func quoteSelection() {
        let text = selectedCopyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        actions.quote?(text)
        selection?.clear()
    }

    @objc private func copyLink(_ item: NSMenuItem) {
        guard let address = item.representedObject as? String else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address, forType: .string)
    }

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        guard let url = link as? URL else { return true }
        if let page = LinkFinder.page(url) {
            if let document = LinkFinder.document(url) { actions.openDocumentPage?(document, page) } else { actions.openPage?(page) }
        } else if let url = LinkFinder.webURL(url.absoluteString) {
            openAddress(url)
        }
        return true
    }
}

/// Draws quotation bars, and what lies behind inline code and page links.
final class ChatLayoutManager: NSLayoutManager {
    override func drawBackground(forGlyphRange glyphs: NSRange, at origin: NSPoint) {
        if let textStorage, let container = textContainers.first {
            let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            // A page link is a way into the paper, so it looks like something to press.
            NSColor.selectionTint.setFill()
            textStorage.enumerateAttribute(.link, in: characters) { value, range, _ in
                guard let url = value as? URL, url.scheme == LinkFinder.pageScheme else { return }
                fill(range, of: textStorage, in: container, at: origin)
            }
            NSColor.quietFill.setFill()
            textStorage.enumerateAttribute(.inlineCode, in: characters) { value, range, _ in
                if value != nil { fill(range, of: textStorage, in: container, at: origin) }
            }
            NSColor.faintMark.setFill()
            textStorage.enumerateAttribute(.quoteBars, in: characters) { value, range, _ in
                guard let bars = value as? [CGFloat] else { return }
                enumerateLineFragments(forGlyphRange: glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { line, used, _, lineGlyphs, _ in
                    let start = self.characterIndexForGlyph(at: lineGlyphs.location)
                    let before = start > 0 ? textStorage.attribute(.quoteBars, at: start - 1, effectiveRange: nil) as? [CGFloat] : nil
                    for bar in bars {
                        // Bridge the gap above a paragraph only when the quotation was already open.
                        let top = before?.contains(bar) == true ? line.minY : used.minY
                        NSRect(x: origin.x + bar, y: origin.y + top, width: QuoteBar.width, height: line.maxY - top).fill()
                    }
                }
            }
        }
        super.drawBackground(forGlyphRange: glyphs, at: origin)
    }

    /// Rounded boxes behind some characters, one for each line they are on.
    private func fill(_ range: NSRange, of textStorage: NSTextStorage, in container: NSTextContainer, at origin: NSPoint) {
        let font = textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont ?? MarkdownStyle.code
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, lineGlyphs, _ in
            let part = NSIntersectionRange(glyphs, lineGlyphs)
            guard part.length > 0 else { return }
            var rect = self.boundingRect(forGlyphRange: part, in: container)
            let baseline = line.minY + self.location(forGlyphAt: part.location).y
            rect.origin.y = baseline - font.ascender - 1
            rect.size.height = font.ascender - font.descender + 2
            NSBezierPath(roundedRect: rect.insetBy(dx: -2, dy: 0).offsetBy(dx: origin.x, dy: origin.y), xRadius: Radius.inner, yRadius: Radius.inner).fill()
        }
    }
}
