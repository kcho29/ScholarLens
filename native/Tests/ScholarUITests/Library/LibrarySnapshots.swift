import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

class OffscreenWindow: NSWindow {
    /// AppKit would otherwise move it onto a display.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Pictures of the library for a person to look at. Off unless a folder is given:
/// `SCHOLAR_SNAPSHOTS=/some/folder swift test --filter LibrarySnapshots`
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] != nil))
struct LibrarySnapshots {
    private let output = URL(filePath: ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] ?? "/tmp", directoryHint: .isDirectory)

    private func save(_ name: String, _ f: LibraryFixture, size: CGSize = .init(width: 1100, height: 680), prepare: (LibraryFixture) async throws -> Void = { _ in }) async throws {
        _ = NSApplication.shared
        await f.library.start()
        for (suffix, look) in [("light", Appearance.light), ("dark", .dark)] {
            f.app.updateSettings { $0.appearance = look }
            let view = NSHostingView(rootView: RootView().environment(f.app).environment(f.library))
            view.sceneBridgingOptions = .all
            let window = OffscreenWindow(contentRect: .init(origin: .init(x: -9000, y: -9000), size: size), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setContentSize(size)
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(400))
            try await prepare(f)
            try await Task.sleep(for: .milliseconds(700))
            try Self.picture(of: window, to: output.appending(path: "\(name)-\(suffix).png"))
            for (index, sheet) in window.sheets.enumerated() { try Self.picture(of: sheet, to: output.appending(path: "\(name)-\(suffix)-sheet\(index).png")) }
            f.library.dismissDialog()
            f.library.linkDestination = nil
            f.app.errorMessage = nil
            window.close()
        }
    }

    /// Asks the window server, which draws translucent panels properly. A process may always picture its own windows.
    static func picture(of window: NSWindow, to file: URL) throws {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        let symbol = try #require(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"))
        let capture = unsafeBitCast(symbol, to: Capture.self)
        // 8: only this window. 1: without its shadow.
        let image = try #require(capture(.null, 8, UInt32(window.windowNumber), 1)).takeRetainedValue()
        var picture = NSBitmapImageRep(cgImage: image)
        if isBlank(picture), let frame = window.contentView?.superview, let drawn = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            // Behind a locked screen the window server has nothing to show. The window draws itself, without blurs.
            frame.cacheDisplay(in: frame.bounds, to: drawn)
            picture = drawn
        }
        try #require(picture.representation(using: .png, properties: [:])).write(to: file)
    }

    private static func isBlank(_ picture: NSBitmapImageRep) -> Bool {
        let colors = (1..<24).flatMap { x in (1..<24).map { y in picture.colorAt(x: picture.pixelsWide * x / 24, y: picture.pixelsHigh * y / 24) } }
        return Set(colors).count == 1
    }

    private func filled() throws -> LibraryFixture {
        var snapshot = LibrarySnapshot()
        snapshot.projects = [
            Project(id: "p1", name: "Attention and memory"), Project(id: "p2", name: "Reading group", folderPath: "/tmp/Reading group"), Project(id: "p3", name: "Empty"),
        ]
        let names: [(String, DocumentKind, String?)] = [
            ("Attention Is All You Need.pdf", .pdf, "p1"), ("Neural Turing Machines.pdf", .pdf, "p1"), ("Seminar slides, week 4.pptx", .pptx, "p2"),
            ("Distill: Momentum really works", .web, "p2"), ("Reading notes.md", .markdown, nil), ("glossary.txt", .text, nil), ("syllabus.html", .html, nil),
            ("A very long title about the unreasonable effectiveness of recurrent neural networks in sequence modelling, extended edition.pdf", .pdf, "p1"),
        ]
        snapshot.documents = names.enumerated().map { Document(id: "d\($0)", name: $1.0, kind: $1.1, projectID: $1.2, addedAt: .now.addingTimeInterval(Double(-$0) * 90000), sourceName: $1.2 == "p2" ? $1.0 : nil) }
        snapshot.readingPositions = ["d0": 6, "d2": 3]
        let store = InMemoryStore(snapshot)
        for (index, document) in snapshot.documents.enumerated() {
            let url = store.fileURL(for: document)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if index == 0, let context = CGContext(url as CFURL, mediaBox: nil, nil) {
                for _ in 0..<15 {
                    context.beginPDFPage(nil)
                    context.endPDFPage()
                }
                context.closePDF()
            } else {
                try Data(count: 41_000 * (index * index * 7 + 1)).write(to: url)
            }
        }
        return try LibraryFixture(store: store)
    }

    @Test func pictures() async throws {
        try await save("all", filled()) { $0.library.selection = ["d1", "d2"] }
        try await save("project-linked", filled()) { $0.library.scope = .project("p2"); $0.library.showNotice("No changes in the folder") }
        try await save("project-empty", filled()) { $0.library.scope = .project("p3") }
        try await save("search-none", filled()) { $0.library.query = "zebra" }
        try await save("importing", filled()) { $0.library.progress = .init(done: 12, total: 40) }
        try await save("first-run", LibraryFixture())
        try await save("reader", filled()) { $0.library.open("d0") }
        try await save("reader-contents", filled()) { f in
            f.library.open("d0")
            f.library.readerTab = .contents
            try await Task.sleep(for: .milliseconds(200))
            f.app.reader?.finishLoading(.init(text: .init(pages: []), sections: [
                .init(title: "Introduction", startPage: 1, endPage: 2, level: 0), .init(title: "Model architecture", startPage: 2, endPage: 6, level: 0),
                .init(title: "Encoder and decoder stacks", startPage: 3, endPage: 3, level: 1, isHeuristic: true), .init(title: "Training", startPage: 7, endPage: 8, level: 0),
            ]))
        }
        try await save("report", filled()) { f in
            f.library.present(.importReport(.init(addedIDs: ["d0", "d1"], duplicates: [.init(url: URL(filePath: "/a/paper.pdf"))], unsupported: ["photo.png", "data.csv"], failures: [.init(name: "draft.pdf", reason: "The file is empty.")])))
        }
        try await save("rename", filled()) { $0.library.present(.renameDocument($0.app.documents[0])) }
        try await save("delete", filled()) { $0.library.present(.deleteDocuments([$0.app.documents[0]])) }
        try await save("remove-missing", filled()) { $0.library.present(.removeMissing([$0.app.documents[2]], $0.app.projects[1], warning: "These have notes or chats, which would be deleted too: Seminar slides, week 4.pptx.")) }
        try await save("damaged", filled()) { $0.library.present(.damagedRecords(["documents-a.json", "chats-b.json"])) }
        try await save("link", filled()) { $0.library.linkDestination = .init(text: "https://example.com/article") }
    }
}
