import AppKit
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

    private func press(_ characters: String, _ code: UInt16, in window: NSWindow) throws {
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            window.sendEvent(try #require(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
        }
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

    @Test func droppingFilesAndDocuments() async throws {
        let f = try filled()
        let window = try await show(f)
        defer { window.close() }
        let file = try f.file("dropped.txt", "dropped")

        let library = Drag(window: window, at: .init(x: 700, y: 200))
        library.pasteboard.writeObjects([file as NSURL])
        #expect(try library.drop(), "files on the table")
        try await settle()
        #expect(f.app.documents.contains { $0.name == "dropped.txt" && $0.projectID == nil })

        let sidebar = try #require(all(window.contentView!).compactMap { $0 as? NSTableView }.first { $0.tableColumns.count == 1 })
        let row = sidebar.numberOfRows - 1
        let place = sidebar.convert(NSPoint(x: sidebar.rect(ofRow: row).midX, y: sidebar.rect(ofRow: row).midY), to: nil)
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
