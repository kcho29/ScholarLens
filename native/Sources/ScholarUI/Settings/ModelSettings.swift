import ScholarCore
import SwiftUI
import UniformTypeIdentifiers

struct ModelSettings: View {
    @Environment(AppModel.self) private var app
    @FocusState private var focus: SettingsEditor.Field?

    var body: some View {
        @Bindable var editor = app.settingsEditor
        Form {
            Section {
                Picker("Answers come from", selection: $editor.provider) {
                    Text("Built-in").tag(ModelProvider.builtIn)
                    Text("Another server").tag(ModelProvider.endpoint)
                    Text("Gemini").tag(ModelProvider.gemini)
                }
                .pickerStyle(.segmented)
            } footer: {
                Caption(explanation).frame(maxWidth: .infinity, alignment: .leading)
            }
            switch editor.provider {
            case .builtIn:
                ModelManagerSections(manager: app.modelManager)
            case .endpoint:
                ServerSection(editor: editor, focus: $focus)
                TunnelSection(editor: editor, focus: $focus)
            case .gemini:
                GeminiSection(editor: editor, focus: $focus)
            }
        }
        .formStyle(.grouped)
        .onChange(of: focus) { editor.commit() }
        .onSubmit { editor.commit() }
        .task(id: app.isLoaded) { editor.modelsAppeared() }
    }

    private var explanation: String {
        switch app.settings.provider {
        case .builtIn: "ScholarLens runs a model on this Mac. Your documents stay here."
        case .endpoint: "Use LM Studio, Ollama or any server that speaks the OpenAI API."
        case .gemini: "Questions, and the parts of your documents they need, are sent to Google."
        }
    }
}

struct ServerSection: View {
    @Bindable var editor: SettingsEditor
    var focus: FocusState<SettingsEditor.Field?>.Binding

    var body: some View {
        Section("Server") {
            Picker("App", selection: $editor.preset) {
                ForEach(ServerPreset.allCases) { Text($0.name).tag($0) }
            }
            SettingField("Address", field: .endpoint, prompt: "http://127.0.0.1:1234/v1", editor: editor, focus: focus)
            SettingField("Model", field: .endpointModel, prompt: "local-model", editor: editor, focus: focus)
            if !editor.serverModels.isEmpty {
                Picker("Available on this server", selection: Binding(
                    get: { editor.serverModels.contains(editor[.endpointModel]) ? editor[.endpointModel] : "" },
                    set: { editor.useServerModel($0) }
                )) {
                    if !editor.serverModels.contains(editor[.endpointModel]) { Text("Choose…").tag("") }
                    ForEach(editor.serverModels, id: \.self) { Text($0).tag($0) }
                }
            }
            if let hint = editor.modelNameHint { Caption(hint) }
            ConnectionRow(editor: editor)
        }
    }
}

private struct GeminiSection: View {
    @Bindable var editor: SettingsEditor
    var focus: FocusState<SettingsEditor.Field?>.Binding
    @State private var isKeyVisible = false

    private static let models = [
        ("gemini-3.5-flash-lite", "Gemini 3.5 Flash-Lite (recommended)"),
        ("gemini-3.8-flash", "Gemini 3.8 Flash"),
        ("gemini-2.5-flash-lite", "Gemini 2.5 Flash-Lite"),
    ]

