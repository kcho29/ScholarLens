import Foundation
import Observation
import ScholarCore

/// The built-in engine and its models. One per app, so a download keeps going when Settings closes
/// and the chat rail shows the same progress.
@MainActor @Observable
final class ModelManager {
    enum Download: Equatable {
        case running(Double)
        case stopped(Double)
        case failed(String, Double)

        var progress: Double {
            switch self {
            case .running(let progress), .stopped(let progress), .failed(_, let progress): progress
            }
        }
        var isRunning: Bool { if case .running = self { true } else { false } }
    }

    /// Whether the built-in assistant can answer.
    enum Readiness { case checking, needsSetup, ready }

    enum SetupChoice: Hashable {
        case installed(LocalModel)
        case download(DownloadableModel)

        var name: String {
            switch self {
            case .installed(let model): model.name
            case .download(let model): model.name
            }
        }
        var bytes: Int64 {
            switch self {
            case .installed(let model): model.bytes
            case .download(let model): model.bytes
            }
        }
    }

    enum SetupPhase: Equatable { case idle, installing, downloading(DownloadableModel), starting(String), failed(String), done }

    /// nil until the engine first reports.
    private(set) var engine: EngineState?
    /// Why the last install or start failed, until the next attempt.
    private(set) var engineError: String?
    private(set) var installed: [LocalModel] = []
    private(set) var hasLoaded = false
    private(set) var downloads: [String: Download] = [:]
    private(set) var setup: SetupPhase = .idle
    var deleteError: String?
    let catalog: [DownloadableModel]

    @ObservationIgnored private unowned let app: AppModel
    @ObservationIgnored private let memory: Int64
    @ObservationIgnored private var watcher: Task<Void, Never>?
    @ObservationIgnored private var engineTask: Task<Void, Never>?
    @ObservationIgnored private var setupTask: Task<Void, Never>?
    @ObservationIgnored private var attempts: [String: (id: UUID, task: Task<LocalModel, Error>)] = [:]
    @ObservationIgnored private var wasInstalled = false

    init(app: AppModel, memory: Int64 = Int64(clamping: ProcessInfo.processInfo.physicalMemory)) {
        self.app = app
        self.memory = memory
        catalog = app.services.engine.catalog()
    }

    /// Starts following the engine and looks for models. Call whenever a view appears.
    func start() async {
        if watcher == nil {
            let states = app.services.engine.states()
            watcher = Task { [weak self] in
                for await state in states { self?.engineChanged(to: state) }
            }
        }
        await refresh()
    }

    func refresh() async {
        installed = await app.services.engine.installedModels()
        hasLoaded = true
    }

    private func engineChanged(to state: EngineState) {
        engine = state
        switch state {
        case .stopped, .starting: wasInstalled = true
        case .running:
            wasInstalled = true
            engineError = nil
        case .notInstalled: wasInstalled = false
        case .failed(let message): engineError = message
        case .installing: break
        }
    }

    // MARK: Choosing

    var selected: LocalModel? {
        installed.first { $0.path == app.settings.builtInModelPath }
    }

    /// The chosen file has been moved or deleted since.
    var isSelectionMissing: Bool {
        hasLoaded && app.settings.builtInModelPath != nil && selected == nil
    }

    func choose(_ model: LocalModel) {
        app.updateSettings { $0.builtInModelPath = model.path }
    }

    var readiness: Readiness {
        if app.settings.provider != .builtIn { return .ready }
        guard hasLoaded, engine != nil else { return .checking }
        return wasInstalled && selected != nil ? .ready : .needsSetup
    }

    /// Leaves room for the system and the conversation next to the model's own weights.
    func fitsInMemory(_ bytes: Int64) -> Bool { bytes <= memory / 10 * 6 }

    /// Models on the Mac first, best guess first, then what can be downloaded.
    var setupChoices: [SetupChoice] {
        // LM Studio ships an embedding model, which cannot chat.
        let installed = installed.filter { !$0.name.localizedCaseInsensitiveContains("embed") }
        let fitting = installed.filter { fitsInMemory($0.bytes) }.sorted { $0.bytes > $1.bytes }
        let large = installed.filter { !fitsInMemory($0.bytes) }.sorted { $0.bytes < $1.bytes }
        var local = fitting + large
        if let selected { local.removeAll { $0 == selected }; local.insert(selected, at: 0) }
        let remote = catalog.filter { installedCopy(of: $0) == nil }
        let remoteOrdered = remote.filter { fitsInMemory($0.bytes) } + remote.filter { !fitsInMemory($0.bytes) }
        return local.map(SetupChoice.installed) + remoteOrdered.map(SetupChoice.download)
    }

    // MARK: Engine

    var isEngineBusy: Bool { engineTask != nil }

    func installEngine() {
        runEngineTask { try await $0.install() }
    }

    func retryEngine() { selected == nil ? installEngine() : startEngine() }

    /// Loads the chosen model now, instead of at the next question.
    func startEngine() {
        guard let selected else { return }
        let needsInstall = !wasInstalled
        runEngineTask {
            if needsInstall { try await $0.install() }
            _ = try await $0.ensureRunning(modelPath: selected.path)
        }
    }

    /// Loads the chosen model while the reader starts on a document, so that the first question does not wait for it.
    /// Does nothing unless everything is set up. A failure is left for the first question to report.
    func warmUp() async {
        guard app.settings.provider == .builtIn, app.settings.builtInModelPath != nil else { return }
        await start()
        let service = app.services.engine
        var states = service.states().makeAsyncIterator()
        let state = await states.next()
        // The reader may have changed the settings meanwhile.
        guard app.settings.provider == .builtIn, let selected else { return }
        switch state {
        // In any other state it would install, interrupt a start or repeat one that has just failed.
        case .stopped, .running: _ = try? await service.ensureRunning(modelPath: selected.path)
        default: break
        }
    }

