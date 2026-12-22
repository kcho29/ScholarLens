import Foundation
import ScholarCore
import Testing
@testable import ScholarUI

@MainActor @Suite struct AnnotationEditorTests {
    let model = AppModel(services: .stub())
    let undo = UndoManager()
    let session: ReaderSession
    let editor: AnnotationEditor

    init() async {
        undo.groupsByEvent = false
        await model.load()
        let document = Document(name: "Paper.pdf", kind: .pdf)
        _ = await model.addDocument(document, data: Data())
        session = ReaderSession(document: document, fileURL: URL(filePath: "/dev/null"), page: 1)
        editor = AnnotationEditor(model: model, session: session) { [undo] in undo }
    }

    var saved: [Annotation] { model.annotations(for: session.document.id) }

    func step(_ change: () -> Void) {
        undo.beginUndoGrouping()
        change()
        undo.endUndoGrouping()
    }

    let passage = TextSelection(text: "  attention \n", page: 3, rects: [PercentRect(x: 1, y: 2, width: 3, height: 4)])

    @Test(arguments: [
        (SelectionAction.highlight(.pink), Annotation.Kind.highlight, HighlightColor.pink, "", String?.none),
        (.comment(" why? "), .comment, .yellow, "why?", nil),
        (.define, .assistant(.define), .yellow, "", nil),
        (.explain("  "), .assistant(.explain), .yellow, "", nil),
        (.explain(" simply "), .assistant(.explain), .yellow, "", "simply"),
        (.crossReference, .assistant(.crossReference), .yellow, "", nil),
    ])
    func recordsHoldWhatTheWebAppStores(action: SelectionAction, kind: Annotation.Kind, color: HighlightColor, note: String, prompt: String?) throws {
        step { editor.perform(action, on: passage) }
        let item = try #require(saved.first)
        #expect(item.kind == kind && item.color == color && item.note == note && item.prompt == prompt)
        #expect(item.text == "attention" && item.page == 3 && item.rects == passage.rects)
        #expect(item.messages.map(\.role) == (kind.isAssistant ? [.user] : []) && item.frame == nil && item.continuation == nil)
        #expect(session.activeAnnotationID == item.id && session.railTab == .marginalia)
    }

    @Test func nothingIsStoredForBlankInput() {
        editor.perform(.comment(" \n"), on: passage)
        editor.perform(.define, on: TextSelection(text: " \n ", page: 1))
        #expect(saved.isEmpty && !undo.canUndo)
    }

    @Test func undoingADeletionRestoresTheThreadInPlace() {
        step { editor.perform(.highlight(.green), on: passage) }
        step { editor.perform(.define, on: passage) }
        step { editor.perform(.highlight(.blue), on: passage) }
        let thread = saved[1].id
        model.updateAnnotation(thread, in: session.document.id) { $0.messages = [ChatMessage(role: .assistant, content: "A reply")] }
        let before = saved
        session.activeAnnotationID = thread

        step { editor.delete(thread) }
        #expect(session.activeAnnotationID == nil && saved.count == 2)
        undo.undo()
        #expect(saved == before)
        // Reopening it would send the question again.
        #expect(session.activeAnnotationID == nil)
        undo.redo()
        #expect(saved.map(\.id) == [before[0].id, before[2].id])
    }

    @Test func redoingAnAdditionKeepsRepliesThatArrived() {
        step { editor.perform(.define, on: passage) }
        model.updateAnnotation(saved[0].id, in: session.document.id) { $0.messages = [ChatMessage(role: .assistant, content: "A reply")] }
        undo.undo()
        #expect(saved.isEmpty && session.activeAnnotationID == nil)
        undo.redo()
        #expect(saved.first?.messages.count == 1)
    }

    @Test func fieldChangesUndoWithoutTouchingOtherFields() {
        step { editor.add(Annotation(kind: .textBox, page: 1, frame: PercentRect(x: 1, y: 1, width: 0, height: 0), note: "a"), actionName: "Add Note") }
        let id = saved[0].id, moved = PercentRect(x: 9, y: 9, width: 0, height: 0)
        step { editor.setNote("b", of: id) }
        step { editor.setFrame(moved, of: id) }
        step { editor.setColor(.pink, of: id) }
        model.updateAnnotation(id, in: session.document.id) { $0.note = "typed elsewhere" }
        undo.undo()
        undo.undo()
        #expect(saved[0].color == .yellow && saved[0].frame?.x == 1 && saved[0].note == "typed elsewhere")
        undo.redo()
        #expect(saved[0].frame == moved)
        #expect(undo.undoActionName == "Move Note")
    }

    @Test func deletingEverythingIsOneStepAndIsSaved() async throws {
        for color in HighlightColor.allCases { step { editor.perform(.highlight(color), on: passage) } }
        let before = saved
        step { editor.deleteAll() }
        #expect(saved.isEmpty && session.activeAnnotationID == nil)
        await model.flush()
        #expect(try await model.services.store.load().annotations[session.document.id, default: []].isEmpty)
        undo.undo()
        #expect(saved == before)
        await model.flush()
        #expect(try await model.services.store.load().annotations[session.document.id]?.count == before.count)
    }

    @Test func undoingDeleteAllKeepsWhatArrivedSince() {
        step { editor.perform(.highlight(.green), on: passage) }
        let before = saved
        step { editor.deleteAll() }
        let imported = Annotation(kind: .highlight, page: 2, text: "imported")
        model.setAnnotations([imported], for: session.document.id)
        undo.undo()
        #expect(saved == before + [imported])
        undo.redo()
        #expect(saved.isEmpty)
        undo.undo()
        #expect(saved == before + [imported])
    }

    @Test func undoCannotReviveADeletedDocument() {
        step { editor.perform(.highlight(.green), on: passage) }
        step { editor.delete(saved[0].id) }
        model.deleteDocument(session.document.id)
        undo.undo()
        #expect(model.annotations.isEmpty)
    }
}
