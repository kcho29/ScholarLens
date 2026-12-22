import Foundation
import Observation
import ScholarCore

/// State behind the Settings window. Text the person is typing is held here as a draft and saved
/// when they leave the field, press Return, leave or close the window, or quit.
@MainActor @Observable
final class SettingsEditor {
    enum Tab: Hashable { case general, models, library }

    enum Field: Hashable, CaseIterable {
        case endpoint, endpointModel, geminiKey
        case tunnelHost, tunnelUser, tunnelPort, tunnelKeyPath, tunnelRemotePort, tunnelLocalPort

        var isTunnel: Bool {
            switch self {
            case .endpoint, .endpointModel, .geminiKey: false
            default: true
            }
        }
    }

    enum Connection: Equatable { case testing, succeeded, failed(String) }

    var tab: Tab = .general
    private(set) var connection: Connection?
    /// Names the server reported after the last successful test.
    private(set) var serverModels: [String] = []
    private(set) var tunnel: TunnelState = .disconnected
    private(set) var tunnelError: String?
    private(set) var keyError: String?

    private var drafts: [Field: String] = [:]
    private var savedKey = ""
    private var chosenPreset: ServerPreset?

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let listModels: @Sendable (String) async -> [String]
    @ObservationIgnored private var test: Task<Void, Never>?
    @ObservationIgnored private var tunnelTask: Task<Void, Never>?
    @ObservationIgnored private var tunnelWatcher: Task<Void, Never>?
    @ObservationIgnored private var keyLoad: Task<Void, Never>?
    @ObservationIgnored private var keySave: Task<Void, Never>?

    @ObservationIgnored private var pendingKeySaves = 0
    @ObservationIgnored private var hasCheckedServer = false

    init(app: AppModel, listModels: @escaping @Sendable (String) async -> [String] = fetchServerModels) {
        self.app = app
        self.listModels = listModels
    }

    // MARK: Fields

    subscript(field: Field) -> String {
        get { drafts[field] ?? saved(field) }
        set {
            guard newValue != self[field] else { return }
            drafts[field] = newValue
            if field == .geminiKey { keyError = nil }
            if field == .endpoint { chosenPreset = nil }
            if field.isTunnel { tunnelError = nil } else { clearConnection() }
        }
    }

    private func saved(_ field: Field) -> String {
        let settings = app.settings
        return switch field {
        case .endpoint: settings.endpoint
        case .endpointModel: settings.endpointModel
        case .geminiKey: savedKey
        case .tunnelHost: settings.tunnel.host
        case .tunnelUser: settings.tunnel.user
        case .tunnelPort: String(settings.tunnel.port)
        case .tunnelKeyPath: settings.tunnel.keyPath
        case .tunnelRemotePort: String(settings.tunnel.remotePort)
        case .tunnelLocalPort: String(settings.tunnel.localPort)
        }
    }

    /// Why the current text cannot be used. nil when it can.
    func problem(_ field: Field) -> String? {
        let text = self[field].trimmingCharacters(in: .whitespacesAndNewlines)
        switch field {
        case .endpoint:
            if text.isEmpty { return "Enter the server’s address." }
            return ServerAddress.normalized(text) == nil ? "Enter a web address, such as http://127.0.0.1:1234/v1." : nil
        case .endpointModel, .geminiKey, .tunnelKeyPath:
            return nil
        case .tunnelHost, .tunnelUser:
            // A leading dash would be read by ssh as an option.
            let isBad = text.hasPrefix("-") || text.contains { $0.isWhitespace || $0 == "@" }
            guard isBad else { return nil }
            return field == .tunnelHost ? "Enter a host name or IP address only." : "Enter a user name only."
        case .tunnelPort, .tunnelRemotePort, .tunnelLocalPort:
            return Self.port(text) == nil ? "Enter a port from 1 to 65535." : nil
        }
    }

    private static func port(_ text: String) -> Int? {
        Int(text).flatMap { (1...65535).contains($0) ? $0 : nil }
    }

