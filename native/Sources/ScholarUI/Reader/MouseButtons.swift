import AppKit

/// Which mouse buttons are down now, whichever window they went down in.
@MainActor enum MouseButtons {
    /// Tests replace this: the hand on this Mac's mouse is not part of them.
    static var pressed: () -> Int = { NSEvent.pressedMouseButtons }
}
