import AppKit
import PDFKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Sends real key, click and drop events to the library in an offscreen window. Needs a logged-in Mac, so it
/// runs only when asked. Run `scripts/bundle.sh` first, so the system knows the dragged document type.
/// `SCHOLAR_INTERACTION=1 swift test --filter LibraryInteractionTests`
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_INTERACTION"] != nil))
struct LibraryInteractionTests {
    private func show(_ f: LibraryFixture) async throws -> NSWindow {
        _ = NSApplication.shared
        await f.library.start()
        // These tests drive the table with AppKit. The cover grid has its own interactions.
        f.library.layout = .list
        let view = NSHostingView(rootView: RootView().environment(f.app).environment(f.library))
        view.sceneBridgingOptions = .all
        let window = OffscreenWindow(contentRect: .init(x: -9000, y: -9000, width: 1100, height: 680), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.setContentSize(.init(width: 1100, height: 680))
        window.orderBack(nil)
        try await settle()
        return window
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(500)) }

    private func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }

    private func table(columns: Int, in window: NSWindow) throws -> NSTableView {
        try #require(all(window.contentView!).compactMap { $0 as? NSTableView }.first { $0.tableColumns.count >= columns })
    }

    private func key(_ type: NSEvent.EventType, _ characters: String, _ code: UInt16, in window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }

    private func press(_ characters: String, _ code: UInt16, in window: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] { window.sendEvent(try key(type, characters, code, in: window)) }
    }

    /// Return, offered to the default button first as a running app does.
    private func pressReturn(in sheet: NSWindow) throws {
        if !sheet.performKeyEquivalent(with: try key(.keyDown, "\r", 36, in: sheet)) { try press("\r", 36, in: sheet) }
    }

    private func filled() throws -> LibraryFixture {
        var snapshot = LibrarySnapshot()
        snapshot.projects = [Project(id: "p1", name: "One")]
        snapshot.documents = (0..<4).map { Document(id: "d\($0)", name: "\($0).txt", kind: .text, addedAt: .now.addingTimeInterval(Double(-$0) * 1000)) }
        return try LibraryFixture(store: InMemoryStore(snapshot))
    }

    @Test func keysInTheTable() async throws {
        let f = try filled()
        let window = try await show(f)
        defer { window.close() }
        window.makeFirstResponder(try table(columns: 4, in: window))
        f.library.selection = ["d1"]
        try await settle()
        try press("\u{F701}", 125, in: window)
        try await settle()
        #expect(f.library.selection == ["d2"], "down arrow")
        try press("\u{7F}", 51, in: window)
        try await settle()
        if case .deleteDocuments(let documents) = f.library.dialog { #expect(documents.map(\.id) == ["d2"]) } else { Issue.record("delete did not ask") }
        #expect(f.app.documents.count == 4)
        f.library.dismissDialog()
        try await settle()
        window.makeFirstResponder(try table(columns: 4, in: window))
        try press("\r", 36, in: window)
        try await settle()
        #expect(f.app.reader?.document.id == "d2", "return opens")

        f.app.closeReader()
        try await settle()
        f.library.isSearchFocused = true
        try await settle()
        #expect(window.firstResponder is NSText, "search takes the keyboard")
        window.makeFirstResponder(try table(columns: 4, in: window))
        try await settle()
        #expect(!f.library.isSearchFocused)
    }

    /// LIB-18, with real mouse events.
    @Test func aDoubleClickOpensAndASingleOneSelects() async throws {
        await AnnotationHost.startApplication()
        let f = try filled()
        let window = try await show(f)
        defer { window.close() }
        func click(row: Int, count: Int) async throws {
            let table = try table(columns: 4, in: window), frame = table.rect(ofRow: row)
            let point = table.convert(NSPoint(x: frame.minX + 150, y: frame.midY), to: nil)
            for number in 1...count {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSApp.postEvent(try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: number, pressure: 1)), atStart: false)
                }
            }
            try await settle()
        }
        try await click(row: 1, count: 1)
        #expect(await eventually { f.library.selection == ["d1"] })
        #expect(f.app.reader == nil)
        // Later than the system would join it with the click before.
        try await Task.sleep(for: .seconds(NSEvent.doubleClickInterval))
        try await click(row: 2, count: 2)
        #expect(await eventually { f.app.reader?.document.id == "d2" })
    }

    /// URL-01, URL-02, URL-04: the link sheet by keyboard alone.
    @Test func theLinkSheetWorksFromTheKeyboard() async throws {
        let importer = FailsOnce()
        let f = try LibraryFixture(importer: importer)
        let window = try await show(f)
        defer { window.close() }
        f.library.linkDestination = .init()
        try await settle()
        let sheet = try #require(window.sheets.first)
        let editor = try #require(sheet.firstResponder as? NSTextView, "the field takes the keyboard")
        try pressReturn(in: sheet)
        try await settle()
        #expect(await importer.count == 0, "a blank address is not sent")

        editor.insertText("example.com/a", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await settle()
        try pressReturn(in: sheet)
        try await settle()
        #expect(await importer.count == 1 && f.app.documents.isEmpty)
        let field = try #require(all(sheet.contentView!).compactMap { $0 as? NSTextField }.first { $0.isEditable })
        #expect(field.stringValue == "example.com/a", "a failure keeps what was typed")
        sheet.makeFirstResponder(field)
        try pressReturn(in: sheet)
        try await settle()
        try await settle()
        #expect(f.names == ["Title"] && window.sheets.isEmpty)

        f.library.linkDestination = .init()
        try await settle()
        try press("\u{1B}", 53, in: try #require(window.sheets.first))
        try await settle()
        try await settle()
        #expect(window.sheets.isEmpty, "Escape closes it")
    }

    /// NAV-07, NAV-08.
    @Test func panelsCollapseAndStayWithinTheirLimits() async throws {
        let f = try LibraryFixture()
        try FileManager.default.copyItem(at: TestPDF.numbered(12), to: f.folder.appending(path: "a.pdf"))
        await f.library.start()
        await f.library.add([f.folder.appending(path: "a.pdf")], to: nil)
        let window = try await show(f)
        defer { window.close() }
        window.setContentSize(.init(width: 1700, height: 800))
        PDFReaderController.sharedZoom = .scale(0.7)
        defer { PDFReaderController.sharedZoom = .fitWidth }
        f.library.open(f.app.documents[0].id)
        f.library.showsRail = true
        try await settle()
        try await settle()
        let pdf = try #require(all(window.contentView!).compactMap { $0 as? PDFView }.first)
        let session = try #require(f.app.reader)
        session.go(to: 7)
        try await settle()
        let page = session.currentPage
        #expect(page == 7 && abs(pdf.scaleFactor - 0.7) < 0.001)

        func divider(_ side: PanelDivider.Side) -> PanelDividerView? {
            all(window.contentView!).compactMap { $0 as? PanelDividerView }.first { $0.side == side }
        }
        func drag(_ side: PanelDivider.Side, to width: CGFloat) throws {
            let handle = try #require(divider(side))
            for x in [1.0, 8] {
                let point = window.contentView!.superview!.convert(handle.convert(NSPoint(x: x, y: 50), to: nil), from: nil)
                #expect(window.contentView!.hitTest(point) === handle, "can be caught \(x) points in")
            }
            let start = handle.convert(NSPoint(x: 4, y: 50), to: nil)
            let end = NSPoint(x: start.x + (side == .sidebar ? 1 : -1) * (width - handle.panelWidth), y: start.y)
            for (type, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                switch type {
                case .leftMouseDown: handle.mouseDown(with: event)
                case .leftMouseDragged: handle.mouseDragged(with: event)
                default: handle.mouseUp(with: event)
                }
            }
        }
        for (wanted, limit) in [(CGFloat(900), SidebarWidth.range.upperBound), (190, SidebarWidth.range.lowerBound)] {
            try drag(.sidebar, to: wanted)
            try await settle()
            let shown = try #require(divider(.sidebar))
            #expect(shown.panelWidth == limit && f.library.sidebarWidth == limit)
            #expect(abs(shown.convert(shown.bounds, to: nil).midX - (limit + Shell.divider / 2)) < 2)
        }
        for (wanted, limit) in [(CGFloat(900), CGFloat(600)), (290, 300)] {
            try drag(.rail, to: wanted)
            try await settle()
            let shown = try #require(divider(.rail))
            #expect(shown.panelWidth == limit && f.library.railWidth == limit, "side panel \(shown.panelWidth)")
            #expect(abs(shown.convert(shown.bounds, to: nil).midX - (window.contentView!.bounds.width - Shell.gap - limit - Shell.divider / 2)) < 2)
        }
        for shown in [false, true] {
            f.library.showsRail = shown
            try await settle()
            #expect(f.app.reader === session && session.currentPage == page && abs(pdf.scaleFactor - 0.7) < 0.001, "rail \(shown)")
        }
        for _ in 0..<2 {
            f.library.showsSidebar.toggle()
            try await settle()
            #expect((divider(.sidebar) != nil) == f.library.showsSidebar)
            #expect(f.app.reader === session && session.currentPage == page && abs(pdf.scaleFactor - 0.7) < 0.001, "sidebar")
        }
    }

    @Test func droppingFilesAndDocuments() async throws {
        AccessibleNode.turnOn()
        let f = try filled()
        let window = try await show(f)
        defer { window.close() }
        let file = try f.file("dropped.txt", "dropped")

        let library = Drag(window: window, at: .init(x: 700, y: 200))
        library.pasteboard.writeObjects([file as NSURL])
        #expect(try library.drop(), "files on the table")
        try await settle()
        #expect(f.app.documents.contains { $0.name == "dropped.txt" && $0.projectID == nil })

        let row = try #require(AccessibleNode(window.contentView!).all.first { $0.role == "AXButton" && $0.label == "One, 0" })
        let place = window.convertPoint(fromScreen: NSPoint(x: row.frame.midX, y: row.frame.midY))
        let second = try f.file("second.txt", "second")
        let project = Drag(window: window, at: place)
        project.pasteboard.writeObjects([second as NSURL])
        #expect(try project.drop(), "files on a project")
        try await settle()
        #expect(f.app.documents.first { $0.name == "second.txt" }?.projectID == "p1")

        let move = Drag(window: window, at: place)
        // What the table itself writes when row 0 is dragged.
        let documents = try table(columns: 4, in: window)
        let source = try #require(documents.dataSource)
        let row0 = try #require(f.library.rows.firstIndex { $0.id == "d0" })
        let writer = try #require(source.responds(to: #selector(NSOutlineViewDataSource.outlineView(_:pasteboardWriterForItem:)))
            ? (source as? NSOutlineViewDataSource)?.outlineView?(documents as! NSOutlineView, pasteboardWriterForItem: (documents as! NSOutlineView).item(atRow: row0)!)
            : source.tableView?(documents, pasteboardWriterForRow: row0))
        #expect(move.pasteboard.writeObjects([writer]))
        #expect(try move.drop(), "a document on a project")
        try await settle()
        #expect(f.app.documents.first { $0.id == "d0" }?.projectID == "p1")
    }

    @Test func scrollingTwoThousandDocuments() async throws {
        var snapshot = LibrarySnapshot()
        snapshot.documents = (0..<2000).map { Document(name: "Paper \($0).pdf", kind: .pdf, addedAt: .now.addingTimeInterval(Double(-$0))) }
        let f = try LibraryFixture(store: InMemoryStore(snapshot))
        let window = try await show(f)
        defer { window.close() }
        let table = try table(columns: 4, in: window)
        #expect(table.numberOfRows == 2000)
        var times: [Duration] = []
        for step in 0..<200 {
            times.append(ContinuousClock().measure {
                table.scroll(NSPoint(x: 0, y: CGFloat(step) * 60))
                window.contentView?.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
            })
            await Task.yield()
        }
        times.sort()
        print("scroll steps: median \(times[100]), 95th \(times[190]), worst \(times[199]); row views \(all(table).count { $0 is NSTableRowView })")
        #expect(times[100] < .milliseconds(16))
    }
}

