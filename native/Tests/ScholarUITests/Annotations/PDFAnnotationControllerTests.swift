import AppKit
import PDFKit
import ScholarCore
import Testing
@testable import ScholarUI

extension WholeWindow { @MainActor @Suite(.serialized) struct PDFAnnotationControllerTests {
    let line = PercentRect(x: 10, y: 10, width: 50, height: 2)

    private func highlight(_ rect: PercentRect, page: Int = 1, color: HighlightColor = .yellow) -> Annotation {
        Annotation(kind: .highlight, page: page, text: "text", rects: [rect], color: color)
    }

    private func note(_ text: String, x: Double, y: Double, page: Int = 1) -> Annotation {
        Annotation(kind: .textBox, page: page, frame: PercentRect(x: x, y: y, width: 0, height: 0), note: text)
    }

    // MARK: Selection

    @Test func draggingOverTextOffersActionsAndHighlights() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        await host.drag(from: host.point(13, 10.3), to: host.point(45, 14.5))
        await host.until { host.session.selection != nil && host.controller.actionsPresenter?.isVisible == true }

        let selection = try #require(host.session.selection)
        #expect(selection.page == 1 && selection.rects.count == 3)
        let bar = try #require(host.controller.actionsPresenter)
        #expect(bar.isVisible)

        host.controller.perform(.highlight(.green))
        await host.wait()
        let saved = try #require(host.annotations.first)
        #expect(saved.kind == .highlight && saved.color == .green && saved.page == 1)
        #expect(saved.text == selection.text && saved.rects == selection.rects && saved.continuation == nil)
        #expect(host.session.activeAnnotationID == saved.id && host.session.railTab == .marginalia)
        #expect(!bar.isVisible && host.session.selection == nil)
        #expect(host.pdfView.currentSelection?.string?.isEmpty ?? true)
    }

