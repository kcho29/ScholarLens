import AppKit
import ScholarCore
import SwiftUI

/// The contents of the panel: a field, and the list it drives.
struct QuickOpenView: View {
    static let width: CGFloat = 640
    private static let maximumListHeight: CGFloat = 420
    /// With the field and a footnote.
    static let maximumHeight = maximumListHeight + 100

    let model: QuickOpenModel
    /// Told the height the contents need, now and whenever it changes.
    var onHeight: (CGFloat) -> Void = { _ in }
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Space.s) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                QuickOpenField(model: model)
            }
            .font(.screenTitle)
            .padding(.horizontal, Space.l)
            .frame(height: 58)

            Hairline()
            if model.hasNoMatches {
                Text("No results").foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, Space.l)
            }
            if !model.sections.isEmpty { list }

            if let footnote = model.footnote {
                Hairline()
                Text(footnote)
                    .font(.meta).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.l).padding(.vertical, Space.s)
            }
        }
        .frame(width: Self.width)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.raised)
        .readableText()
        .environment(model.app)
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(model.sections) { section in
                        Text(section.title)
                            .font(.smallButtonText).foregroundStyle(Color.secondaryText)
                            .padding(.horizontal, Space.m).padding(.top, Space.s).padding(.bottom, Space.xs)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(section.items) { item in
                            QuickOpenRow(item: item, projectName: projectName(of: item), isSelected: item.id == model.selectedID) { model.activate(item) }
                                .id(item.id)
                        }
                    }
                }
                .padding(Space.s)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, Self.maximumListHeight))
            .onChange(of: model.selectedID) { _, id in
                guard let id else { return }
                // The first row brings its heading along.
                if id == model.items.first?.id { proxy.scrollTo(id, anchor: .bottom) } else { proxy.scrollTo(id) }
            }
        }
    }

    private func projectName(of item: QuickOpenModel.Item) -> String? {
        switch item.target {
        case .document(let document), .passage(let document, _, _), .unsearchable(let document, _): model.projectName(of: document)
        default: nil
        }
    }
}

private struct QuickOpenRow: View {
    let item: QuickOpenModel.Item
    let projectName: String?
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: itemAlignment, spacing: 10) {
                Group {
                    if let document {
                        DocumentCover(document: document, width: 24)
                    } else {
                        Image(systemName: symbol).font(.system(size: 13, weight: .medium)).foregroundStyle(secondary)
                            .frame(width: 28, height: 28).background(Color.quietFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
                    }
                }
                .frame(width: 30, height: 32)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                        // The project gives way to a long title.
                        ViewThatFits(in: .horizontal) {
                            if let projectName {
                                HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                    title
                                    Text(projectName).foregroundStyle(secondary)
                                }
                                .lineLimit(1)
                            }
                            title.lineLimit(1).truncationMode(.middle)
                        }
                        Spacer(minLength: Space.s)
                        if let detail { Text(detail).foregroundStyle(secondary).monospacedDigit().lineLimit(1).fixedSize() }
                    }
                    if case .passage(_, _, let snippet) = item.target {
                        Text(stressed(snippet.text, snippet.matches, plain: secondary)).font(.meta).lineLimit(2)
                    }
                    if case .unsearchable(_, .unreadable(let message)) = item.target {
                        Text(message).font(.meta).foregroundStyle(secondary).lineLimit(2)
                    }
                }
            }
            .foregroundStyle(primary)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .contentShape(Rectangle())
            .background(isSelected ? Color.pressedFill : .clear, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var primary: Color { .primary }
    private var secondary: Color { .secondaryText }

    private var title: Text {
        item.matches.isEmpty ? Text(item.title) : Text(stressed(item.title, item.matches, plain: primary))
    }

    private func stressed(_ text: String, _ matches: [Range<String.Index>], plain: Color) -> AttributedString {
        var result = AttributedString()
        var position = text.startIndex
        func add(_ range: Range<String.Index>, isMatch: Bool) {
            var part = AttributedString(text[range])
            part.foregroundColor = isMatch ? primary : plain
            if isMatch { part.inlinePresentationIntent = .stronglyEmphasized }
            result += part
        }
        for match in matches where match.lowerBound >= position {
            add(position..<match.lowerBound, isMatch: false)
            add(match, isMatch: true)
            position = match.upperBound
        }
        add(position..<text.endIndex, isMatch: false)
        return result
    }

    private var symbol: String {
        switch item.target {
        case .document(let document), .passage(let document, _, _), .unsearchable(let document, _): document.kind.symbol
        case .project(let project): project.folderPath == nil ? "folder" : "externaldrive"
        case .command(let command): command.symbol
        case .showAllUnsearchable: "ellipsis"
        }
    }

    /// One line sits beside the middle of its icon; longer ones start level with it.
    private var itemAlignment: VerticalAlignment {
        switch item.target {
        case .passage, .unsearchable: .top
        default: .center
        }
    }

    private var document: Document? {
        switch item.target {
        case .document(let document), .passage(let document, _, _), .unsearchable(let document, _): document
        default: nil
        }
    }

    private var detail: String? {
        switch item.target {
        case .command(let command): command.shortcut?.label
        case .passage(let document, let page, _):
            switch document.kind {
            case .pdf: "Page \(page)"
            case .pptx: "Slide \(page)"
            default: nil
            }
        case .unsearchable(_, .noText): "No text"
        case .unsearchable(_, .unreadable): "Could not be read"
        default: nil
        }
    }
}