/// Offline the first time.
private actor FailsOnce: URLImporting {
    private(set) var count = 0
    func fetch(_ url: URL) async throws -> ImportedResource {
        count += 1
        if count == 1 { throw URLError(.notConnectedToInternet) }
        return ImportedResource(name: "Title", kind: .web, data: Data("<p>x</p>".utf8), article: .init(url: url.absoluteString))
    }
}

/// A drag from another app, as AppKit would describe it.
@MainActor private final class Drag: NSObject, @preconcurrency NSDraggingInfo {
    let window: NSWindow
    let place: NSPoint
    let pasteboard = NSPasteboard(name: .init("ScholarLensTests-" + UUID().uuidString))

    init(window: NSWindow, at place: NSPoint) {
        self.window = window
        self.place = place
        pasteboard.clearContents()
    }

    /// Offers the drag to the views that registered for one under the pointer, the smallest first.
    func drop() throws -> Bool {
        func registered(_ view: NSView) -> [NSView] {
            let isUnder = !view.registeredDraggedTypes.isEmpty && view.convert(view.bounds, to: nil).contains(place)
            return (isUnder ? [view] : []) + view.subviews.flatMap(registered)
        }
        let targets = registered(try #require(window.contentView)).sorted { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
        for target in targets where target.draggingEntered(self) != [] {
            _ = target.draggingUpdated(self)
            if target.prepareForDragOperation(self), target.performDragOperation(self) {
                target.concludeDragOperation(self)
                return true
            }
        }
        return false
    }

    var draggingDestinationWindow: NSWindow? { window }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .move, .generic] }
    var draggingLocation: NSPoint { place }
    var draggedImageLocation: NSPoint { place }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { pasteboard }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { ObjectIdentifier(self).hashValue }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}
