import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

@MainActor @Suite struct SettingsEditorTests {
    @Test func addressesAreTidiedAndBadOnesRejected() {
        #expect(ServerAddress.normalized("  localhost:1234/v1/ ") == "http://localhost:1234/v1")
        #expect(ServerAddress.normalized("https://box.example/v1//") == "https://box.example/v1")
        #expect(ServerAddress.normalized("http://[::1]:8000/v1") == "http://[::1]:8000/v1")
        for bad in ["", "   ", "http://", "ftp://box/v1", "http://a b/v1", "http://box:99999/v1", "http://box/v1?x=1", "http:///v1"] {
            #expect(ServerAddress.normalized(bad) == nil, "\(bad)")
        }
        #expect(ServerAddress.lacksPath("http://box:8000/"))
        #expect(!ServerAddress.lacksPath("http://box:8000/v1"))
    }

    @Test func defaultsMatchTheWebApp() async {
        let app = await makeApp()
        let editor = app.settingsEditor
        #expect(editor[.endpoint] == "http://127.0.0.1:1234/v1")
        #expect(editor[.endpointModel] == "local-model")
        #expect(editor.geminiModel == "gemini-3.5-flash-lite")
        #expect(editor[.tunnelPort] == "22")
        #expect(editor[.tunnelKeyPath] == "~/.ssh/id_ed25519")
        #expect(editor[.tunnelRemotePort] == "8000" && editor[.tunnelLocalPort] == "8000")
        #expect(editor.preset == .lmStudio)
    }

    @Test func typingDoesNotWriteUntilCommitted() async {
        let store = CountingStore()
        let app = await makeApp(store: store)
        let text = "http://box:8000/v1"
        for end in 1...text.count { app.settingsEditor[.endpoint] = String(text.prefix(end)) }
        #expect(app.settings.endpoint == "http://127.0.0.1:1234/v1")
        #expect(await store.settingsWrites == 0)
        app.settingsEditor.commit()
        app.settingsEditor.commit()
        await app.flush()
        #expect(await store.settingsWrites == 1)
        #expect(app.settings.endpoint == text)
    }

    @Test func quittingSavesWhatIsStillBeingTyped() async throws {
        let secrets = FakeSecrets()
        let app = await makeApp(secrets: secrets)
        app.settingsEditor[.endpointModel] = " qwen3 "
        app.settingsEditor[.geminiKey] = " AIza-test\n"
        await app.flush()
        let saved = try await app.services.store.load().settings
        #expect(saved.endpointModel == "qwen3")
        #expect(secrets.geminiKey() == "AIza-test")
        #expect(app.settingsEditor[.geminiKey] == "AIza-test")
        #expect(!String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("AIza-test"))
    }

    @Test func unusableTextStaysInTheFieldAndIsNotSaved() async {
        let app = await makeApp()
        let editor = app.settingsEditor
        editor[.endpoint] = "not a url"
        editor[.tunnelPort] = "70000"
        editor[.tunnelRemotePort] = ""
        editor[.tunnelHost] = "-oProxyCommand=x"
        editor[.tunnelUser] = "me"
        editor.commit()
        #expect(app.settings.endpoint == "http://127.0.0.1:1234/v1")
        #expect(app.settings.tunnel.port == 22 && app.settings.tunnel.remotePort == 8000 && app.settings.tunnel.host.isEmpty)
        #expect(app.settings.tunnel.user == "me")
        #expect(editor[.endpoint] == "not a url" && editor.problem(.endpoint) != nil)
        #expect(editor[.tunnelPort] == "70000" && editor.problem(.tunnelPort) != nil)
        #expect(editor.problem(.tunnelHost) != nil && !editor.canConnectTunnel)
    }

    /// BUG-57: after a reload, the web app wrote defaults over every other setting.
    @Test func changingOneSettingAfterARelaunchLeavesTheRestAlone() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let secrets = FakeSecrets()
        func launch() async -> AppModel { await makeApp(secrets: secrets, store: FileLibraryStore(root: root)) }

        let first = await launch()
        first.settingsEditor.provider = .endpoint
        first.settingsEditor[.endpoint] = "http://box:8000/v1"
        first.settingsEditor[.endpointModel] = "qwen3"
        first.settingsEditor[.geminiKey] = "AIza-real"
        first.settingsEditor[.tunnelHost] = "gpu.local"
        first.settingsEditor.geminiModel = "gemini-3.8-flash"
        await first.flush()
        var expected = first.settings

