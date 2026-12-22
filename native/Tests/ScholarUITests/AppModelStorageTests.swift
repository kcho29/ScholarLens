import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Test func theLibrarySurvivesARelaunch() async throws {
    let root = FileManager.default.temporaryDirectory.appending(path: "ScholarLensTests-" + UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    var services = AppServices.stub()
    services.store = FileLibraryStore(root: root)

    let model = AppModel(services: services)
    await model.load()
    let project = model.addProject(name: "Thesis")
    let document = Document(name: "a.txt", kind: .text, projectID: project.id)
    #expect(await model.addDocument(document, data: Data("hi".utf8)))
    model.addAnnotation(Annotation(kind: .comment, page: 1, note: "n"), to: document.id)
    for page in 2...30 { model.setReadingPosition(page, for: document.id) }
    model.updateSettings { $0.appearance = .dark }
    await model.flush()

    services.store = FileLibraryStore(root: root)
    let relaunched = AppModel(services: services)
    await relaunched.load()
    #expect(relaunched.projects.map(\.name) == ["Thesis"])
    #expect(relaunched.documents.map(\.projectID) == [project.id])
    #expect(relaunched.annotations(for: document.id).map(\.note) == ["n"])
    #expect(relaunched.readingPositions[document.id] == 30)
    #expect(relaunched.settings.appearance == .dark)
    #expect(relaunched.errorMessage == nil)
}

/// BUG-53: a change made while quitting already waits for earlier ones.
@MainActor @Test func flushingWaitsForChangesMadeMeanwhile() async throws {
    var missed = 0, tried = 0
    for _ in 0..<100 {
        let store = InMemoryStore()
        var services = AppServices.stub()
        services.store = store
        let model = AppModel(services: services)
        await model.load()
        model.addProject(name: "first")
        var hasFinished = false
        let quitting = Task {
            await model.flush()
            hasFinished = true
        }
        await Task.yield()
        // On a busy Mac the first write can be over already. Then this is not a change made meanwhile.
        if hasFinished { continue }
        tried += 1
        for name in ["second", "third", "fourth"] { model.addProject(name: name) }
        await quitting.value
        if await store.load().projects.count != 4 { missed += 1 }
    }
    #expect(missed == 0 && tried > 0)
}
