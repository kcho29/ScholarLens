import AppKit
import ScholarCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        @Bindable var editor = app.settingsEditor
        TabView(selection: $editor.tab) {
            Tab("General", systemImage: "gearshape", value: SettingsEditor.Tab.general) { GeneralSettings() }
            Tab("Models", systemImage: "cpu", value: SettingsEditor.Tab.models) { ModelSettings() }
            Tab("Library", systemImage: "books.vertical", value: SettingsEditor.Tab.library) { LibrarySettings() }
        }
        .frame(width: 580, height: 580)
        .background(WindowObserver(onActivate: refresh, onLeave: editor.commit))
        .onChange(of: editor.tab) { editor.commit() }
        .onDisappear { editor.commit() }
        .preferredColorScheme(app.settings.appearance.colorScheme)
        .task {
            if !app.isLoaded { await app.load() }
            editor.start()
            await app.modelManager.start()
        }
    }

    /// Models may have been added or removed in another app.
    private func refresh() {
        Task { await app.modelManager.refresh() }
    }
}

/// Reports when the window becomes active, and when it stops being active or closes.
/// `onDisappear` alone misses switching to another window.
struct WindowObserver: NSViewRepresentable {
    var onActivate: () -> Void
    var onLeave: () -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.onActivate = onActivate
        view.onLeave = onLeave
    }

    final class Watcher: NSView {
        var onActivate: () -> Void = {}
        var onLeave: () -> Void = {}

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let newWindow else { return onLeave() }
            center.addObserver(self, selector: #selector(activated), name: NSWindow.didBecomeKeyNotification, object: newWindow)
            center.addObserver(self, selector: #selector(left), name: NSWindow.didResignKeyNotification, object: newWindow)
            center.addObserver(self, selector: #selector(left), name: NSWindow.willCloseNotification, object: newWindow)
        }

        @objc private func activated() { onActivate() }
        @objc private func left() { onLeave() }
    }
}

/// Small secondary text under a control.
struct Caption: View {
    let text: String
    var isError = false
    init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }

    var body: some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(isError ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
