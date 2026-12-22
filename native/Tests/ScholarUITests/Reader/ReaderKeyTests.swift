import AppKit
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor struct ReaderKeyTests {
    private func key(_ characters: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags = [], in window: NSWindow? = nil) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: window?.windowNumber ?? 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    /// With Korean chosen, the F key types ㄹ.
    @Test func otherAlphabetsKeepTheShortcuts() throws {
        #expect(try key("f", 3).shortcutCharacters == "f")
        #expect(try key("+", 24, [.command, .shift]).shortcutCharacters == "+")
        #expect(try key(String(UnicodeScalar(NSRightArrowFunctionKey)!), 124).shortcutCharacters.unicodeScalars.first?.value == UInt32(NSRightArrowFunctionKey))
        let korean = try key("ㄹ", 3)
        #expect(korean.shortcutCharacters == korean.characters(byApplyingModifiers: .command))
        #expect(korean.shortcutCharacters != "ㄹ")
    }

    /// SwiftUI can put a new view in the window before it takes the old one out.
    @Test func slidesKeepTheirKeysWhenAViewIsReplaced() async throws {
        let document = Document(name: "Deck.pptx", kind: .pptx)
        let session = ReaderSession(document: document, fileURL: try TestDeck.make([.init(title: "One"), .init(title: "Two")]), page: 1)
        let slides = SlidesController(session: session, model: AppModel(services: .stub()))
        await slides.open()
        let window = NSWindow(contentRect: .init(x: -9000, y: -9000, width: 200, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        slides.attach(to: window)
        slides.attach(to: window)
        slides.attach(to: nil)
        #expect(slides.handle(try key(String(UnicodeScalar(NSRightArrowFunctionKey)!), 124, [], in: window)))
        #expect(session.currentPage == 2)
        slides.close()
        #expect(!slides.handle(try key("f", 3, [], in: window)))
        window.close()
    }
}
