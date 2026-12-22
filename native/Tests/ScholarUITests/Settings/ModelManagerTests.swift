import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Suite struct ModelManagerTests {
    @Test func installStartAndStop() async {
        let engine = FakeEngine(.notInstalled, models: [.gemma])
        let app = await makeApp(engine: engine) { $0.builtInModelPath = LocalModel.gemma.path }
        let manager = app.modelManager
        await manager.start()
        #expect(await eventually { manager.engine == .notInstalled })
        #expect(manager.readiness == .needsSetup)
        manager.installEngine()
        #expect(await eventually { manager.engine == .stopped && !manager.isEngineBusy })
        #expect(manager.readiness == .ready)
        manager.startEngine()
        #expect(await eventually { if case .running = manager.engine { !manager.isEngineBusy } else { false } })
        manager.stopEngine()
        #expect(await eventually { manager.engine == .stopped })
    }

    @Test func installFailureCanBeRetriedAndCancelled() async {
        let gate = Gate()
        let engine = FakeEngine(.notInstalled, installGate: gate)
        await engine.failInstall("The download was damaged. Try again.")
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()
        manager.installEngine()
        #expect(await eventually { manager.engineError == "The download was damaged. Try again." && !manager.isEngineBusy })
        await engine.failInstall(nil)
        await gate.close()
        manager.installEngine()
        #expect(manager.engineError == nil)
        #expect(await eventually { manager.engine == .installing(progress: 0.4) })
        manager.stopEngine()
        #expect(await eventually { manager.engine == .notInstalled && !manager.isEngineBusy })
        #expect(manager.engineError == nil)
        #expect(await !engine.log.contains("stop"))
    }

    @Test func aCrashShowsAndRetryStartsTheModel() async {
        let engine = FakeEngine(models: [.gemma])
        let app = await makeApp(engine: engine) { $0.builtInModelPath = LocalModel.gemma.path }
        let manager = app.modelManager
        await manager.start()
        #expect(await eventually { manager.engine == .stopped })
        await engine.become(.failed("The engine ran out of memory."))
        #expect(await eventually { manager.engineError == "The engine ran out of memory." })
        #expect(manager.readiness == .ready)
        manager.retryEngine()
        #expect(await eventually { if case .running = manager.engine { true } else { false } })
        #expect(await engine.log == ["start \(LocalModel.gemma.path)"])
        #expect(manager.engineError == nil)
    }

    @Test func theFirstDownloadBecomesTheChosenModel() async {
        let app = await makeApp(engine: FakeEngine(catalog: [.small, .large]))
        let manager = app.modelManager
        await manager.start()
        manager.download(.small)
        #expect(await eventually { manager.selected?.name == "Gemma 3 4B" })
        #expect(manager.downloads.isEmpty && manager.installedCopy(of: .small) != nil)
        manager.download(.large)
        #expect(await eventually { manager.installed.count == 2 })
        #expect(manager.selected?.name == "Gemma 3 4B")
    }

    @Test func downloadsStopAndResume() async {
        let engine = FakeEngine(catalog: [.small])
        await engine.script("small", [0.1, 0.42], .hang)
        await engine.script("small", [0.42], .hang)
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()
        manager.download(.small)
        manager.download(.small)
        #expect(await eventually { manager.downloads["small"] == .running(0.42) })
        manager.stopDownload(.small)
        #expect(manager.downloads["small"] == .stopped(0.42))
        // Straight away, while the first attempt is still winding down.
        manager.download(.small)
        #expect(await eventually { await engine.log == ["download small", "download small"] })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(manager.downloads["small"] == .running(0.42))
        manager.stopDownload(.small)
        manager.download(.small)
        #expect(await eventually { manager.installedCopy(of: .small) != nil && manager.downloads.isEmpty })
    }

    @Test func downloadFailuresKeepProgressAndRetry() async {
        let engine = FakeEngine(catalog: [.small])
        await engine.script("small", [0.3], .fail("There is not enough free space."))
        await engine.script("small", [1], .vanish)
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()
        manager.download(.small)
        #expect(await eventually { manager.downloads["small"] == .failed("There is not enough free space.", 0.3) })
        manager.download(.small)
        #expect(await eventually { if case .failed(let text, _) = manager.downloads["small"] { text.contains("could not be found") } else { false } })
        manager.download(.small)
        #expect(await eventually { manager.downloads.isEmpty && manager.selected != nil })
    }

    @Test func onlyOurOwnModelsCanBeDeleted() async {
        let engine = FakeEngine(.running(baseURL: URL(string: "http://127.0.0.1:9/v1")!, modelPath: LocalModel.qwen.path), models: [.gemma, .qwen])
        let app = await makeApp(engine: engine) { $0.builtInModelPath = LocalModel.qwen.path }
        let manager = app.modelManager
        await manager.start()
        #expect(await eventually { manager.engine != nil })
        await manager.delete(.gemma)
        #expect(await engine.log.isEmpty)
        await engine.failDelete("The file is in use.")
        await manager.delete(.qwen)
        #expect(manager.deleteError?.contains("in use") == true && manager.selected == .qwen)
        await engine.failDelete(nil)
        await manager.delete(.qwen)
        #expect(await engine.log.contains("stop"))
        #expect(manager.installed == [.gemma] && app.settings.builtInModelPath == nil)
    }

    @Test func aModelRemovedElsewhereIsNoticed() async {
        let engine = FakeEngine(models: [.gemma])
        let app = await makeApp(engine: engine) { $0.builtInModelPath = LocalModel.gemma.path }
        let manager = app.modelManager
        await manager.start()
        #expect(!manager.isSelectionMissing)
        await engine.setModels([])
        await manager.refresh()
        #expect(await eventually { manager.isSelectionMissing && manager.readiness == .needsSetup })
    }

    @Test func setupPrefersModelsOnTheMacThatFit() async {
        let app = await makeApp(engine: FakeEngine(models: [.embedding, .huge, .gemma, .qwen], catalog: [.large, .small]))
        let manager = ModelManager(app: app, memory: 14_000_000_000)
        await manager.start()
        #expect(manager.setupChoices == [.installed(.qwen), .installed(.gemma), .installed(.huge), .download(.small), .download(.large)])
    }

    @Test func setupUsesAnInstalledModelInOneStep() async {
        let engine = FakeEngine(.notInstalled, models: [.gemma])
        let app = await makeApp(engine: engine) { $0.provider = .endpoint }
        let manager = app.modelManager
        await manager.start()
        manager.setUp(with: .installed(.gemma))
        manager.setUp(with: .installed(.gemma))
        #expect(await eventually { manager.setup == .done })
        #expect(await engine.log == ["install", "start \(LocalModel.gemma.path)"])
        #expect(app.settings.provider == .builtIn && manager.selected == .gemma && manager.readiness == .ready)
    }

    @Test func setupDownloadsWhenNothingIsInstalled() async {
        let engine = FakeEngine(.notInstalled, catalog: [.small])
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()
        manager.setUp(with: .download(.small))
        #expect(await eventually { manager.setup == .done })
        #expect(await engine.log == ["install", "download small", "start /models/small-4b.gguf"])
    }

    @Test func aChoiceMadeDuringSetupIsKept() async {
        let install = Gate(open: false)
        let app = await makeApp(engine: FakeEngine(.notInstalled, catalog: [.small], installGate: install))
        let manager = app.modelManager
        await manager.start()
        manager.setUp(with: .download(.small))
        app.updateSettings { $0.provider = .gemini }
        await install.open()
        #expect(await eventually { manager.setup == .idle })
        #expect(app.settings.provider == .gemini && app.settings.builtInModelPath == nil)
    }

    @Test func aFailedSetupSavesNothingAndCanBeRetried() async {
        let engine = FakeEngine(models: [.gemma])
        await engine.failStart("This model needs more memory than is free.")
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()
        #expect(await eventually { manager.engine == .stopped })
        manager.setUp(with: .installed(.gemma))
        #expect(await eventually { manager.setup == .failed("This model needs more memory than is free.") })
        #expect(app.settings.builtInModelPath == nil && manager.readiness == .needsSetup)
        await engine.failStart(nil)
        manager.setUp(with: .installed(.gemma))
        #expect(await eventually { manager.setup == .done })
    }

    @Test func setupCanBeCancelledAtEveryStep() async {
        let install = Gate(open: false), start = Gate(open: false)
        let engine = FakeEngine(.notInstalled, catalog: [.small], installGate: install, startGate: start)
        await engine.script("small", [0.2], .hang)
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()

        manager.setUp(with: .download(.small))
        #expect(await eventually { manager.engine == .installing(progress: 0.4) })
        manager.cancelSetup()
        #expect(await eventually { manager.setup == .idle })

        await install.open()
        manager.setUp(with: .download(.small))
        #expect(await eventually { manager.downloads["small"] == .running(0.2) })
        manager.cancelSetup()
        #expect(await eventually { manager.setup == .idle && manager.downloads["small"] == .stopped(0.2) })

        manager.setUp(with: .download(.small))
        #expect(await eventually { manager.engine == .starting })
        manager.cancelSetup()
        #expect(await eventually { manager.setup == .idle && manager.engine == .stopped })
        #expect(app.settings.builtInModelPath == nil)
    }

    @Test func pausingASetupDownloadInSettingsReturnsToTheStart() async {
        let engine = FakeEngine(catalog: [.small])
        await engine.script("small", [0.2], .hang)
        let app = await makeApp(engine: engine)
        let manager = app.modelManager
        await manager.start()
        manager.setUp(with: .download(.small))
        #expect(await eventually { manager.downloads["small"] == .running(0.2) })
        manager.stopDownload(.small)
        #expect(await eventually { manager.setup == .idle })
        #expect(manager.downloads["small"] == .stopped(0.2))
    }

    @Test func otherProvidersNeedNoSetup() async {
        let app = await makeApp(engine: FakeEngine(.notInstalled)) { $0.provider = .gemini }
        #expect(app.modelManager.readiness == .ready)
    }
}