    /// Saves every usable draft. Unusable text stays in the field, next to the reason.
    func commit() {
        guard !drafts.isEmpty else { return }
        var settings = app.settings
        for (field, draft) in drafts where field != .geminiKey && problem(field) == nil {
            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            switch field {
            case .endpoint: settings.endpoint = ServerAddress.normalized(text) ?? settings.endpoint
            case .endpointModel: settings.endpointModel = text.isEmpty ? AppSettings().endpointModel : text
            case .geminiKey: break
            case .tunnelHost: settings.tunnel.host = text
            case .tunnelUser: settings.tunnel.user = text
            case .tunnelPort: settings.tunnel.port = Self.port(text) ?? settings.tunnel.port
            case .tunnelKeyPath: settings.tunnel.keyPath = text
            case .tunnelRemotePort: settings.tunnel.remotePort = Self.port(text) ?? settings.tunnel.remotePort
            case .tunnelLocalPort: settings.tunnel.localPort = Self.port(text) ?? settings.tunnel.localPort
            }
            drafts[field] = nil
        }
        app.updateSettings { $0 = settings }
        if let key = drafts[.geminiKey] { saveKey(key) }
    }

    /// Saves drafts and waits for the Keychain. The settings file is written by `AppModel`.
    func finishSaving() async {
        commit()
        await keySave?.value
    }

    // MARK: Provider

    var provider: ModelProvider {
        get { app.settings.provider }
        set {
            guard newValue != provider else { return }
            commit()
            clearConnection()
            app.updateSettings { $0.provider = newValue }
            if newValue == .gemini { loadKey() }
        }
    }

    var preset: ServerPreset {
        get { chosenPreset ?? ServerPreset(address: self[.endpoint]) }
        set {
            guard newValue != preset else { return }
            if let address = newValue.address {
                self[.endpoint] = address
                commit()
            }
            chosenPreset = newValue
        }
    }

    var geminiModel: String {
        get { app.settings.geminiModel }
        set {
            guard newValue != geminiModel else { return }
            clearConnection()
            app.updateSettings { $0.geminiModel = newValue }
        }
    }

    /// Reading the Keychain can ask for permission, so it waits until Gemini is in use and stays off the main thread.
    func loadKey() {
        guard keyLoad == nil else { return }
        let secrets = app.services.secrets
        keyLoad = Task { [weak self] in
            let key = await Task.detached { secrets.geminiKey() }.value
            guard let self, self.keySave == nil else { return }
            self.savedKey = key ?? ""
        }
    }

    /// Call after something else, such as an import, has replaced the settings or the key.
    func settingsWereReplaced() {
        clearConnection()
        chosenPreset = nil
        let wasKeyLoaded = keyLoad != nil
        keyLoad = nil
        keySave = nil
        if wasKeyLoaded || provider == .gemini { loadKey() }
    }

    private func saveKey(_ draft: String) {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key != savedKey || pendingKeySaves > 0 else { return drafts[.geminiKey] = nil }
        let secrets = app.services.secrets
        let previous = keySave
        pendingKeySaves += 1
        keySave = Task { [weak self] in
            await previous?.value
            let result = await Task.detached { Result { try secrets.setGeminiKey(key.isEmpty ? nil : key) } }.value
            guard let self else { return }
            pendingKeySaves -= 1
            switch result {
            case .success:
                savedKey = key
                keyError = nil
                if drafts[.geminiKey] == draft { drafts[.geminiKey] = nil }
            case .failure(let error):
                keyError = "The key could not be saved. \(error.localizedDescription)"
            }
        }
    }

    // MARK: Connection test

