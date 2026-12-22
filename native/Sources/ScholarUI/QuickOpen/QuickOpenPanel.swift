import AppKit
import SwiftUI

/// "Quick open…" for a menu, with Command-K.
struct QuickOpenMenuItem: View {
    let app: AppModel

    var body: some View {
        Button("Quick open…") { app.quickOpen.toggle() }
            .keyboardShortcut("k")
            .disabled(!app.isLoaded)
    }
}

extension View {
    /// Lets Command-K open the panel over this window. Attach once, at the root, inside the app and library environments.
    func quickOpen() -> some View { modifier(QuickOpenHost()) }
}

private struct QuickOpenHost: ViewModifier {
    @Environment(AppModel.self) private var app
    @Environment(LibraryModel.self) private var library
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content
            .background { QuickOpenPresenter(model: app.quickOpen, isPresented: app.quickOpen.isPresented) }
            .quickOpenCommands { AppQuickCommands.all(app: app, library: library) { openSettings() } }
            .onAppear {
                app.quickOpen.recentDocuments = { library.recentDocuments }
                app.quickOpen.openProject = { project in
                    app.closeReader()
                    library.scope = .project(project.id)
                }
            }
    }
}

/// Shows the panel above the window this view is in.
private struct QuickOpenPresenter: NSViewRepresentable {
    let model: QuickOpenModel
    let isPresented: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // After this update: showing a window makes SwiftUI update again.
        let coordinator = context.coordinator, isPresented = isPresented
        Task { isPresented ? coordinator.show(over: view.window) : coordinator.hide() }
    }

    static func dismantleNSView(_ view: NSView, coordinator: QuickOpenPanelController) { coordinator.hide() }

    func makeCoordinator() -> QuickOpenPanelController { QuickOpenPanelController(model: model) }
}

@MainActor
final class QuickOpenPanelController: NSObject, NSWindowDelegate {
    private let model: QuickOpenModel
    private(set) var panel: QuickOpenPanel?

    init(model: QuickOpenModel) { self.model = model }

    /// Tests keep the panel off the screen with `isVisible`.
    func show(over parent: NSWindow?, isVisible: Bool = true) {
        guard panel == nil, model.isPresented else { return }
        guard let parent, parent.attachedSheet == nil else {
            // A dialog is waiting for an answer.
            NSSound.beep()
            model.dismiss()
            return
        }
        let panel = QuickOpenPanel(model: model)
        panel.delegate = self
        panel.place(over: parent)
        self.panel = panel
        parent.addChildWindow(panel, ordered: .above)
        if isVisible { panel.makeKeyAndOrderFront(nil) }
    }

    func hide() {
        guard let panel else { return }
        self.panel = nil
        panel.delegate = nil
        let parent = panel.parent
        parent?.removeChildWindow(panel)
        // Not when another window or app was clicked: that one keeps the keyboard.
        if panel.isKeyWindow { parent?.makeKey() }
        panel.close()
    }

    func windowDidResignKey(_ notification: Notification) { model.dismiss() }
}

final class QuickOpenPanel: NSPanel {

    init(model: QuickOpenModel) {
        super.init(contentRect: CGRect(x: 0, y: 0, width: QuickOpenView.width, height: 120), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: true)
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { standardWindowButton(button)?.isHidden = true }
        title = "Quick open"
        isReleasedWhenClosed = false
        animationBehavior = .none
        let host = NSHostingView(rootView: QuickOpenView(model: model) { [weak self] in self?.fit($0) })
        host.sizingOptions = []
        host.safeAreaRegions = []
        contentView = host
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    /// A little above the middle, where the list has room to grow down.
    func place(over parent: NSWindow) {
        let frame = parent.frame
        contentView?.layoutSubtreeIfNeeded()
        var top = frame.maxY - max(80, frame.height * 0.16)
        if let screen = parent.screen?.visibleFrame { top = min(max(top, screen.minY + QuickOpenView.maximumHeight), screen.maxY) }
        setFrameTopLeftPoint(CGPoint(x: (frame.midX - QuickOpenView.width / 2).rounded(), y: top.rounded()))
        initialFirstResponder = contentView?.firstTextField
    }

    /// The list changes height as you type. The field stays where it is.
    private func fit(_ height: CGFloat) {
        let height = height.rounded(.up)
        guard height > 0, height != frame.height else { return }
        setFrame(CGRect(x: frame.minX, y: frame.maxY - height, width: QuickOpenView.width, height: height), display: true)
    }

    /// The menus would take these for the document list behind the panel.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let editing: Set<UInt16> = [51, 117, 123, 124, 125, 126]  // delete, forward delete, arrows
        if event.modifierFlags.contains(.command), editing.contains(event.keyCode), let editor = firstResponder as? NSTextView {
            editor.keyDown(with: event)
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

extension NSView {
    fileprivate var firstTextField: NSTextField? { (self as? NSTextField) ?? subviews.lazy.compactMap(\.firstTextField).first }
}
