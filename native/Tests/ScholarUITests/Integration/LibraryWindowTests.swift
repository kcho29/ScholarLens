import AppKit
import ScholarCore
import Testing
@testable import ScholarUI

/// The library in the main window.
extension WholeWindow { @MainActor @Suite(.serialized) struct LibraryWindowTests {
    @Test func movingFromAllDocumentsOffersUndo() async throws {
        let w = try await WholeWindowHost()
        let project = w.app.addProject(name: "Thesis"), file = try TestPDF.numbered(2)
        let first = try await w.add(file, name: "One.pdf"), second = try await w.add(file, name: "Two.pdf")
        w.library.library.selection = [first.id, second.id]
        await w.wait()
        #expect(w.control("Undo") == nil)
        w.library.library.move([first.id, second.id], to: project.id, announce: true)
        await w.wait()
        #expect(w.shows("Moved 2 documents to “Thesis”") && w.shows("2 selected"))
        #expect(await w.press("Undo"))
        #expect(w.app.documents(in: project.id).isEmpty)

        // The Edit menu's Undo, also while reading.
        w.library.library.move([first.id], to: project.id, announce: true)
        await w.wait()
        w.undo.undo()
        #expect(w.app.documents(in: project.id).isEmpty)
        try await w.open(first)
        w.library.library.move([first.id], to: project.id, announce: true)
        await w.wait()
        #expect(await w.press("Undo"))
        #expect(w.app.documents(in: project.id).isEmpty)
        await w.close()
    }

    /// AppKit puts them back in the corner whenever the title changes.
    @Test func theWindowButtonsStayInPlaceWhenTheTitleChanges() async throws {
        let w = try await WholeWindowHost()
        w.window.styleMask.insert([.closable, .miniaturizable])
        let project = w.app.addProject(name: "Thesis")
        NotificationCenter.default.post(name: NSWindow.didUpdateNotification, object: w.window)
        let close = try #require(w.window.standardWindowButton(.closeButton))
        #expect(close.frame.minX == 24)
        // Seen at the moment of the change, before the window updates.
        var places: [CGFloat] = []
        w.library.library.scope = .project(project.id)
        #expect(await eventually {
            places.append(close.frame.minX)
            return w.window.title == "Thesis"
        })
        #expect(close.frame.minX == 24 && places.allSatisfy { $0 == 24 })
        await w.close()
    }
} }