/// An AppKit field, because it reports arrows, Return and Escape only after an input method has finished with them.
struct QuickOpenField: NSViewRepresentable {
    let model: QuickOpenModel

    func makeCoordinator() -> Coordinator { Coordinator(model: model) }

    func makeNSView(context: Context) -> NSTextField {
        let field = ComposingTextField()
        field.onChange = { [model] in model.query = $0 }
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .text(17)
        field.placeholderString = "Find documents, text and commands"
        // The cell is what VoiceOver reads.
        field.cell?.setAccessibilityLabel("Quick open")
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        // Replacing the text during a composition would end it.
        let editor = field.currentEditor() as? NSTextView
        if editor?.hasMarkedText() != true, (editor?.string ?? field.stringValue) != model.query { field.stringValue = model.query }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        private let model: QuickOpenModel
        init(model: QuickOpenModel) { self.model = model }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            if textView.hasMarkedText() {
                // Return first accepts the composition; the arrows and Escape belong to the input method.
                guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
                textView.unmarkText()
                model.query = textView.string
                return true
            }
            switch command {
            case #selector(NSResponder.moveUp(_:)): model.moveSelection(by: -1)
            case #selector(NSResponder.moveDown(_:)): model.moveSelection(by: 1)
            case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): model.moveSelection(by: -8)
            case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): model.moveSelection(by: 8)
            case #selector(NSResponder.moveToBeginningOfDocument(_:)), #selector(NSResponder.scrollToBeginningOfDocument(_:)): model.moveSelection(by: -.max / 2)
            case #selector(NSResponder.moveToEndOfDocument(_:)), #selector(NSResponder.scrollToEndOfDocument(_:)): model.moveSelection(by: .max / 2)
            case #selector(NSResponder.insertNewline(_:)): model.activateSelection()
            case #selector(NSResponder.cancelOperation(_:)): model.dismiss()
            // Tab would leave the only field.
            case #selector(NSResponder.insertTab(_:)), #selector(NSResponder.insertBacktab(_:)): break
            default: return false
            }
            announceSelection(from: control, after: command)
            return true
        }

        /// Focus stays in the field, so VoiceOver has to be told what the arrows reached.
        private func announceSelection(from control: NSControl, after command: Selector) {
            guard NSWorkspace.shared.isVoiceOverEnabled, command != #selector(NSResponder.insertNewline(_:)), let item = model.selectedItem, let window = control.window else { return }
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [.announcement: item.title, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }
}

/// Reports every change, also to text that an input method is still composing, so Korean and Japanese search while
/// typing too. The delegate only hears of finished text.
private final class ComposingTextField: NSTextField {
    var onChange: (String) -> Void = { _ in }
    private var observer: (any NSObjectProtocol)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = NotificationCenter.default.addObserver(forName: NSTextStorage.didProcessEditingNotification, object: (currentEditor() as? NSTextView)?.textStorage, queue: nil) { [weak self] _ in
            // The storage is still being edited, so read it a moment later.
            Task { @MainActor in self?.reportChange() }
        }
        return true
    }

    override func textDidEndEditing(_ notification: Notification) {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        super.textDidEndEditing(notification)
    }

    override func textDidChange(_ notification: Notification) {
        super.textDidChange(notification)
        reportChange()
    }

    private func reportChange() {
        if let editor = currentEditor() { onChange(editor.string) }
    }
}
