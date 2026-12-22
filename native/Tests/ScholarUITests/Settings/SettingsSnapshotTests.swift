import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Renders every settings state offscreen, in light and dark. Set SCHOLAR_SNAPSHOTS to a folder to keep the images.
@MainActor @Suite(.serialized) struct SettingsSnapshotTests {
    private func render(_ name: String, app: AppModel, size: CGSize = .init(width: 580, height: 580), scrollToEnd: Bool = false, _ view: some View) async throws {
        for dark in [false, true] {
            app.updateSettings { $0.appearance = dark ? .dark : .light }
            let window = NSWindow(contentRect: .init(origin: .init(x: -9000, y: -9000), size: size), styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            let host = NSHostingView(rootView: view.environment(app).background(Color(nsColor: .windowBackgroundColor)))
            window.contentView = host
            window.setContentSize(size)
            for _ in 0..<6 {
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(25))
            }
            if scrollToEnd, let scroll = host.firstScrollView, let document = scroll.documentView {
                document.scroll(NSPoint(x: 0, y: document.isFlipped ? document.bounds.height : 0))
                try await Task.sleep(for: .milliseconds(50))
            }
            let image = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: image)
            if let folder = ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] {
                let data = try #require(image.representation(using: .png, properties: [:]))
                try data.write(to: URL(filePath: folder).appending(path: "\(name)-\(dark ? "dark" : "light").png"))
            }
            window.contentView = nil
        }
    }

    @Test func general() async throws {
        let app = await makeApp()
        try await render("general", app: app, SettingsView())
    }

    @Test func goingBackToTheSystemAppearanceTakesEffect() async throws {
        let app = await makeApp()
        let window = NSWindow(contentRect: .init(x: -9000, y: -9000, width: 580, height: 580), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView().environment(app))
        let system = window.effectiveAppearance.name
        let other: Appearance = system == .darkAqua ? .light : .dark
        app.updateSettings { $0.appearance = other }
        #expect(await eventually { window.contentView?.layoutSubtreeIfNeeded(); return window.effectiveAppearance.name != system })
        app.updateSettings { $0.appearance = .system }
        #expect(await eventually { window.contentView?.layoutSubtreeIfNeeded(); return window.effectiveAppearance.name == system })
        window.contentView = nil
    }

    @Test func library() async throws {
        let app = await makeApp()
        app.settingsEditor.tab = .library
        try await render("library", app: app, SettingsView())

        let imported = await makeApp()
        let web = try makeWebLibrary()
        defer { try? FileManager.default.removeItem(at: web) }
        let done = WebLibraryImport()
        await done.start(web, into: imported)
        try await render("library-imported", app: imported, LibrarySettings(webImport: done))
        let failed = WebLibraryImport()
        await failed.start(web.appending(path: ".scholarlens-data/blobs"), into: imported)
        try await render("library-import-failed", app: imported, LibrarySettings(webImport: failed))
    }

    @Test func server() async throws {
        let failing = await makeApp(tunnel: FakeTunnel(failure: "me@gpu.local: Permission denied (publickey)."), chat: FakeChat(failure: "Nothing answered at 127.0.0.1:8000. Check that the server is running.")) {
            $0.provider = .endpoint
            $0.endpoint = "http://127.0.0.1:8000"
            $0.tunnel.isEnabled = true
            $0.tunnel.host = "gpu.local"
            $0.tunnel.user = "me"
        }
        failing.settingsEditor.tab = .models
        failing.settingsEditor.start()
        failing.settingsEditor[.tunnelPort] = "99999"
        try await render("server-failed", app: failing, SettingsView())
        failing.settingsEditor[.tunnelPort] = "22"
        failing.settingsEditor.connectTunnel()
        try await render("tunnel-failed", app: failing, scrollToEnd: true, SettingsView())

        // No test runs here, because a successful one would ask a real server for its models.
        let connected = await makeApp(tunnel: FakeTunnel(.connected(localPort: 8000)), chat: FakeChat(gate: Gate(open: false))) { $0.provider = .endpoint; $0.tunnel.host = "gpu.local"; $0.tunnel.user = "me" }
        connected.settingsEditor.tab = .models
        try await render("server-testing", app: connected, SettingsView())
        try await render("tunnel-connected", app: connected, scrollToEnd: true, SettingsView())
        connected.settingsEditor.clearConnection()

        let listed = await makeApp { $0.provider = .endpoint; $0.endpoint = "http://127.0.0.1:11434/v1" }
        let editor = SettingsEditor(app: listed) { _ in ["llama3.2", "qwen3:8b"] }
        editor.testConnection()
        #expect(await eventually { !editor.serverModels.isEmpty })
        try await render("server-models", app: listed, ServerForm(editor: editor))
    }

    @Test func gemini() async throws {
        let app = await makeApp(chat: FakeChat(failure: "Google did not accept this key. Check it and try again."), secrets: FakeSecrets("AIza-not-a-real-key")) { $0.provider = .gemini }
        app.settingsEditor.tab = .models
        app.settingsEditor.start()
        app.settingsEditor.testConnection()
        try await render("gemini-failed", app: app, SettingsView())
        let empty = await makeApp { $0.provider = .gemini }
        empty.settingsEditor.tab = .models
        try await render("gemini-empty", app: empty, SettingsView())
    }

    @Test func builtIn() async throws {
        let engine = FakeEngine(.notInstalled, catalog: [.small, .large])
        let fresh = await makeApp(engine: engine)
        fresh.settingsEditor.tab = .models
        try await render("models-fresh", app: fresh, SettingsView())
        await engine.become(.installing(progress: 0.4))
        try await render("models-installing", app: fresh, SettingsView())

        let busy = FakeEngine(.running(baseURL: URL(string: "http://127.0.0.1:9/v1")!, modelPath: LocalModel.gemma.path), models: [.gemma, .qwen, .huge], catalog: [.small, .large])
        await busy.script("small", [0.42], .hang)
        await busy.script("large", [0.1], .fail("There is not enough free space. This model needs 9 GB."))
        let app = await makeApp(engine: busy) { $0.builtInModelPath = LocalModel.qwen.path }
        app.settingsEditor.tab = .models
        await app.modelManager.start()
        app.modelManager.download(.small)
        app.modelManager.download(.large)
        try await render("models-busy", app: app, SettingsView())
        try await render("models-busy-end", app: app, scrollToEnd: true, SettingsView())
        app.modelManager.stopDownload(.small)
        await busy.become(.failed("The engine stopped unexpectedly. The model may be too large for this Mac."))
        app.updateSettings { $0.builtInModelPath = "/gone.gguf" }
        try await render("models-failed", app: app, SettingsView())
        try await render("models-paused-end", app: app, scrollToEnd: true, SettingsView())
        await busy.become(.starting)
        try await render("models-starting", app: app, SettingsView())
    }

    @Test func setup() async throws {
        let rail = CGSize(width: 340, height: 360)
        func show(_ name: String, _ app: AppModel) async throws { try await render("setup-" + name, app: app, size: rail, ModelSetupView()) }

        try await show("found", await makeApp(engine: FakeEngine(.notInstalled, models: [.gemma, .huge], catalog: [.large])))
        try await show("none", await makeApp(engine: FakeEngine(.notInstalled, catalog: [.small])))
        try await show("empty", await makeApp(engine: FakeEngine(.notInstalled)))

        let installing = await makeApp(engine: FakeEngine(.notInstalled, models: [.gemma], installGate: Gate(open: false)))
        await installing.modelManager.start()
        installing.modelManager.setUp(with: .installed(.gemma))
        try await show("installing", installing)
        installing.modelManager.cancelSetup()

        let engine = FakeEngine(catalog: [.small])
        await engine.script("small", [0.37], .hang)
        let downloading = await makeApp(engine: engine)
        await downloading.modelManager.start()
        downloading.modelManager.setUp(with: .download(.small))
        try await show("downloading", downloading)
        downloading.modelManager.cancelSetup()

        let starting = await makeApp(engine: FakeEngine(models: [.gemma], startGate: Gate(open: false)))
        await starting.modelManager.start()
        starting.modelManager.setUp(with: .installed(.gemma))
        try await show("starting", starting)
        starting.modelManager.cancelSetup()

        let broken = FakeEngine(models: [.gemma])
        await broken.failStart("The model could not be loaded. It may need more memory than is free.")
        let failed = await makeApp(engine: broken)
        await failed.modelManager.start()
        failed.modelManager.setUp(with: .installed(.gemma))
        try await show("failed", failed)
    }

    @Test func setupReportsOnceWhenItIsReady() async throws {
        let app = await makeApp(engine: FakeEngine(models: [.gemma]))
        var calls = 0
        let window = NSWindow(contentRect: .init(x: -9000, y: -9000, width: 340, height: 360), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: ModelSetupView { calls += 1 }.environment(app))
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        await app.modelManager.start()
        #expect(await eventually { app.modelManager.engine != nil })
        app.modelManager.setUp(with: .installed(.gemma))
        #expect(await eventually { host.layoutSubtreeIfNeeded(); return calls == 1 })
        try await Task.sleep(for: .milliseconds(30))
        #expect(calls == 1)
        window.contentView = nil
    }
}

private struct ServerForm: View {
    let editor: SettingsEditor
    @FocusState private var focus: SettingsEditor.Field?
    var body: some View { Form { ServerSection(editor: editor, focus: $focus) }.formStyle(.grouped) }
}

private extension NSView {
    var firstScrollView: NSScrollView? {
        (self as? NSScrollView) ?? subviews.lazy.compactMap(\.firstScrollView).first
    }
}
