import ScholarCore
import SwiftUI

/// Engine status, installed models and downloads, as sections of the Models form.
struct ModelManagerSections: View {
    @Bindable var manager: ModelManager
    @State private var deleting: LocalModel?

    var body: some View {
        Section("Engine") { EngineRow(manager: manager) }
        Section {
            if manager.isSelectionMissing {
                Label("The model you chose is no longer on this Mac. Choose another.", systemImage: "exclamationmark.triangle")
            }
            if manager.installed.isEmpty {
                Text(manager.hasLoaded ? "None yet. Download one below." : "Looking for models…").foregroundStyle(.secondary)
            }
            ForEach(manager.installed) { InstalledRow(model: $0, manager: manager, deleting: $deleting) }
        } header: {
            Text("Models on this Mac")
        } footer: {
            if manager.installed.contains(where: { $0.source == .lmStudio }) {
                Caption("LM Studio’s models are used where they are. Remove them in LM Studio.")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { model in
            Button("Delete", role: .destructive) { Task { await manager.delete(model) } }
        } message: { model in
            Text("This frees \(model.bytes.fileSize). You can download it again later.")
        }
        .alert("Model not deleted", isPresented: Binding(get: { manager.deleteError != nil }, set: { if !$0 { manager.deleteError = nil } })) {
            Button("OK") {}
        } message: {
            Text(manager.deleteError ?? "")
        }
        let available = manager.catalog.filter { manager.installedCopy(of: $0) == nil }
        if !available.isEmpty {
            Section("Available to download") {
                ForEach(available) { DownloadRow(model: $0, manager: manager) }
            }
        }
    }
}

private struct EngineRow: View {
    let manager: ModelManager

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(title)
                if let detail { Caption(detail) }
                if let error = manager.engineError { Caption(error, isError: true) }
                if case .installing(let progress) = manager.engine {
                    ProgressView(value: min(max(progress, 0), 1)).accessibilityLabel("Installing the engine")
                }
            }
            Spacer(minLength: Space.m)
            action
        }
    }

    private var title: String {
        switch manager.engine {
        case nil: "Checking…"
        case .notInstalled: "Not installed"
        case .installing: "Installing…"
        case .stopped: "Ready"
        case .starting: "Loading the model…"
        case .running: "Running"
        case .failed: "Stopped"
        }
    }

    private var detail: String? {
        switch manager.engine {
        case .notInstalled: return "A one-time download that lets ScholarLens run models itself."
        case .stopped: return manager.selected == nil ? "Choose a model to use it." : "Starts by itself when you ask something."
        case .running(_, let path):
            let name = manager.installed.first { $0.path == path }?.name ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            if let selected = manager.selected, selected.path != path {
                return "\(name) is loaded. Your next question uses \(selected.name)."
            }
            return name
        default: return nil
        }
    }

    @ViewBuilder private var action: some View {
        switch manager.engine {
        case nil: EmptyView()
        case .notInstalled: Button("Install") { manager.installEngine() }.disabled(manager.isEngineBusy)
        case .installing: Button("Cancel") { manager.stopEngine() }
        case .stopped: Button("Start now") { manager.startEngine() }.disabled(manager.selected == nil || manager.isEngineBusy)
        case .starting: Button("Cancel") { manager.stopEngine() }
        case .running: Button("Stop") { manager.stopEngine() }.help("Frees the memory the model uses")
        case .failed: Button("Try again") { manager.retryEngine() }.disabled(manager.isEngineBusy)
        }
    }
}

private struct InstalledRow: View {
    let model: LocalModel
    let manager: ModelManager
    @Binding var deleting: LocalModel?

    private var isChosen: Bool { manager.selected == model }

    var body: some View {
        HStack(spacing: Space.s) {
            Button { manager.choose(model) } label: {
                HStack(spacing: Space.s) {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .opacity(isChosen ? 1 : 0)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.name).lineLimit(1).truncationMode(.middle)
                        Caption(details)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Use \(model.name)")
            .accessibilityAddTraits(isChosen ? .isSelected : [])
            if manager.canDelete(model) {
                Button("Delete \(model.name)", systemImage: "trash") { deleting = model }
                    .labelStyle(.iconOnly)
                    .buttonStyle(QuietIconStyle())
                    .help("Delete this model")
            }
        }
    }

    private var details: String {
        var parts = [model.bytes.fileSize]
        switch model.source {
        case .lmStudio: parts.append("from LM Studio")
        case .other: parts.append("from another app")
        case .scholarLens: break
        }
        if model.projectorPath != nil { parts.append("reads images") }
        if !manager.fitsInMemory(model.bytes) { parts.append("may be too large for this Mac’s memory") }
        return parts.joined(separator: ", ")
    }
}

private struct DownloadRow: View {
    let model: DownloadableModel
    let manager: ModelManager

    var body: some View {
        let state = manager.downloads[model.id]
        HStack(alignment: .firstTextBaseline, spacing: Space.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.name)
                Caption(model.summary)
                switch state {
                case nil:
                    if !manager.fitsInMemory(model.bytes) { Caption("May be too large for this Mac’s memory.") }
                case .running(let progress):
                    ProgressView(value: progress).accessibilityLabel("Downloading \(model.name)")
                    Caption(amount(progress)).monospacedDigit()
                case .stopped(let progress):
                    Caption("Paused at \(progress.wholePercent)")
                case .failed(let message, _):
                    Caption(message, isError: true)
                }
            }
            Spacer(minLength: Space.m)
            if state == nil { Text(model.bytes.fileSize).foregroundStyle(.secondary).monospacedDigit() }
            switch state {
            case nil: Button("Download") { manager.download(model) }.accessibilityLabel("Download \(model.name)")
            case .running: Button("Pause") { manager.stopDownload(model) }.accessibilityLabel("Pause \(model.name)")
            case .stopped: Button("Resume") { manager.download(model) }.accessibilityLabel("Resume \(model.name)")
            case .failed: Button("Try again") { manager.download(model) }.accessibilityLabel("Download \(model.name) again")
            }
        }
    }

    private func amount(_ progress: Double) -> String {
        "\(Int64(Double(model.bytes) * progress).fileSize) of \(model.bytes.fileSize)"
    }
}

extension Int64 {
    var fileSize: String { formatted(.byteCount(style: .file)) }
}

extension Double {
    /// Rounded down, so nothing reads 100% before it is done.
    var wholePercent: String { "\(Int(self * 100))%" }
}
