import AppKit
import ScholarCore

/// What a reader can do with selected text, in any viewer.
public enum SelectionAction: Hashable, Sendable {
    case highlight(HighlightColor)
    case comment(String)
    case define
    /// With the reader's own question, or nil for a general explanation.
    case explain(String?)
    case crossReference
    case copy
}

/// The action that needs typing before it can run.
public enum SelectionInput: Hashable, Sendable { case comment, explain }

/// The same actions as context menu items.
@MainActor
public enum SelectionActionsMenu {
    public static func items(perform: @escaping @MainActor (SelectionAction) -> Void, requestInput: @escaping @MainActor (SelectionInput) -> Void) -> [NSMenuItem] {
        let highlight = NSMenuItem(title: "Highlight", action: nil, keyEquivalent: "")
        highlight.submenu = colorMenu(selected: nil) { perform(.highlight($0)) }
        return [
            highlight,
            ClosureMenuItem("Add Comment…") { requestInput(.comment) },
            .separator(),
            ClosureMenuItem("Define") { perform(.define) },
            ClosureMenuItem("Explain") { perform(.explain(nil)) },
            ClosureMenuItem("Explain with Question…") { requestInput(.explain) },
            ClosureMenuItem("Cross-Reference") { perform(.crossReference) },
        ]
    }

    static func colorMenu(selected: HighlightColor?, choose: @escaping @MainActor (HighlightColor) -> Void) -> NSMenu {
        let menu = NSMenu()
        for color in HighlightColor.allCases {
            let item = ClosureMenuItem(color.label) { choose(color) }
            item.state = color == selected ? .on : .off
            item.image = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
                HighlightPalette.fill(color).setFill()
                NSBezierPath(ovalIn: rect).fill()
                return true
            }
            menu.addItem(item)
        }
        return menu
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let run: @MainActor () -> Void

    init(_ title: String, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(choose), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used from a nib") }

    @objc private func choose() {
        let run = run
        MainActor.assumeIsolated { run() }
    }
}
