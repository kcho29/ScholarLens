import ScholarUI
import SwiftUI

@main
struct ScholarLensApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model: AppModel

    init() {
        let model = AppModel(services: .live())
        _model = State(initialValue: model)
        AppDelegate.model = model
    }

    var body: some Scene {
        Window("ScholarLens", id: "main") {
            RootView().environment(model)
        }
        .defaultSize(width: 1360, height: 880)

        Settings {
            SettingsRoot().environment(model)
        }
    }
}

/// Holds quitting until saves finish and the model server has stopped.
final class AppDelegate: NSObject, NSApplicationDelegate {
    @MainActor static var model: AppModel?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model = Self.model else { return .terminateNow }
        Task {
            await model.flush()
            await model.services.engine.stop()
            await model.services.tunnel.disconnect()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
