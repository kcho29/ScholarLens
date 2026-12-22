import AppKit
import SwiftUI

/// The field under a transcript. Bind `text` to `Conversation.draft` and `quote` to
/// `ReaderSession.pendingQuote`.
public struct ComposerView: View {
    @Binding private var text: String
    @Binding private var quote: String?
    private let placeholder: String
    private let isAnswering: Bool
    private let isEnabled: Bool
    private let onSend: (String) -> Void
    private let onStop: () -> Void
    @State private var isFocused = false

    /// - Parameters:
    ///   - isEnabled: False while the chat cannot take questions yet. Say why in `placeholder`.
    ///   - onSend: Gets the trimmed message with the quote in front. The field is already empty.
    public init(
        text: Binding<String>, quote: Binding<String?> = .constant(nil), placeholder: String, isAnswering: Bool, isEnabled: Bool = true,
        onSend: @escaping (String) -> Void, onStop: @escaping () -> Void
    ) {
        _text = text
        _quote = quote
        self.placeholder = placeholder
        self.isAnswering = isAnswering
        self.isEnabled = isEnabled
        self.onSend = onSend
        self.onStop = onStop
    }

    /// The message to send, or nil when there is nothing to say.
    static func message(text: String, quote: String?) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = (quote ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let quoted = quote.isEmpty ? "" : quote.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
        let message = [quoted, text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return message.isEmpty ? nil : message
    }

    private var canSend: Bool { isEnabled && !isAnswering && Self.message(text: text, quote: quote) != nil }

    private func send() {
        guard canSend, let message = Self.message(text: text, quote: quote) else { return }
        text = ""
        quote = nil
        onSend(message)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            if let quote {
                HStack(alignment: .top, spacing: Space.s) {
                    Text(quote)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .padding(.leading, 10)
                        .overlay(alignment: .leading) { Rectangle().fill(.tertiary).frame(width: 2.5) }
                        .accessibilityLabel("Quote: \(quote)")
                    Spacer(minLength: 0)
                    Button { self.quote = nil } label: {
                        Label("Remove quote", systemImage: "xmark").labelStyle(.iconOnly).frame(width: 16, height: 16).contentShape(.rect)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove quote")
                }
            }
            HStack(alignment: .bottom, spacing: Space.s) {
                ComposerField(text: $text, isFocused: $isFocused, isEnabled: isEnabled, label: placeholder, focusRequest: quote, onReturn: send)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(placeholder).foregroundStyle(.secondary).lineLimit(1).allowsHitTesting(false).accessibilityHidden(true)
                        }
                    }
                    .padding(.vertical, 4)
                if isAnswering {
                    Button(action: onStop) { Label("Stop", systemImage: "stop.circle.fill").labelStyle(.iconOnly).font(.system(size: 24)) }
                        .keyboardShortcut(".", modifiers: .command)
                        .help("Stop answering (⌘.)")
                        .menuAction(.stopAnswering, run: onStop)
                } else {
                    Button(action: send) { Label("Send", systemImage: "arrow.up.circle.fill").labelStyle(.iconOnly).font(.system(size: 24)) }
                        .foregroundStyle(canSend ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.tertiary))
                        .disabled(!canSend)
                        .help("Send (Return). Shift-Return adds a line.")
                }
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, Space.m)
        .padding(.trailing, 7)
        .padding(.vertical, 7)
        .background(Color(nsColor: .textBackgroundColor), in: .rect(cornerRadius: 12, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(isFocused ? AnyShapeStyle(Color.brand.opacity(0.7)) : AnyShapeStyle(.primary.opacity(0.16))) }
        .shadow(color: .black.opacity(0.06), radius: 4, y: 1)
        .padding(Space.m)
    }
}

/// A text field that grows to eight lines and then scrolls.
struct ComposerField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var isEnabled: Bool
    var label: String
    /// Takes the keyboard when this changes to something, so a reply can be typed after quoting.
    var focusRequest: String?
    var onReturn: () -> Void

    static let maximumLines: CGFloat = 8

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        let view = ComposerTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = MarkdownStyle.body
        view.textColor = .labelColor
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = [.width]
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        // Questions often contain code and LaTeX, which these would alter.
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isContinuousSpellCheckingEnabled = true
        view.onFocus = { [coordinator = context.coordinator] in coordinator.focusChanged($0) }
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? ComposerTextView else { return }
        let coordinator = context.coordinator
        coordinator.parent = self
        view.setAccessibilityLabel(label)
        if view.isEditable != isEnabled {
            view.isEditable = isEnabled
            view.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        }
        // Only a change made elsewhere is written back. Echoing the reader's own typing would end an
        // unfinished Korean or Japanese composition.
        if text != coordinator.reported {
            coordinator.reported = text
            if view.hasMarkedText() {
                view.inputContext?.discardMarkedText()
                view.unmarkText()
            }
            view.string = text
            view.undoManager?.removeAllActions(withTarget: view)
            if let storage = view.textStorage { view.undoManager?.removeAllActions(withTarget: storage) }
        }
        if let focusRequest, focusRequest != coordinator.focusRequest {
            Task { view.window?.makeFirstResponder(view) }
        }
        coordinator.focusRequest = focusRequest
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        guard let view = nsView.documentView as? ComposerTextView, let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: view.height(forWidth: width, maximumLines: Self.maximumLines))
    }

    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerField
        /// The text both sides last agreed on.
        var reported = ""
        var focusRequest: String?

        init(_ parent: ComposerField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            reported = view.string
            parent.text = view.string
            view.scrollRangeToVisible(view.selectedRange())
        }

        func focusChanged(_ isFocused: Bool) {
            Task { if parent.isFocused != isFocused { parent.isFocused = isFocused } }
        }

        func textView(_ view: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            // While a syllable is being composed, Return belongs to the input method.
            if view.hasMarkedText() { return false }
            if (view as? ComposerTextView)?.isShiftDown == true {
                view.insertNewlineIgnoringFieldEditor(nil)
            } else {
                parent.onReturn()
            }
            return true
        }
    }
}

final class ComposerTextView: NSTextView {
    var onFocus: (Bool) -> Void = { _ in }
    private(set) var isShiftDown = false

    override func keyDown(with event: NSEvent) {
        isShiftDown = event.modifierFlags.contains(.shift)
        super.keyDown(with: event)
        isShiftDown = false
    }

    override func becomeFirstResponder() -> Bool {
        let became = super.becomeFirstResponder()
        if became { onFocus(true) }
        return became
    }

    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { onFocus(false) }
        return resigned
    }

    func height(forWidth width: CGFloat, maximumLines: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer, let font else { return 16 }
        if textContainer.size.width != width { textContainer.size = NSSize(width: width, height: .greatestFiniteMagnitude) }
        layoutManager.ensureLayout(for: textContainer)
        let line = layoutManager.defaultLineHeight(for: font)
        let used = max(layoutManager.usedRect(for: textContainer).height, line)
        return min(used, line * maximumLines).rounded(.up)
    }
}
