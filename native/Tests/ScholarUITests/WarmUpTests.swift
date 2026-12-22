import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

/// Opening a document loads the model, so that the first question does not wait for it.
@MainActor struct WarmUpTests {
    private func open(_ engine: FakeEngine, _ settings: @escaping (inout AppSettings) -> Void) async -> AppModel {
        let app = await makeApp(engine: engine, settings: settings)
        app.open(Document(name: "a.txt", kind: .text))
        return app
    }

    @Test func openingADocumentStartsTheChosenModel() async {
        let engine = FakeEngine(.stopped, models: [.gemma, .qwen])
        let app = await open(engine) { $0.builtInModelPath = LocalModel.qwen.path }
        #expect(await eventually { await engine.log == ["start " + LocalModel.qwen.path] })
        #expect(app.modelManager.engineError == nil)
    }

    @Test func nothingIsInstalledDownloadedOrStartedWithoutASetUpModel() async {
        let cases: [(FakeEngine, (inout AppSettings) -> Void)] = [
            (FakeEngine(.notInstalled, models: [.qwen]), { $0.builtInModelPath = LocalModel.qwen.path }),
            (FakeEngine(.installing(progress: 0.5), models: [.qwen]), { $0.builtInModelPath = LocalModel.qwen.path }),
            (FakeEngine(.failed("Out of memory."), models: [.qwen]), { $0.builtInModelPath = LocalModel.qwen.path }),
            // The file is gone.
            (FakeEngine(.stopped, models: [.gemma]), { $0.builtInModelPath = LocalModel.qwen.path }),
            (FakeEngine(.stopped, models: [.qwen]), { _ in }),
            (FakeEngine(.stopped, models: [.qwen]), { $0.provider = .endpoint; $0.builtInModelPath = LocalModel.qwen.path }),
            (FakeEngine(.stopped, models: [.qwen]), { $0.provider = .gemini; $0.builtInModelPath = LocalModel.qwen.path }),
        ]
        for (engine, settings) in cases {
            let app = await makeApp(engine: engine, settings: settings)
            await app.modelManager.warmUp()
            #expect(await engine.log.isEmpty)
        }
    }

    @Test func aModelThatFailsToLoadIsNotReportedBeforeAnyoneAsks() async {
        let engine = FakeEngine(.stopped, models: [.qwen])
        await engine.failStart("Out of memory.")
        let app = await open(engine) { $0.builtInModelPath = LocalModel.qwen.path }
        #expect(await eventually { await engine.log.count == 1 })
        #expect(app.errorMessage == nil)
    }
}
