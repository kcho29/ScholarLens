import AppKit

/// What a key press means to the reader. Plain keys are left alone while someone is typing.
enum ReaderShortcut: Equatable {
    case previousPage, nextPage, toggleFullScreen, escape
    case find, findNext, findPrevious
    case zoomIn, zoomOut, actualSize, fitWidth, fitPage
    case layout(PageLayout)
    case goToPage
    case navigator(NavigatorTab?)

    static func resolve(characters: String, modifiers: NSEvent.ModifierFlags, isTyping: Bool) -> ReaderShortcut? {
        let held = modifiers.intersection([.command, .shift, .option, .control])
        guard let key = characters.lowercased().unicodeScalars.first.map({ Int($0.value) }) else { return nil }
        let character = Character(UnicodeScalar(UInt32(key)) ?? " ")

        switch held {
        case [] where !isTyping, .shift where !isTyping && character == "f":
            switch key {
            case NSLeftArrowFunctionKey: return .previousPage
            case NSRightArrowFunctionKey: return .nextPage
            case 27: return .escape
            default: return character == "f" ? .toggleFullScreen : nil
            }
        case .command, [.command, .shift]:
            // Plus is Shift-= on many keyboards, so Shift is ignored for the zoom keys.
            switch character {
            case "=", "+": return .zoomIn
            case "-", "_": return .zoomOut
            case "g": return held.contains(.shift) ? .findPrevious : .findNext
            case "f" where held == .command: return .find
            case "0" where held == .command: return .actualSize
            case "9" where held == .command: return .fitWidth
            default: return nil
            }
        case [.command, .option]:
            switch character {
            case "g", "©": return .goToPage
            case "9": return .fitPage
            case "1": return .navigator(nil)
            case "2": return .navigator(.pages)
            case "3": return .navigator(.contents)
            default: return nil
            }
        case [.command, .control]:
            switch character {
            case "1": return .layout(.single)
            case "2": return .layout(.paired)
            case "3": return .layout(.book)
            default: return nil
            }
        default: return nil
        }
    }

    /// True when `responder` uses plain keys itself: text, sliders and web content.
    @MainActor static func isTyping(in responder: NSResponder?) -> Bool {
        if let text = responder as? NSText { return text.isEditable }
        return responder is NSTextInputClient && !(responder is ReaderPDFView) || responder is NSSlider || responder is NSSegmentedControl
    }
}

enum NavigatorTab: String, CaseIterable, Sendable { case contents, pages }