    func testConnection() {
        commit()
        test?.cancel()
        if provider == .endpoint, let problem = problem(.endpoint) {
            connection = .failed(problem)
            return
        }
        connection = .testing
        serverModels = []
        test = Task { [weak self, app, listModels] in
            await self?.keyLoad?.value
            await self?.keySave?.value
            guard !Task.isCancelled, let self else { return }
            if provider == .gemini {
                // After a failed save the service would test the old key.
                if let keyError { return connection = .failed(keyError) }
                if self[.geminiKey].isEmpty { return connection = .failed("Enter your API key first.") }
            }
            let settings = app.settings
            do {
                try await app.services.chat.testConnection(settings)
                guard !Task.isCancelled else { return }
                connection = .succeeded
                guard settings.provider == .endpoint else { return }
                let models = await listModels(settings.endpoint)
                if !Task.isCancelled { serverModels = models }
            } catch {
                if !Task.isCancelled { connection = .failed(error.localizedDescription) }
            }
        }
    }

    /// The web app checks a local server each time Settings opens. Gemini is only ever tested on request.
    func modelsAppeared() {
        guard app.isLoaded, !hasCheckedServer else { return }
        hasCheckedServer = true
        if provider == .endpoint { testConnection() }
    }

    /// An old result says nothing about now, so the next opening starts afresh.
    func windowClosed() {
        commit()
        clearConnection()
        hasCheckedServer = false
    }

    func clearConnection() {
        test?.cancel()
        test = nil
        connection = nil
        serverModels = []
    }

    /// The names came from this very server, so the test result and the list stay.
    func useServerModel(_ name: String) {
        guard serverModels.contains(name) else { return }
        drafts[.endpointModel] = name
        commit()
    }

    /// Ollama rejects names it does not know; LM Studio falls back to the loaded model.
    var modelNameHint: String? {
        guard !serverModels.isEmpty, !serverModels.contains(self[.endpointModel]), preset != .lmStudio else { return nil }
        return "This server does not list “\(self[.endpointModel])”. Choose one of its models."
    }

    // MARK: Tunnel

    /// Follows the tunnel for the life of the app, so a dropped connection shows up. Safe to call again.
    func start() {
        if provider == .gemini { loadKey() }
        guard tunnelWatcher == nil else { return }
        let states = app.services.tunnel.states()
        tunnelWatcher = Task { [weak self] in
            for await state in states { self?.tunnelChanged(to: state) }
        }
    }

    private func tunnelChanged(to state: TunnelState) {
        tunnel = state
        switch state {
        case .failed(let message): tunnelError = message
        case .connected: tunnelError = nil
        case .connecting, .disconnected: break
        }
    }

    var isTunnelConnected: Bool { if case .connected = tunnel { true } else { false } }

    var usesTunnel: Bool {
        get { app.settings.tunnel.isEnabled || isTunnelConnected }
        set {
            guard newValue != usesTunnel else { return }
            app.updateSettings { $0.tunnel.isEnabled = newValue }
            if !newValue, isTunnelConnected || tunnel == .connecting { disconnectTunnel() }
        }
    }

    var canConnectTunnel: Bool {
        !self[.tunnelHost].isEmpty && !self[.tunnelUser].isEmpty
            && Field.allCases.allSatisfy { !$0.isTunnel || problem($0) == nil }
    }

    func connectTunnel() {
        guard canConnectTunnel, tunnel != .connecting, !isTunnelConnected else { return }
        commit()
        app.updateSettings { $0.tunnel.isEnabled = true }
        let settings = app.settings.tunnel
        tunnel = .connecting
        tunnelError = nil
        tunnelTask = Task { [weak self, app] in
            do {
                try await app.services.tunnel.connect(settings)
                guard !Task.isCancelled, let self else { return }
                tunnelChanged(to: .connected(localPort: settings.localPort))
                // Not localhost, which may lead to another program listening on IPv6 only.
                self[.endpoint] = "http://127.0.0.1:\(settings.localPort)/v1"
                clearConnection()
                commit()
            } catch {
                guard !Task.isCancelled, let self else { return }
                tunnelChanged(to: .failed(error.localizedDescription))
            }
        }
    }

    func disconnectTunnel() {
        let connecting = tunnelTask
        connecting?.cancel()
        clearConnection()
        tunnelTask = Task { [weak self, app] in
            await app.services.tunnel.disconnect()
            guard !Task.isCancelled, let self else { return }
            tunnel = .disconnected
            tunnelError = nil
        }
    }
}