    @Test func theBarStaysOffTheSelectionAndInTheView() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        for text in ["Page 1 line 0 the", "Page 1 line 39 the quick", "Page 1 line 20"] {
            await host.select(text)
            let bar = try #require(host.controller.actionsPresenter?.barView)
            #expect(!bar.isHidden && bar.frame.width > 200)
            #expect(host.pdfView.bounds.contains(bar.frame))
            let selection = try #require(host.pdfView.currentSelection)
            let shown = host.pdfView.convert(selection.bounds(for: host.page(1)), from: host.page(1))
            #expect(!bar.frame.intersects(shown.intersection(host.pdfView.bounds)))
        }
    }

    @Test func theBarFollowsScrollingAndZoom() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        await host.select("Page 1 line 12 the")
        let bar = try #require(host.controller.actionsPresenter?.barView)
        let before = bar.frame
        let clip = try #require(host.pdfView.documentView?.enclosingScrollView?.contentView)
        clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + 60))
        #expect(abs(bar.frame.minY - before.minY - 60) < 2)
        host.pdfView.scaleFactor = 1.4
        await host.wait()
        let shown = host.pdfView.convert(try #require(host.pdfView.currentSelection).bounds(for: host.page(1)), from: host.page(1))
        #expect(!bar.frame.intersects(shown))
    }

    @Test func aSelectionAcrossPagesIsOneRecordMarkedOnBoth() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        host.pdfView.setCurrentSelection(host.document.selection(from: host.page(1), atCharacterIndex: 1800, to: host.page(2), atCharacterIndex: 100), animate: false)
        await host.wait()
        host.controller.perform(.comment("spans pages"))
        await host.wait()

        let saved = try #require(host.annotations.first)
        #expect(host.annotations.count == 1 && saved.kind == .comment && saved.note == "spans pages")
        #expect(saved.page == 1 && saved.continuation?.map(\.page) == [2])
        #expect(host.controller.overlays[0]?.content.marks.first?.showsNoteBadge == true)
        let second = try #require(host.controller.overlays[1]?.content.marks.first)
        #expect(second.id == saved.id && !second.showsNoteBadge)
    }

    @Test(arguments: [0, 90, 180, 270]) func positionsAreMeasuredOnThePageAsShown(rotation: Int) async throws {
        let crop = CGRect(x: 36, y: 50, width: 500, height: 700)
        let host = await AnnotationHost { document in
            document.page(at: 0)!.setBounds(crop, for: .cropBox)
            document.page(at: 0)!.rotation = rotation
        }
        defer { host.close() }
        await host.select("Page 1 line 5 the quick")
        host.controller.perform(.highlight(.blue))
        await host.wait()

        let rect = try #require(host.annotations.first?.rects.first)
        // Line 5 has its baseline near y 640 and starts at x 72, before cropping and turning.
        let expected: CGPoint = switch rotation {
        case 90: CGPoint(x: (645 - 50) / 700.0, y: (72 - 36) / 500.0)
        case 180: CGPoint(x: 1 - (72 - 36) / 500.0, y: (645 - 50) / 700.0)
        case 270: CGPoint(x: 1 - (645 - 50) / 700.0, y: 1 - (72 - 36) / 500.0)
        default: CGPoint(x: (72 - 36) / 500.0, y: 1 - (645 - 50) / 700.0)
        }
        let near = PercentRect(x: rect.x - 2, y: rect.y - 2, width: rect.width + 4, height: rect.height + 4)
        #expect(near.contains(CGPoint(x: expected.x * 100, y: expected.y * 100)))

        // And a click there finds it.
        host.session.activeAnnotationID = nil
        await host.click(host.point(rect.x + rect.width / 2, rect.y + rect.height / 2))
        #expect(host.session.activeAnnotationID == host.annotations.first?.id)
    }

    @Test func theTextBeforeAPassageIsKeptWithIt() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        // The second "quick" on the page.
        host.pdfView.setCurrentSelection(host.document.findString("quick", withOptions: [])[1], animate: false)
        await host.wait()
        host.controller.perform(.define)
        let saved = try #require(host.annotations.first)
        let before = try #require(saved.before)
        #expect(before.trimmingCharacters(in: .whitespaces).hasSuffix("line 1 the") && before.contains("line 0"))
        #expect(before.count <= 101)
    }

    @Test(arguments: [0, 90]) func croppingAndSpreadsLeaveMarksOnTheirText(rotation: Int) async throws {
        let saved = highlight(PercentRect(x: 20, y: 20, width: 30, height: 4), page: 2), box = note("note", x: 30, y: 30, page: 2)
        let host = await AnnotationHost(size: CGSize(width: 1400, height: 900), saved: [saved, box]) { $0.page(at: 1)!.rotation = rotation }
        defer { host.close() }
        let page = host.page(2), geometry = AnnotationGeometry(page: page)
        host.pdfView.displayMode = .twoUp
        // Page 2 moves from the right of a spread to the left. The size stays, the visible part shifts.
        for (isBook, left) in [(false, 10.0), (true, 0), (false, 10)] {
            page.setBounds(geometry.pageRect(from: PercentRect(x: left, y: 0, width: 90, height: 100)), for: .trimBox)
            host.pdfView.displaysAsBook = isBook
            host.pdfView.displayBox = .trimBox
            host.pdfView.layoutDocumentView()
            host.pdfView.go(to: page)
            await host.until { host.controller.overlays[1] != nil }
            await host.wait(0.4)
            let overlay = try #require(host.controller.overlays[1]), shape = try #require(overlay.shapes.first)
            let expected = host.pdfView.convert(geometry.pageRect(from: saved.rects[0]), from: page)
            let shown = overlay.convert(shape.rects[0], to: host.pdfView)
            #expect(abs(shown.minX - expected.minX) < 1 && abs(shown.minY - expected.minY) < 1, "book \(isBook)")
            let view = try #require(host.note(box.id, page: 2))
            let corner = view.convert(CGPoint.zero, to: nil), wanted = host.point(30, 30, page: 2)
            #expect(abs(corner.x - wanted.x) < 1.5 && abs(corner.y - wanted.y) < 1.5, "book \(isBook)")
        }
    }

    @Test func searchStyleSelectionDoesNotOpenTheBar() async {
        let host = await AnnotationHost()
        defer { host.close() }
        let field = NSTextField(frame: CGRect(x: 0, y: 0, width: 100, height: 24))
        host.window.contentView!.addSubview(field)
        host.window.makeFirstResponder(field)
        await host.select("quick brown")
        #expect(host.controller.actionsPresenter?.isVisible == false)
        #expect(host.session.selection?.text == "quick brown")
    }

    // MARK: Keyboard and menus

    @Test func everyActionHasAShortcutWhileTheBarIsOpen() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        let cases: [(String, UInt16, Annotation.Kind, HighlightColor)] = [
            ("1", 18, .highlight, .yellow), ("4", 21, .highlight, .pink),
            ("l", 37, .assistant(.define), .yellow), ("r", 15, .assistant(.crossReference), .yellow),
        ]
        for (index, (key, code, kind, color)) in cases.enumerated() {
            await host.select("Page 1 line \(index + 3) the")
            await host.key(key, code: code, modifiers: [.control, .command])
            #expect(host.annotations.count == index + 1)
            #expect(host.annotations.last?.kind == kind && host.annotations.last?.color == color)
        }
    }

    @Test func aCommentCanBeTypedFromTheKeyboard() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        await host.select("Page 1 line 3 the")
        await host.key("n", code: 45, modifiers: [.control, .command])
        _ = try await host.editor()
        // The larger bar still keeps clear of the passage.
        let bar = try #require(host.controller.actionsPresenter?.barView)
        let shown = host.pdfView.convert(try #require(host.pdfView.currentSelection).bounds(for: host.page(1)), from: host.page(1))
        #expect(bar.frame.height > 70 && !bar.frame.intersects(shown))
        // An empty comment is not saved.
        await host.key("\r", code: 36)
        #expect(host.annotations.isEmpty)
        try await host.type("first")
        await host.key("\r", code: 36, modifiers: .shift)
        try await host.type("second")
        await host.key("\r", code: 36)
        #expect(host.annotations.first?.kind == .comment && host.annotations.first?.note == "first\nsecond")
        #expect(host.window.firstResponder is NSView && host.controller.actionsPresenter?.isVisible == false)
    }

    @Test func explainTakesAnOptionalQuestion() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        await host.select("Page 1 line 3 the")
        await host.key("e", code: 14, modifiers: [.control, .command])
        await host.key("\r", code: 36)
        #expect(host.annotations.last?.kind == .assistant(.explain) && host.annotations.last?.prompt == nil)

        await host.select("Page 1 line 4 the")
        await host.key("e", code: 14, modifiers: [.control, .command])
        try await host.type("simply")
        await host.key("\r", code: 36)
        #expect(host.annotations.last?.prompt == "simply")
    }

    @Test func escapeStepsBackThenCloses() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        await host.select("Page 1 line 3 the")
        await host.key("n", code: 45, modifiers: [.control, .command])
        await host.key("\u{1b}", code: 53)
        #expect(host.controller.actionsPresenter?.isVisible == true)
        await host.key("\u{1b}", code: 53)
        #expect(host.controller.actionsPresenter?.isVisible == false && host.annotations.isEmpty)
    }

    @Test func rightClickOffersTheSameActions() async throws {
        let host = await AnnotationHost(saved: [highlight(line)])
        defer { host.close() }
        await host.select("Page 1 line 3 the")
        let point = host.point(20, 11)
        let event = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [], timestamp: 0, windowNumber: host.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        // Not sent: that would open a real menu.
        host.makeCurrent(event)
        let hit = try #require(host.window.contentView?.superview?.hitTest(point) as? PageOverlayView)
        let menu = try #require(hit.menu(for: event))
        let titles = menu.items.map(\.title)
        for title in ["Highlight", "Add Comment…", "Define", "Explain", "Cross-Reference", "Show in Notes", "Highlight Color", "Delete Annotation", "Add Note Here", "Copy"] {
            #expect(titles.contains(title), "\(title)")
        }
        menu.performActionForItem(at: try #require(titles.firstIndex(of: "Delete Annotation")))
        #expect(host.annotations.isEmpty)
    }

    // MARK: Highlights

    @Test func clickingOverlappingHighlightsStepsThroughThem() async {
        let wide = highlight(PercentRect(x: 10, y: 10, width: 60, height: 10)), narrow = highlight(PercentRect(x: 20, y: 12, width: 20, height: 2))
        let host = await AnnotationHost(saved: [narrow, wide])
        defer { host.close() }
        let both = host.point(25, 13)
        await host.click(both)
        #expect(host.session.activeAnnotationID == narrow.id)
        await host.click(both)
        #expect(host.session.activeAnnotationID == wide.id)
        await host.click(both)
        #expect(host.session.activeAnnotationID == narrow.id)
        await host.click(host.point(60, 18))
        #expect(host.session.activeAnnotationID == wide.id)
    }

    @Test func textUnderAHighlightCanStillBeSelected() async {
        let host = await AnnotationHost(saved: [highlight(PercentRect(x: 5, y: 5, width: 90, height: 40))])
        defer { host.close() }
        await host.drag(from: host.point(13, 10.3), to: host.point(40, 10.3))
        #expect(host.session.selection?.text.contains("line 1") == true)
        #expect(host.session.activeAnnotationID == nil)
    }

    @Test func aDocumentThatIsAlreadyOpenGetsItsAnnotations() async {
        let host = await AnnotationHost(saved: [highlight(line)], controllerFirst: false)
        defer { host.close() }
        #expect(host.controller.overlays[0]?.content.marks.count == 1)
    }

    @Test func thePDFIsNeverChanged() async throws {
        let host = await AnnotationHost(saved: [highlight(line), note("hello", x: 20, y: 20)])
        defer { host.close() }
        await host.select("Page 1 line 3 the")
        host.controller.perform(.highlight(.pink))
        await host.wait()
        #expect((0..<host.document.pageCount).allSatisfy { host.document.page(at: $0)!.annotations.isEmpty })
    }

    // MARK: Notes

    @Test func aNoteIsPlacedTypedAndSaved() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        host.controller.isPlacingNote = true
        await host.click(host.point(30, 40))
        #expect(!host.controller.isPlacingNote && host.annotations.isEmpty)
        try await host.type("Check this")
        await host.key("\r", code: 36, modifiers: .command)

        let saved = try #require(host.annotations.first)
        #expect(saved.kind == .textBox && saved.note == "Check this" && saved.page == 1 && saved.color == .yellow)
        #expect(abs(saved.frame!.x - 30) < 0.5 && abs(saved.frame!.y - 40) < 0.5)
        #expect(host.session.activeAnnotationID == saved.id)
        #expect(host.note(saved.id)?.isDraft == false && host.controller.overlays[0]?.notes.count == 1)
    }

    @Test func clickingAwaySavesANoteAndDropsAnEmptyOne() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        host.controller.isPlacingNote = true
        await host.click(host.point(30, 40))
        await host.click(host.point(80, 80))
        #expect(host.annotations.isEmpty && host.controller.overlays[0]?.notes.isEmpty == true && !host.undo.canUndo)

        host.controller.addNoteInView()
        try await host.type("kept")
        await host.click(host.point(80, 95))
        #expect(host.annotations.map(\.note) == ["kept"])
    }

    @Test func escapeLeavesPlacingModeAndRevertsAnEdit() async throws {
        let saved = note("before", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        host.controller.isPlacingNote = true
        await host.key("\u{1b}", code: 53)
        #expect(!host.controller.isPlacingNote)

        await host.click(host.point(24, 24.2))
        try await host.type(" after")
        await host.key("\u{1b}", code: 53)
        #expect(host.annotations.first?.note == "before" && host.note(saved.id)?.isEditing == false)
    }

    @Test func emptyingANoteDeletesIt() async throws {
        let saved = note("text", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        await host.click(host.point(24, 24.2))
        let editor = try await host.editor()
        editor.selectAll(nil)
        editor.insertText("  ", replacementRange: editor.selectedRange())
        await host.key("\r", code: 36, modifiers: .command)
        #expect(host.annotations.isEmpty && host.note(saved.id) == nil)
        host.undo.undo()
        await host.wait()
        #expect(host.annotations == [saved] && host.note(saved.id)?.text == "text")
    }

    @Test(arguments: [0, 90]) func draggingPastTheEdgeStopsAtTheEdge(rotation: Int) async throws {
        let saved = note("drag me", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved]) { $0.page(at: 0)!.rotation = rotation }
        defer { host.close() }
        let grip = host.point(22, 20.6)
        await host.drag(from: grip, to: CGPoint(x: grip.x + 2000, y: grip.y - 90))
        let view = try #require(host.note(saved.id)), container = try #require(view.superview)
        #expect(abs(view.frame.maxX - container.bounds.maxX) < 0.5)
        let moved = try #require(host.annotations.first?.frame)
        #expect(moved.x > 60 && moved.x < 90 && moved.y > 20)

        host.undo.undo()
        await host.wait()
        #expect(host.annotations.first?.frame == saved.frame)
        host.undo.redo()
        #expect(host.annotations.first?.frame == moved)
    }

    @Test func notesKeepTheirSizeAndStayOnThePageAtAnyZoom() async throws {
        let saved = note("near the edge", x: 95, y: 97)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        for zoom in [0.25, 0.6, 1, 2.0] {
            host.pdfView.scaleFactor = zoom
            await host.wait()
            guard let view = host.note(saved.id), let container = view.superview else { continue }
            #expect(container.bounds.insetBy(dx: -0.5, dy: -0.5).contains(view.frame), "zoom \(zoom)")
            if zoom > 0.4 { #expect(abs(view.frame.width * zoom - NoteView.width) < 1, "zoom \(zoom)") }
        }
        #expect(host.annotations == [saved])
    }

    @Test func marksStayOnTheirWordsAtAnyZoom() async throws {
        let host = await AnnotationHost()
        defer { host.close() }
        await host.select("Page 1 line 6 the quick")
        host.controller.perform(.highlight(.blue))
        await host.wait()
        let words = host.document.findString("Page 1 line 6 the quick", withOptions: [])[0].bounds(for: host.page(1))
        for zoom in [0.5, 1, 4.0] {
            host.pdfView.scaleFactor = zoom
            host.pdfView.go(to: words, on: host.page(1))
            await host.wait(0.4)
            let overlay = try #require(host.controller.overlays[0]), shape = try #require(overlay.shapes.first?.rects.first)
            let shown = overlay.convert(shape, to: host.pdfView), wanted = host.pdfView.convert(words, from: host.page(1))
            // Within a point of the page.
            #expect(abs(shown.minX - wanted.minX) <= zoom && abs(shown.maxX - wanted.maxX) <= zoom && abs(shown.minY - wanted.minY) <= zoom && abs(shown.maxY - wanted.maxY) <= zoom, "zoom \(zoom): \(shown) \(wanted)")
        }
    }

    @Test func aLongWordWrapsAndTheCrossDeletes() async throws {
        let saved = note("one\ntwo\n" + String(repeating: "x", count: 80), x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        let view = try #require(host.note(saved.id))
        // Three lines, the last one on several.
        #expect(view.frame.height > 80 && abs(view.frame.width - NoteView.width) < 1)
        await host.click(view.convert(CGPoint(x: NoteView.width - 10, y: 8), to: nil))
        #expect(host.annotations.isEmpty)
        host.undo.undo()
        #expect(host.annotations == [saved])
    }

    @Test func deleteKeyRemovesAFocusedNote() async throws {
        let saved = note("bye", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        await host.click(host.point(22, 20.6))
        await host.key("\u{7f}", code: 51)
        #expect(host.annotations.isEmpty)
    }

    @Test func aNoteDeletedElsewhereWhileOpenStaysDeleted() async throws {
        let saved = note("text", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        await host.click(host.point(24, 24.2))
        try await host.type("more")
        host.model.deleteAnnotation(saved.id, from: host.documentID)
        await host.wait()
        #expect(host.annotations.isEmpty && host.note(saved.id) == nil)
    }

    @Test func closingTheReaderSavesAnOpenNoteAndForgetsUndo() async throws {
        let host = await AnnotationHost()
        host.controller.addNoteInView()
        try await host.type("unsaved")
        let undo = host.undo
        host.close()
        #expect(host.annotations.map(\.note) == ["unsaved"])
        await host.wait()
        #expect(!undo.canUndo)
    }

    @Test func scrollingAwaySavesAnOpenNote() async throws {
        let host = await AnnotationHost(pages: 40)
        defer { host.close() }
        host.controller.addNoteInView()
        try await host.type("kept")
        host.pdfView.go(to: host.page(38))
        await host.wait(0.5)
        #expect(host.annotations.map(\.note) == ["kept"])
    }

    @Test func hoveringShowsThePassage() async throws {
        let host = await AnnotationHost(saved: [highlight(line)])
        defer { host.close() }
        let overlay = try #require(host.controller.overlays[0])
        func move(to point: CGPoint) {
            overlay.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [], timestamp: 0, windowNumber: host.window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
        }
        move(to: host.point(20, 11))
        #expect(overlay.hovered?.passage == "text")
        move(to: host.point(20, 30))
        #expect(overlay.hovered == nil)
    }

    @Test func eachNoteKeepsItsOwnText() async throws {
        let one = note("one", x: 10, y: 10), two = note("two", x: 10, y: 50)
        let host = await AnnotationHost(saved: [one, two])
        defer { host.close() }
        await host.click(host.point(14, 14.2))
        try await host.type("!")
        // Straight to the other note, without saving first.
        await host.click(host.point(14, 54.2))
        #expect(host.annotations.map(\.note) == ["one!", "two"])
        try await host.type("?")
        await host.click(host.point(80, 90))
        #expect(host.annotations.map(\.note) == ["one!", "two?"])
        host.undo.undo()
        await host.wait()
        #expect(host.annotations.map(\.note) == ["one!", "two"] && host.note(two.id)?.text == "two")
    }

    @Test func openingALongNoteShowsAllOfIt() async throws {
        let saved = note(Array(repeating: "a line of the note that wraps around", count: 5).joined(separator: "\n"), x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        let view = try #require(host.note(saved.id)), closed = view.frame.height
        #expect(closed > 150)
        view.beginEditing()
        await host.wait()
        #expect(abs(view.frame.height - closed) < 6)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func notesFollowTheAppearance(name: NSAppearance.Name) async throws {
        let saved = note("text", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        host.window.appearance = NSAppearance(named: name)
        await host.wait()
        let contents = try #require(host.note(saved.id)?.layer?.contents)
        let color = try #require(NSBitmapImageRep(cgImage: contents as! CGImage).colorAt(x: 100, y: 38)?.usingColorSpace(.sRGB))
        #expect((color.brightnessComponent > 0.5) == (name == .aqua))
    }

    @Test func aNoteEditedInTheRailChangesOnThePage() async {
        let saved = note("before", x: 20, y: 20)
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        host.controller.editor.setNote("after", of: saved.id)
        await host.wait()
        #expect(host.note(saved.id)?.text == "after")
    }

    @Test func clearingANoteRemovesItsMarker() async {
        var saved = highlight(line)
        saved.note = "why"
        let host = await AnnotationHost(saved: [saved])
        defer { host.close() }
        #expect(host.controller.overlays[0]?.content.marks.first?.showsNoteBadge == true)
        host.controller.editor.setNote("", of: saved.id)
        await host.wait()
        #expect(host.controller.overlays[0]?.content.marks.first?.showsNoteBadge == false && host.annotations.count == 1)
    }

    @Test func openingAnAnnotationFromTheRailShowsThePassage() async throws {
        let low = highlight(PercentRect(x: 12, y: 92, width: 30, height: 2), page: 30)
        let host = await AnnotationHost(pages: 40, size: CGSize(width: 900, height: 500), saved: [low])
        defer { host.close() }
        host.session.showAnnotation(low)
        host.pdfView.go(to: host.page(30)) // As the reader does when it sees the navigation.
        await host.wait(0.5)
        let rect = AnnotationGeometry(page: host.page(30)).pageRect(from: low.rects[0])
        #expect(host.pdfView.bounds.contains(host.pdfView.convert(rect, from: host.page(30))))
    }

    // MARK: Drawing cost

    @Test func scrollingFiveHundredAnnotationsDoesNotRebuildThem() async throws {
        let saved = (0..<500).map { index in
            Annotation(kind: .highlight, page: index % 50 + 1, text: "t", rects: [PercentRect(x: 10, y: Double(index / 50) * 8 + 5, width: 60, height: 2)], color: HighlightColor.allCases[index % 4])
        }
        let host = await AnnotationHost(pages: 50, saved: saved)
        defer { host.close() }
        #expect(host.controller.overlays[0]?.content.marks.count == 10)
        // Only pages near the window have a view at all.
        #expect(host.controller.overlays.count < 15)
        let overlay = try #require(host.controller.overlays[0])
        func layers() -> [ObjectIdentifier] { overlay.subviews.flatMap { $0.layer?.sublayers ?? [] }.map(ObjectIdentifier.init) }
        let drawn = layers(), clip = try #require(host.pdfView.documentView?.enclosingScrollView?.contentView)
        #expect(!drawn.isEmpty)
        for _ in 0..<10 {
            clip.scroll(to: CGPoint(x: clip.bounds.minX, y: clip.bounds.minY + 10))
            await host.wait(0.02)
        }
        #expect(host.controller.overlays[0] === overlay && layers() == drawn)
        host.pdfView.go(to: host.page(45))
        await host.until { host.controller.overlays[44] != nil }
        #expect(host.controller.overlays[44]?.content.marks.count == 10)
        #expect(host.controller.overlays.count < 15)
    }
} }
