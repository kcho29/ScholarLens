import AppKit

extension NSEvent {
    /// The key as shortcuts name it. With a Korean, Greek or Russian layout the F key types another letter, and Command
    /// is what brings the Latin one back.
    var shortcutCharacters: String {
        let typed = charactersIgnoringModifiers ?? ""
        guard let first = typed.unicodeScalars.first, !first.isASCII, !(0xF700...0xF8FF).contains(first.value) else { return typed }
        return characters(byApplyingModifiers: .command) ?? typed
    }
}
