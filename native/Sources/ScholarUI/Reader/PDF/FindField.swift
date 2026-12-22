import AppKit
import SwiftUI

/// The find bar's text field. SwiftUI's own sometimes says it has the keyboard when the window never gave it,
/// so that what is typed goes nowhere, or into the page number.
struct FindField: NSViewRepresentable {
    @Binding var text: String
    /// Changes each time the field should take the keyboard. What is in it is then selected.
    let focusRequest: Int
    let onNext: () -> Void
    let onPrevious: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.placeholderString = "Find in document"
        // VoiceOver reads the cell.
        field.cell?.setAccessibilityLabel("Find in document")
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .preferredFont(forTextStyle: .body)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.lineBreakMode = .byClipping
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.delegate = context.coordinator
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        // Setting the text it already has would end a composition.
        if field.stringValue != text { field.stringValue = text }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            field.wantsKeyboard = true
        }
    }

    final class Field: NSTextField {
        var wantsKeyboard = false { didSet { takeKeyboard() } }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeKeyboard()
        }

        private func takeKeyboard() {
            guard wantsKeyboard, window != nil else { return }
            // After the update that shows the bar.
            DispatchQueue.main.async { [weak self] in
                guard let self, wantsKeyboard, window != nil else { return }
                wantsKeyboard = false
                selectText(nil)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FindField
        var focusRequest: Int?

        init(_ parent: FindField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(NSResponder.insertNewline(_:)):
                NSApp.currentEvent?.modifierFlags.contains(.shift) == true ? parent.onPrevious() : parent.onNext()
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            default: return false
            }
            return true
        }
    }
}