        let changes: [(AppModel, inout AppSettings) -> Void] = [
            { $0.updateSettings { $0.appearance = .dark }; $1.appearance = .dark },
            { $0.updateSettings { $0.spoilerGuardInProjectChat = false }; $1.spoilerGuardInProjectChat = false },
            { $0.settingsEditor.provider = .gemini; $1.provider = .gemini },
            { $0.settingsEditor.geminiModel = "gemini-3.5-flash-lite"; $1.geminiModel = "gemini-3.5-flash-lite" },
            { $0.settingsEditor[.tunnelUser] = "me"; $1.tunnel.user = "me" },
            { $0.settingsEditor[.endpointModel] = "llama"; $1.endpointModel = "llama" },
        ]
        for change in changes {
            let app = await launch()
            app.settingsEditor.start()
            change(app, &expected)
            await app.flush()
            #expect(try await FileLibraryStore(root: root).load().settings == expected)
            #expect(secrets.geminiKey() == "AIza-real")
        }
    }

    @Test func aFileWithOnlyAThemeGetsTheOtherDefaults() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"appearance":"dark"}"#.utf8).write(to: root.appending(path: "settings.json"))
        let app = await makeApp(store: FileLibraryStore(root: root))
        var expected = AppSettings()
        expected.appearance = .dark
        #expect(app.settings == expected && app.settingsEditor[.endpoint] == "http://127.0.0.1:1234/v1")
    }

    @Test func openingTestsAServerButNeverGemini() async {
        let chat = FakeChat()
        let app = await makeApp(chat: chat, secrets: FakeSecrets("AIza")) { $0.provider = .gemini }
        let editor = SettingsEditor(app: app) { _ in [] }
        editor.start()
        editor.modelsAppeared()
        #expect(editor.connection == nil)
        editor.windowClosed()
        editor.provider = .endpoint
        editor.modelsAppeared()
        #expect(await eventually { editor.connection == .succeeded })
        editor.windowClosed()
        #expect(editor.connection == nil)
        editor.modelsAppeared()
        #expect(await eventually { editor.connection == .succeeded })
        #expect(await chat.tested.map(\.provider) == [.endpoint, .endpoint])
    }

    @Test func anEmptyModelNameGoesBackToTheDefault() async {
        let app = await makeApp { $0.endpointModel = "x" }
        app.settingsEditor[.endpointModel] = "  "
        app.settingsEditor.commit()
        #expect(app.settings.endpointModel == "local-model" && app.settingsEditor[.endpointModel] == "local-model")
    }

    @Test func presetsFillTheAddress() async {
        let app = await makeApp()
        let editor = app.settingsEditor
        editor.preset = .ollama
        #expect(app.settings.endpoint == "http://127.0.0.1:11434/v1")
        editor.preset = .other
        #expect(editor.preset == .other && editor[.endpoint] == "http://127.0.0.1:11434/v1")
        editor[.endpoint] = "http://localhost:1234/v1"
        #expect(editor.preset == .lmStudio)
        editor[.endpoint] = "http://localhost:1234/v1x"
        #expect(editor.preset == .other)
    }

    @Test func theKeyLoadsAndCanBeCleared() async {
        let secrets = FakeSecrets("AIza-old")
        let app = await makeApp(secrets: secrets) { $0.provider = .gemini }
        app.settingsEditor.start()
        #expect(await eventually { app.settingsEditor[.geminiKey] == "AIza-old" })
        app.settingsEditor[.geminiKey] = ""
        await app.flush()
        #expect(secrets.geminiKey() == nil)
    }

    @Test func revertingAKeyWhileItsSaveIsPendingWins() async {
        let secrets = FakeSecrets()
        let app = await makeApp(secrets: secrets)
        app.settingsEditor[.geminiKey] = "wrong"
        app.settingsEditor.commit()
        app.settingsEditor[.geminiKey] = ""
        await app.flush()
        #expect(secrets.geminiKey() == nil && app.settingsEditor[.geminiKey].isEmpty)
    }

    @Test func aFailedKeySaveIsShownAndKeepsTheText() async {
        let secrets = FakeSecrets(failure: "The Keychain is locked.")
        let app = await makeApp(secrets: secrets) { $0.provider = .gemini }
        let editor = app.settingsEditor
        editor[.geminiKey] = "AIza"
        editor.testConnection()
        #expect(await eventually { if case .failed(let text) = editor.connection { text.contains("Keychain is locked") } else { false } })
        #expect(editor[.geminiKey] == "AIza")
        secrets.fail(nil)
        editor.testConnection()
        #expect(await eventually { editor.connection == .succeeded })
        #expect(editor.keyError == nil && secrets.geminiKey() == "AIza")
    }

    @Test func geminiNeedsAKeyBeforeTesting() async {
        let chat = FakeChat()
        let app = await makeApp(chat: chat) { $0.provider = .gemini }
        app.settingsEditor.testConnection()
        #expect(await eventually { app.settingsEditor.connection == .failed("Enter your API key first.") })
        #expect(await chat.tested.isEmpty)
    }

    @Test func testingSavesFirstAndListsModels() async {
        let chat = FakeChat()
        let app = await makeApp(chat: chat) { $0.provider = .endpoint }
        let editor = SettingsEditor(app: app) { $0 == "http://127.0.0.1:11434/v1" ? ["llama3.2", "qwen3:8b"] : [] }
        editor[.endpoint] = "127.0.0.1:11434/v1/"
        editor.testConnection()
        #expect(await eventually { editor.serverModels.count == 2 })
        #expect(editor.connection == .succeeded)
        #expect(await chat.tested.map(\.endpoint) == ["http://127.0.0.1:11434/v1"])
        #expect(editor.modelNameHint != nil)
        editor.useServerModel("qwen3:8b")
        #expect(app.settings.endpointModel == "qwen3:8b" && editor.modelNameHint == nil && editor.connection == .succeeded)
    }

    @Test func aStaleResultNeverComesBack() async {
        let gate = Gate(open: false)
        let app = await makeApp(chat: FakeChat(gate: gate)) { $0.provider = .endpoint }
        let editor = SettingsEditor(app: app) { _ in [] }
        editor.testConnection()
        #expect(editor.connection == .testing)
        editor[.endpoint] = "http://elsewhere:1/v1"
        #expect(editor.connection == nil)
        await gate.open()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(editor.connection == nil)
    }

    @Test func everyRelevantChangeClearsTheResult() async {
        let app = await makeApp(chat: FakeChat(failure: "Nothing is listening.")) { $0.provider = .endpoint }
        let editor = SettingsEditor(app: app) { _ in [] }
        let changes: [(SettingsEditor) -> Void] = [
            { $0[.endpoint] += "x" }, { $0[.endpointModel] += "x" }, { $0[.geminiKey] += "x" },
            { $0.geminiModel = "gemini-3.8-flash" }, { $0.preset = .ollama }, { $0.provider = .builtIn },
        ]
        for change in changes {
            editor.testConnection()
            #expect(await eventually { editor.connection == .failed("Nothing is listening.") })
            change(editor)
            #expect(editor.connection == nil)
        }
    }

    @Test func connectingTheTunnelSwitchesTheEndpoint() async {
        let tunnel = FakeTunnel()
        let app = await makeApp(tunnel: tunnel) { $0.provider = .endpoint }
        let editor = app.settingsEditor
        editor.start()
        #expect(!editor.canConnectTunnel)
        editor.usesTunnel = true
        editor[.tunnelHost] = "gpu.local"
        editor[.tunnelUser] = "me"
        editor[.tunnelPort] = "2222"
        editor[.tunnelLocalPort] = "8123"
        editor.connectTunnel()
        #expect(await eventually { editor.isTunnelConnected && app.settings.endpoint == "http://127.0.0.1:8123/v1" })
        #expect(await tunnel.log == ["connect me@gpu.local:2222 8123->8000 ~/.ssh/id_ed25519"])
        editor.disconnectTunnel()
        #expect(await eventually { editor.tunnel == .disconnected })
        #expect(app.settings.endpoint == "http://127.0.0.1:8123/v1" && app.settings.tunnel.isEnabled)
    }

    @Test func tunnelFailuresAndDropsAreShown() async {
        let tunnel = FakeTunnel(failure: "Permission denied (publickey).")
        let app = await makeApp(tunnel: tunnel) { $0.provider = .endpoint; $0.tunnel.host = "h"; $0.tunnel.user = "u" }
        let editor = app.settingsEditor
        editor.start()
        editor.connectTunnel()
        #expect(await eventually { editor.tunnelError == "Permission denied (publickey)." })
        #expect(app.settings.endpoint == "http://127.0.0.1:1234/v1")
        await tunnel.fail(nil)
        #expect(await eventually { editor.connectTunnel(); return editor.isTunnelConnected })
        await tunnel.become(.failed("Connection reset."))
        #expect(await eventually { editor.tunnelError == "Connection reset." && !editor.isTunnelConnected })
    }

    @Test func aTunnelCanBeCancelledByTurningItOff() async {
        let tunnel = FakeTunnel(gate: Gate(open: false))
        let app = await makeApp(tunnel: tunnel) { $0.tunnel.host = "h"; $0.tunnel.user = "u" }
        let editor = app.settingsEditor
        editor.start()
        editor.connectTunnel()
        #expect(await eventually { await tunnel.log.count == 1 })
        editor.usesTunnel = false
        // The cancelled attempt reports "disconnected" by itself, before the service has been told to disconnect.
        #expect(await eventually { await tunnel.log.last == "disconnect" && editor.tunnel == .disconnected })
        #expect(editor.tunnelError == nil && !app.settings.tunnel.isEnabled && app.settings.endpoint == "http://127.0.0.1:1234/v1")
    }

    @Test func aTunnelLeftOpenIsShownAsOn() async {
        let app = await makeApp(tunnel: FakeTunnel(.connected(localPort: 8000)))
        app.settingsEditor.start()
        #expect(await eventually { app.settingsEditor.usesTunnel })
    }

    @Test func leavingOrClosingTheWindowCommits() async {
        let app = await makeApp(chat: FakeChat(failure: "Off.")) { $0.provider = .endpoint }
        let editor = app.settingsEditor
        editor.tab = .models
        let window = NSWindow(contentRect: .init(x: -9000, y: -9000, width: 580, height: 580), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: SettingsView().environment(app))
        #expect(await eventually { window.contentView?.layoutSubtreeIfNeeded(); return editor.connection != nil })

        editor[.endpointModel] = "one"
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        #expect(app.settings.endpointModel == "one")
        editor[.endpointModel] = "two"
        window.close()
        #expect(app.settings.endpointModel == "two")
        window.contentView = nil
    }
}
