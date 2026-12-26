import AppKit
import ScholarCore
import SwiftUI

struct SettingsView: View {
    /// Tests ask for more, to see a whole form at once.
    var height: CGFloat?
    @Environment(AppModel.self) private var app

    private static func height(of tab: SettingsEditor.Tab) -> CGFloat {
        switch tab {
        case .general: 380
        case .models: 640
        case .library: 520
        }
    }

    var body: some View {
        @Bindable var editor = app.settingsEditor
        VStack(spacing: 0) {
            Text("Settings").font(.paneTitle).frame(maxWidth: .infinity).frame(height: 40).background { Color.clear.movesWindow() }
            PaneTabs(label: "Settings", items: [.init("General", SettingsEditor.Tab.general), .init("Models", .models), .init("Library", .library)], selection: $editor.tab)
                .frame(width: 320)
                .padding(.bottom, Space.xs)
            Group {
                switch editor.tab {
                case .general: GeneralSettings()
                case .models: ModelSettings()
                case .library: LibrarySettings()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.frame)
        .ignoresSafeArea(.container, edges: .top)
        .tint(.brand)
        .frame(width: 560, height: height ?? Self.height(of: editor.tab))
        .background(WindowObserver(onActivate: refresh, onLeave: editor.commit, onClose: editor.windowClosed))
        // Changing defaults before the saved settings arrive would lose one or the other.
        .disabled(!app.isLoaded)
        .onChange(of: editor.tab) { editor.commit() }
        .onDisappear { editor.commit() }
        .preferredColorScheme(app.settings.appearance.colorScheme)
        .task {
            editor.start()
            await app.modelManager.start()
        }
    }

    /// Models may have been added or removed in another app.
    private func refresh() {
        if app.settingsEditor.tab == .models { app.settingsEditor.modelsAppeared() }
        Task { await app.modelManager.refresh() }
    }
}

/// Reports when the window becomes active, and when it stops being active or closes.
/// `onDisappear` alone misses switching to another window.
struct WindowObserver: NSViewRepresentable {
    var onActivate: () -> Void
    var onLeave: () -> Void
    var onClose: () -> Void

    func makeNSView(context: Context) -> Watcher { Watcher() }

    func updateNSView(_ view: Watcher, context: Context) {
        view.onActivate = onActivate
        view.onLeave = onLeave
        view.onClose = onClose
    }

    final class Watcher: NSView {
        var onActivate: () -> Void = {}
        var onLeave: () -> Void = {}
        var onClose: () -> Void = {}

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            let center = NotificationCenter.default
            center.removeObserver(self)
            guard let newWindow else { return onClose() }
            center.addObserver(self, selector: #selector(activated), name: NSWindow.didBecomeKeyNotification, object: newWindow)
            center.addObserver(self, selector: #selector(left), name: NSWindow.didResignKeyNotification, object: newWindow)
            center.addObserver(self, selector: #selector(closed), name: NSWindow.willCloseNotification, object: newWindow)
        }

        @objc private func activated() { onActivate() }
        @objc private func left() { onLeave() }
        @objc private func closed() { onClose() }
    }
}

/// Small secondary text under a control.
struct Caption: View {
    let text: String
    var isError = false
    init(_ text: String, isError: Bool = false) { self.text = text; self.isError = isError }

    var body: some View {
        // The sign says it is a problem to those who cannot tell the red.
        HStack(alignment: .firstTextBaseline, spacing: Space.xs) {
            if isError { Image(systemName: "exclamationmark.triangle").accessibilityLabel("Problem") }
            Text(text)
        }
            .font(.meta)
            .foregroundStyle(isError ? AnyShapeStyle(ErrorText()) : AnyShapeStyle(SecondaryText()))
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }
}
