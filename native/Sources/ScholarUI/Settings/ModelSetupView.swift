import ScholarCore
import SwiftUI

/// Shown in the chat rail while `AppModel.modelManager.readiness` is not `.ready`.
/// Finds models already on the Mac, or offers a download, and starts the assistant in one click.
struct ModelSetupView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.openSettings) private var openSettings
    @State private var choice: ModelManager.SetupChoice?
    /// Called once the assistant is running.
    var onReady: () -> Void = {}

    var body: some View {
        let manager = app.modelManager
        ScrollView {
            VStack(alignment: .leading, spacing: Space.m) {
                HStack(spacing: Space.m) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 17, weight: .light))
                        .foregroundStyle(Color.brand)
                        .frame(width: 38, height: 38)
                        .background(Color.brand.opacity(0.1), in: .circle)
                        .accessibilityHidden(true)
                    Text("Set up the assistant").font(.screenTitle)
                }
                content(manager)
            }
            .frame(maxWidth: 360, alignment: .leading)
            .padding(Space.l)
            .frame(maxWidth: .infinity)
        }
        .task { await manager.start() }
        .onChange(of: manager.setup) { _, phase in if phase == .done { onReady() } }
    }

    @ViewBuilder private func content(_ manager: ModelManager) -> some View {
        switch manager.setup {
        case .installing:
            var progress: Double? { if case .installing(let value) = manager.engine { value } else { nil } }
            step("Installing the engine", progress: progress, manager: manager)
        case .downloading(let model):
            let progress = manager.downloads[model.id]?.progress ?? 0
            step("Downloading \(model.name)", progress: progress, detail: "\(Int64(Double(model.bytes) * progress).fileSize) of \(model.bytes.fileSize). You can keep reading.", manager: manager)
        case .starting(let name):
            step("Loading \(name)", progress: nil, detail: "The first time can take a minute.", manager: manager)
        case .idle, .failed, .done:
            if manager.readiness == .checking {
                HStack(spacing: Space.s) {
                    ProgressView().controlSize(.small)
                    Text("Looking for models on this Mac…").foregroundStyle(.secondary)
                }
            } else {
                offer(manager)
            }
        }
    }

    private func step(_ title: String, progress: Double?, detail: String? = nil, manager: ModelManager) -> some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(title)
            ProgressView(value: progress.map { min(max($0, 0), 1) }).progressViewStyle(.linear).accessibilityLabel(title)
            if let detail { Caption(detail).monospacedDigit() }
            Button("Cancel") { manager.cancelSetup() }.buttonStyle(SecondaryButtonStyle())
        }
    }

    @ViewBuilder private func offer(_ manager: ModelManager) -> some View {
        let choices = manager.setupChoices
        let current = choice.flatMap { choices.contains($0) ? $0 : nil } ?? choices.first
        if case .failed(let message) = manager.setup { Caption(message, isError: true) }
        if let current {
            Caption(introduction(current))
            if choices.count > 1 {
                Picker("Model", selection: Binding(get: { current }, set: { choice = $0 })) {
                    let local = choices.filter { if case .installed = $0 { true } else { false } }
                    let remote = choices.filter { if case .download = $0 { true } else { false } }
                    if !local.isEmpty { Section("On this Mac") { options(local) } }
                    if !remote.isEmpty { Section("Download") { options(remote) } }
                }
                .labelsHidden()
            } else {
                Text(current.name)
            }
            Caption(details(current, manager: manager))
            Button(actionTitle(current, manager: manager)) { manager.setUp(with: current) }
                .buttonStyle(PrimaryButtonStyle())
                .keyboardShortcut(.return, modifiers: .command)
                .help("Set up the assistant (⌘Return)")
        } else {
            Caption("No models were found on this Mac.")
        }
        Button("Use another server or Gemini…") {
            app.settingsEditor.tab = .models
            openSettings()
        }
        .linkStyle()
    }

    private func options(_ choices: [ModelManager.SetupChoice]) -> some View {
        ForEach(choices, id: \.self) { Text($0.name).tag($0) }
    }

    private func introduction(_ choice: ModelManager.SetupChoice) -> String {
        switch choice {
        case .installed: "A model already on this Mac can answer your questions. Nothing you read leaves this Mac."
        case .download: "Download a model once, and it answers your questions on this Mac. Nothing you read leaves it."
        }
    }

    private func details(_ choice: ModelManager.SetupChoice, manager: ModelManager) -> String {
        var parts = [choice.bytes.fileSize]
        switch choice {
        case .installed(let model):
            if model.source == .lmStudio { parts.append("from LM Studio, used in place") }
        case .download(let model):
            if !model.summary.isEmpty { parts.append(model.summary) }
        }
        if !manager.fitsInMemory(choice.bytes) { parts.append("may be too large for this Mac’s memory") }
        return parts.joined(separator: " · ")
    }

    private func actionTitle(_ choice: ModelManager.SetupChoice, manager: ModelManager) -> String {
        if case .failed = manager.setup { return "Try again" }
        return if case .download = choice { "Download and start" } else { "Start" }
    }
}
