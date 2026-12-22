import ScholarUI
import SwiftUI

@main
struct ScholarLensApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel
    @State private var library: LibraryModel

    init() {
        let model = AppModel(services: .live())
        let library = LibraryModel(app: model)
        _model = State(initialValue: model)
        _library = State(initialValue: library)
        AppDelegate.model = model
        AppDelegate.library = library
    }

    var body: some Scene {
        Window("ScholarLens", id: "main") {
            RootView().environment(model).environment(library)
        }
        .defaultSize(width: 1360, height: 880)
        .commands { AppCommands(app: model, library: library) }

        Settings {
            SettingsRoot().environment(model)
        }
    }
}

/// Receives files from Finder, and holds quitting until saves finish and the model server has stopped.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: AppModel?
    @MainActor static var library: LibraryModel?

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.library?.openFromFinder(urls.filter(\.isFileURL))
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        Self.library?.saveSession()
        // Keeps the text of an answer that is still arriving.
        model.conversations.stopAll()
        Task {
            await model.flush()
            LibraryModel.removePreviews()
            let services = model.services
            Task {
                await services.engine.stop()
                await services.tunnel.disconnect()
                Self.finishQuitting(sender)
            }
            // Saves are safe by now, so a server that will not stop must not keep the app open.
            try? await Task.sleep(for: .seconds(5))
            Self.finishQuitting(sender)
        }
        return .terminateLater
    }

    @MainActor private static var hasReplied = false

    @MainActor private static func finishQuitting(_ sender: NSApplication) {
        guard !hasReplied else { return }
        hasReplied = true
        sender.reply(toApplicationShouldTerminate: true)
    }
}