    /// Also cancels an install or a start in progress.
    func stopEngine() {
        let isInstalling = if case .installing = engine { true } else { false }
        let running = engineTask
        running?.cancel()
        guard !isInstalling else { return }
        let engine = app.services.engine
        Task {
            await engine.stop()
            await running?.value
        }
    }

    private func runEngineTask(_ work: @escaping @Sendable (any ModelEngine) async throws -> Void) {
        guard engineTask == nil else { return }
        engineError = nil
        let engine = app.services.engine
        engineTask = Task { [weak self] in
            do { try await work(engine) }
            catch { if !Task.isCancelled { self?.engineError = error.localizedDescription } }
            self?.engineTask = nil
        }
    }

    // MARK: Downloads

    func installedCopy(of model: DownloadableModel) -> LocalModel? {
        installed.first { ($0.path as NSString).lastPathComponent == model.url.lastPathComponent }
    }

    /// Starts, resumes or retries. The first model to arrive becomes the chosen one.
    func download(_ model: DownloadableModel) {
        let task = startDownload(model)
        Task { [weak self] in
            guard let file = try? await task.value, let self, selected == nil else { return }
            choose(file)
        }
    }

    /// Keeps the partial file, so the next attempt resumes.
    func stopDownload(_ model: DownloadableModel) {
        guard let attempt = attempts[model.id], downloads[model.id]?.isRunning == true else { return }
        attempt.task.cancel()
        downloads[model.id] = .stopped(downloads[model.id]?.progress ?? 0)
    }

    private func startDownload(_ model: DownloadableModel) -> Task<LocalModel, Error> {
        let previous = attempts[model.id]?.task
        if let previous, !previous.isCancelled { return previous }
        downloads[model.id] = .running(downloads[model.id]?.progress ?? 0)
        let id = UUID()
        let service = app.services.engine
        let task = Task { [weak self] in
            // Let a cancelled attempt let go of the partial file first.
            _ = await previous?.result
            do {
                try Task.checkCancellation()
                for try await value in service.download(model) { self?.advance(model, to: value) }
                // A cancelled stream ends without throwing.
                try Task.checkCancellation()
                await self?.refresh()
                guard let file = self?.installedCopy(of: model) else {
                    throw SetupError("The download finished, but the model could not be found. Try again.")
                }
                self?.finish(id, of: model, as: nil)
                return file
            } catch {
                let reached = self?.downloads[model.id]?.progress ?? 0
                self?.finish(id, of: model, as: Task.isCancelled ? .stopped(reached) : .failed(error.localizedDescription, reached))
                throw error
            }
        }
        attempts[model.id] = (id, task)
        return task
    }

    private func advance(_ model: DownloadableModel, to value: Double) {
        guard !Task.isCancelled else { return }
        let value = min(max(value, 0), 1)
        // Finer steps than this only cost redraws.
        if let current = downloads[model.id]?.progress, value != 1, abs(value - current) < 0.001 { return }
        downloads[model.id] = .running(value)
    }

    /// Ignores an attempt that has already been replaced by a newer one.
    private func finish(_ id: UUID, of model: DownloadableModel, as state: Download?) {
        guard attempts[model.id]?.id == id else { return }
        attempts[model.id] = nil
        downloads[model.id] = state
    }

    // MARK: Deleting

    func canDelete(_ model: LocalModel) -> Bool { model.source == .scholarLens }

    func delete(_ model: LocalModel) async {
        guard canDelete(model) else { return }
        let service = app.services.engine
        if case .running(_, model.path) = engine { await service.stop() }
        do {
            try await service.delete(model)
            if app.settings.builtInModelPath == model.path { app.updateSettings { $0.builtInModelPath = nil } }
        } catch {
            deleteError = "“\(model.name)” could not be deleted. \(error.localizedDescription)"
        }
        await refresh()
    }

    // MARK: First run

    /// Everything needed to get from nothing to a running assistant. The choice is saved only once it works.
    func setUp(with choice: SetupChoice) {
        guard setupTask == nil else { return }
        engineError = nil
        setup = wasInstalled ? .starting(choice.name) : .installing
        let service = app.services.engine
        let provider = app.settings.provider, path = app.settings.builtInModelPath
        setupTask = Task { [weak self] in
            do {
                if self?.wasInstalled == false { try await service.install() }
                try Task.checkCancellation()
                let model: LocalModel
                switch choice {
                case .installed(let local): model = local
                case .download(let remote):
                    guard let download = self?.startDownload(remote) else { return }
                    self?.setup = .downloading(remote)
                    model = try await withTaskCancellationHandler { try await download.value } onCancel: { download.cancel() }
                }
                try Task.checkCancellation()
                // A download takes a while. Whatever was chosen in Settings since then counts.
                guard let settings = self?.app.settings, settings.provider == provider, settings.builtInModelPath == path else {
                    self?.setup = .idle
                    self?.setupTask = nil
                    return
                }
                self?.setup = .starting(model.name)
                _ = try await service.ensureRunning(modelPath: model.path)
                try Task.checkCancellation()
                self?.app.updateSettings { $0.provider = .builtIn; $0.builtInModelPath = model.path }
                self?.wasInstalled = true
                self?.setup = .done
            } catch {
                // Stopping the download from Settings lands here too: go back to the start, not to an error.
                self?.setup = Task.isCancelled || error is CancellationError ? .idle : .failed(error.localizedDescription)
            }
            self?.setupTask = nil
        }
    }

    func cancelSetup() {
        setupTask?.cancel()
        guard case .starting = setup else { return }
        let service = app.services.engine
        Task { await service.stop() }
    }
}

struct SetupError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