    var body: some View {
        Section {
            HStack {
                Group {
                    if isKeyVisible {
                        TextField("API key", text: $editor[.geminiKey], prompt: Text("AIza…"))
                    } else {
                        SecureField("API key", text: $editor[.geminiKey], prompt: Text("AIza…"))
                    }
                }
                .focused(focus, equals: .geminiKey)
                Button(isKeyVisible ? "Hide key" : "Show key", systemImage: isKeyVisible ? "eye.slash" : "eye") { isKeyVisible.toggle() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(isKeyVisible ? "Hide key" : "Show key")
            }
            if let error = editor.keyError { Caption(error, isError: true) }
            Picker("Model", selection: $editor.geminiModel) {
                ForEach(Self.models, id: \.0) { Text($0.1).tag($0.0) }
                if !Self.models.contains(where: { $0.0 == editor.geminiModel }) {
                    Text(editor.geminiModel).tag(editor.geminiModel)
                }
            }
            ConnectionRow(editor: editor)
        } header: {
            Text("Gemini")
        } footer: {
            VStack(alignment: .leading, spacing: Space.xs) {
                Caption("Flash-Lite models are faster and cheaper. Flash is more capable. The key is kept in your Keychain.")
                Link("Get a key from Google AI Studio", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    .foregroundStyle(Color.brand)
                    .font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ConnectionRow: View {
    let editor: SettingsEditor

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            switch editor.connection {
            case nil:
                Text("Connection").foregroundStyle(.primary)
            case .testing:
                ProgressView().controlSize(.small)
                Text("Testing…").foregroundStyle(.secondary)
            case .succeeded:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                Text("Connected")
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(message).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if editor.provider == .endpoint, ServerAddress.lacksPath(editor[.endpoint]) {
                        Caption("Most servers need /v1 at the end of the address.")
                    }
                }
            }
            Spacer(minLength: Space.m)
            if editor.connection == .testing {
                Button("Cancel") { editor.clearConnection() }
            } else {
                Button("Test connection") { editor.testConnection() }
                    .keyboardShortcut("t", modifiers: [.command, .control])
                    .help("Test connection (⌃⌘T)")
            }
        }
        .accessibilityElement(children: .contain)
    }
}

private struct TunnelSection: View {
    @Bindable var editor: SettingsEditor
    var focus: FocusState<SettingsEditor.Field?>.Binding
    @State private var isChoosingKey = false

    var body: some View {
        Section {
            Toggle(isOn: $editor.usesTunnel) {
                Text("Reach the server through SSH")
                Text("For a model running on another computer you can sign in to.").foregroundStyle(.secondary)
            }
            if editor.usesTunnel {
                Group {
                    SettingField("Host", field: .tunnelHost, prompt: "192.168.1.20 or a name", editor: editor, focus: focus)
                    SettingField("User", field: .tunnelUser, prompt: "User name", editor: editor, focus: focus)
                    SettingField("SSH port", field: .tunnelPort, prompt: "22", editor: editor, focus: focus)
                    HStack {
                        SettingField("Key file", field: .tunnelKeyPath, prompt: "~/.ssh/id_ed25519", editor: editor, focus: focus)
                        Button("Choose…") { isChoosingKey = true }
                    }
                    SettingField("Model’s port on the server", field: .tunnelRemotePort, prompt: "8000", editor: editor, focus: focus)
                    SettingField("Port on this Mac", field: .tunnelLocalPort, prompt: "8000", editor: editor, focus: focus)
                }
                .disabled(editor.isTunnelConnected || editor.tunnel == .connecting)
                status
            }
        }
        .fileImporter(isPresented: $isChoosingKey, allowedContentTypes: [.item]) { result in
            guard case .success(let url) = result else { return }
            editor[.tunnelKeyPath] = (url.path as NSString).abbreviatingWithTildeInPath
            editor.commit()
        }
        .fileDialogBrowserOptions([.includeHiddenFiles])
        .fileDialogDefaultDirectory(FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh"))
    }

    private var status: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.s) {
            switch editor.tunnel {
            case .connecting:
                ProgressView().controlSize(.small)
                Text("Connecting…").foregroundStyle(.secondary)
            case .connected(let port):
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                Text("Connected on localhost:\(String(port))")
            case .disconnected, .failed:
                if let error = editor.tunnelError {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red).accessibilityHidden(true)
                    Text(error).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                } else {
                    Text("Not connected").foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Space.m)
            switch editor.tunnel {
            case .connecting: Button("Cancel") { editor.disconnectTunnel() }
            case .connected: Button("Disconnect") { editor.disconnectTunnel() }
            case .disconnected, .failed:
                Button("Connect") { editor.connectTunnel() }
                    .disabled(!editor.canConnectTunnel)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(editor.canConnectTunnel ? "Connect (⌘Return)" : "Enter a host and user first")
            }
        }
    }
}

/// A labelled text field that explains unusable text once the person leaves it.
private struct SettingField: View {
    let title: String
    let field: SettingsEditor.Field
    let prompt: String
    @Bindable var editor: SettingsEditor
    var focus: FocusState<SettingsEditor.Field?>.Binding

    init(_ title: String, field: SettingsEditor.Field, prompt: String, editor: SettingsEditor, focus: FocusState<SettingsEditor.Field?>.Binding) {
        self.title = title
        self.field = field
        self.prompt = prompt
        self.editor = editor
        self.focus = focus
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            TextField(title, text: $editor[field], prompt: Text(prompt))
                .focused(focus, equals: field)
                .autocorrectionDisabled()
            if focus.wrappedValue != field, let problem = editor.problem(field) {
                Caption(problem, isError: true)
            }
        }
    }
}
