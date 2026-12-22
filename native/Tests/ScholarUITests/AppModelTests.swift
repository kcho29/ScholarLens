import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Test func deletingAProjectKeepsItsDocuments() async throws {
    let model = AppModel(services: .stub())
    await model.load()
    let project = model.addProject(name: "Thesis")
    let document = Document(name: "a.txt", kind: .text, projectID: project.id)
    #expect(await model.addDocument(document, data: Data("hi".utf8)))

    model.deleteProject(project.id)
    await model.flush()

    #expect(model.documents.map(\.projectID) == [nil])
    let saved = try await model.services.store.load()
    #expect(saved.projects.isEmpty)
    #expect(saved.documents.first?.projectID == nil)
}

@MainActor @Test func deletingADocumentRemovesEverythingAttachedToIt() async throws {
    let model = AppModel(services: .stub())
    await model.load()
    let document = Document(name: "a.txt", kind: .text)
    #expect(await model.addDocument(document, data: Data()))
    model.addAnnotation(Annotation(kind: .highlight, page: 1), to: document.id)
    model.setChat([ChatMessage(role: .user, content: "?")], for: .document(document.id))
    model.setReadingPosition(3, for: document.id)

    model.deleteDocument(document.id)
    await model.flush()

    let saved = try await model.services.store.load()
    #expect(saved.annotations.isEmpty && saved.chats.isEmpty && saved.readingPositions.isEmpty)
}

extension AppServices {
    static func stub() -> AppServices {
        let memory = InMemoryStore()
        return .init(store: memory, secrets: memory, extractor: StubExtractor(), importer: StubImporter(), chat: StubChat(), engine: StubEngine(), tunnel: StubTunnel())
    }
}
