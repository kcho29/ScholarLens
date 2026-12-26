import AppKit
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Pictures of the main screens with real papers, to judge the look by. SCHOLAR_LOOK_PAPERS names a folder of PDFs and
/// SCHOLAR_SNAPSHOTS where the pictures go. Each screen is its own test, so that several processes can share the work.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["SCHOLAR_LOOK_PAPERS"] != nil && ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] != nil))
struct LookSnapshots {
    private let output = URL(filePath: ProcessInfo.processInfo.environment["SCHOLAR_SNAPSHOTS"] ?? "/tmp", directoryHint: .isDirectory)
    private let papers = URL(filePath: ProcessInfo.processInfo.environment["SCHOLAR_LOOK_PAPERS"] ?? "/tmp", directoryHint: .isDirectory)

    private func fixture() throws -> LibraryFixture {
        let files = try FileManager.default.contentsOfDirectory(at: papers, includingPropertiesForKeys: nil).filter { $0.pathExtension == "pdf" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
        var snapshot = LibrarySnapshot()
        snapshot.settings.provider = .endpoint
        snapshot.projects = [Project(id: "p1", name: "Sequence models"), Project(id: "p2", name: "Reading group", folderPath: "/tmp/Reading group"), Project(id: "p3", name: "Thesis")]
        snapshot.documents = files.enumerated().map { Document(id: "d\($0)", name: $1.lastPathComponent, kind: .pdf, projectID: ["p1", "p1", nil, "p2"][$0 % 4], addedAt: .now.addingTimeInterval(Double(-$0) * 90000)) }
        let others: [(String, DocumentKind)] = [("Seminar, week 4.pptx", .pptx), ("Why momentum really works", .web), ("Reading notes.md", .markdown), ("glossary.txt", .text)]
        snapshot.documents += others.enumerated().map { Document(id: "o\($0)", name: $1.0, kind: $1.1, projectID: $0 == 1 ? "p1" : nil, addedAt: .now.addingTimeInterval(Double(-$0) * 200_000)) }
        snapshot.readingPositions = ["d0": 4, "d1": 7, "d2": 21, "o1": 1]
        snapshot.annotations["d0"] = [
            Annotation(kind: .highlight, page: 2, text: "Recurrent models typically factor computation along the positions of the input and output sequences.", color: .yellow),
            Annotation(kind: .comment, page: 3, text: "An attention function can be described as mapping a query and a set of key-value pairs to an output", color: .blue, note: "Compare with the memory networks paper."),
            Annotation(kind: .assistant(.explain), page: 4, text: "We suspect that for large values of dk, the dot products grow large in magnitude", messages: [.init(role: .user, content: "Why does scaling help?"), .init(role: .assistant, content: "Because the variance grows with the dimension.")]),
        ]
        snapshot.chats[.document("d0")] = [
            .init(role: .user, content: "What is the main idea, in two sentences?"),
            .init(role: .assistant, content: "The paper replaces recurrence with **attention alone**, so every position can look at every other in a constant number of steps (page 3).\n\nThat gives three things:\n\n1. Training runs in parallel across the sequence.\n2. Long-range links cost no more than short ones.\n3. Several heads can follow different relations at once (page 5)."),
            .init(role: .user, content: "Where do they compare the cost per layer?"),
            .init(role: .assistant, content: "Table 1 on page 6 lists it. Self-attention costs $O(n^2 \\cdot d)$ per layer, against $O(n \\cdot d^2)$ for a recurrent one."),
        ]
        let store = InMemoryStore(snapshot)
        for (index, document) in snapshot.documents.enumerated() {
            let url = store.fileURL(for: document)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if index < files.count {
                try Data(contentsOf: files[index]).write(to: url)
            } else {
                // These small sample documents give the cover renderer real material to display.
                let contents: Data
                switch document.kind {
                case .pptx:
                    let deck = try TestDeck.make([
                        .init(title: "A closer look at attention", paragraphs: ["Queries, keys and values", "An example from translation"]),
                        .init(title: "Dot products", paragraphs: ["How does the dimension affect the scores?"]),
                    ])
                    contents = try Data(contentsOf: deck)
                    try? FileManager.default.removeItem(at: deck)
                case .web: contents = Data("<p>Imagine a long, narrow valley. A single step takes you across it, even when the minimum lies far ahead.</p>".utf8)
                case .markdown: contents = Data("## For discussion\n\n- Compare recurrent and parallel models.\n- Bring a small translation example.".utf8)
                default: contents = Data("Query — what to look for.\nKey — what to match.\nValue — what to retrieve.".utf8)
                }
                try contents.write(to: url)
            }
        }
        var services = AppServices.stub()
        services.store = store
        services.extractor = DocumentExtractor()
        return try LibraryFixture(services: services)
    }

    private func save(_ name: String, _ make: () throws -> LibraryFixture, dark: Bool = true, size: CGSize = CGSize(width: 1360, height: 860), prepare: @escaping (LibraryFixture) async throws -> Void = { _ in }) async throws {
        _ = NSApplication.shared
        ReaderPreferences.standard = .none
        for look in dark ? [Appearance.light, .dark] : [.light] {
            let f = try make()
            await f.library.start()
            f.app.updateSettings { $0.appearance = look }
            let view = NSHostingView(rootView: RootView().environment(f.app).environment(f.library))
            view.sceneBridgingOptions = .all
            let window = FrontLookingWindow(contentRect: .init(origin: .init(x: -9000, y: -9000), size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.setContentSize(size)
            window.orderBack(nil)
            try await Task.sleep(for: .milliseconds(300))
            try await prepare(f)
            try await Task.sleep(for: .milliseconds(1500))
            // The title bar lies over the headers and must leave them their clicks.
            if window.sheets.isEmpty, let content = window.contentView, let frame = content.superview {
                for x in [120, 230, 300, size.width / 2, size.width - 60] {
                    let hit = frame.hitTest(CGPoint(x: x, y: size.height - 34))
                    #expect(hit?.isDescendant(of: content) == true, "\(name): \(x) hits \(String(describing: hit))")
                }
            }
            for (index, extra) in (window.sheets + (window.childWindows ?? [])).enumerated() where extra.isVisible {
                try LibrarySnapshots.picture(of: extra, to: output.appending(path: "\(name)-\(look == .dark ? "dark" : "light")-extra\(index).png"))
            }
            try LibrarySnapshots.picture(of: window, to: output.appending(path: "\(name)-\(look == .dark ? "dark" : "light").png"))
            f.app.closeReader()
            window.close()
        }
    }

    @Test func library() async throws { try await save("library", fixture) { $0.library.selection = ["d1"] } }
    @Test func longTitles() async throws {
        try await save("titles", fixture, dark: false, size: CGSize(width: 900, height: 560)) { f in
            var document = try #require(f.app.documents.first { $0.id == "d0" })
            document.name = "The unusually long title of a paper on attention and transfer in multilingual language models.pdf"
            f.app.update(document)
            f.library.open(document.id)
        }
    }
    @Test func spread() async throws {
        for distance in [0.0, -25] {
            try await save("spread\(Int(distance))", fixture, dark: false) { f in
                f.library.open("d0")
                f.library.showsRail = false
                f.library.readerTab = distance == 0 ? .pages : .documents
                try await Task.sleep(for: .milliseconds(500))
                let reader = try #require(f.app.reader?.commands as? PDFReaderController)
                reader.setLayout(.paired)
                reader.setDistance(distance)
                let sheet = NSHostingView(rootView: ViewPanel(reader: reader))
                sheet.frame.size = sheet.fittingSize
                let window = OffscreenWindow(contentRect: .init(origin: .init(x: -9000, y: -9000), size: sheet.fittingSize), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView = sheet
                window.orderBack(nil)
                try await Task.sleep(for: .milliseconds(300))
                try LibrarySnapshots.picture(of: window, to: output.appending(path: "viewpanel\(Int(distance)).png"))
                window.close()
            }
        }
    }
    @Test func list() async throws { try await save("list", fixture) { f in
            f.library.layout = .list
            f.library.selection = ["d1", "d2"]
            try await Task.sleep(for: .milliseconds(500))
            // As with the keyboard in the table: the selected rows have the Mac's accent.
            func table(in view: NSView) -> NSTableView? { view as? NSTableView ?? view.subviews.lazy.compactMap(table).first }
            for window in NSApp.windows where window is FrontLookingWindow {
                if let table = window.contentView.flatMap(table) { table.enumerateAvailableRowViews { row, _ in row.isEmphasized = true } }
            }
        } }
    @Test func dialog() async throws { try await save("dialog", fixture) { $0.library.present(.newProject(moving: [])) } }
    @Test func hiddenSidebar() async throws { try await save("wide", fixture, dark: false) { $0.library.open("d0"); $0.library.showsSidebar = false } }
    @Test func empty() async throws { try await save("empty", { try LibraryFixture() }) }
    @Test func notes() async throws { try await save("notes", fixture) { $0.library.open("d0") } }
    @Test func narrow() async throws { try await save("narrow", fixture, size: CGSize(width: 900, height: 600)) { $0.library.open("d0") } }
    /// The second paper is a scan, when the folder has one.
    @Test func scan() async throws { try await save("scan", fixture) { $0.library.open("d1") } }
    @Test func returnToReading() async throws {
        try await save("return", fixture, dark: false) { f in
            f.library.open("d0")
            try await Task.sleep(for: .milliseconds(650))
            f.app.reader?.go(to: 6)
        }
    }
    @Test func compactFreshPaper() async throws {
        try await save("compact-fresh", fixture, dark: false, size: CGSize(width: 900, height: 560)) { $0.library.open("d1") }
    }
    @Test func compactLibrary() async throws {
        try await save("compact-library", fixture, size: CGSize(width: 900, height: 560))
    }
    /// The least window: what a move says, a project's own header, and a paper beside the sidebar.
    @Test func compactMoved() async throws {
        try await save("compact-moved", fixture, size: CGSize(width: 900, height: 560)) { f in
            f.library.groupByProject = true
            f.library.selection = ["d0", "d1"]
            f.library.move(["d0", "d1"], to: "p3", announce: true)
        }
    }
    @Test func compactProject() async throws {
        try await save("compact-project", fixture, size: CGSize(width: 900, height: 560)) { f in
            f.library.scope = .project("p2")
            f.library.selection = Set(f.library.rows.prefix(1).map(\.id))
        }
    }
    @Test func compactReader() async throws {
        try await save("compact-reader", fixture, size: CGSize(width: 900, height: 560)) { f in
            f.library.open("d0")
            f.library.showsRail = false
            f.library.move(["d0"], to: "p3", announce: true)
        }
    }
    @Test func moved() async throws {
        try await save("moved", fixture) { f in
            f.library.selection = ["d0", "d1"]
            f.library.move(["d0", "d1"], to: "p3", announce: true)
        }
    }
    @Test func pinnedSource() async throws {
        try await save("pinned", fixture, dark: false) { f in
            f.library.open("d0")
            let session = try #require(f.app.reader)
            try await Task.sleep(for: .milliseconds(650))
            let chat = DocumentChat.of(session.document.id, in: f.app)
            chat.pinPage(in: session)
            session.railTab = .document
            session.go(to: 6)
        }
    }
    @Test func slides() async throws { try await save("article", fixture, dark: false) { $0.library.open("d3") } }
    @Test func pages() async throws { try await save("pages", fixture, dark: false) { $0.library.open("d0"); $0.library.readerTab = .pages } }
    @Test func chat() async throws {
        try await save("chat", fixture) { f in
            f.library.open("d0")
            f.app.reader?.railTab = .document
        }
    }
    @Test func tutor() async throws {
        try await save("tutor", fixture, dark: false) { f in
            f.library.open("d0")
            f.app.reader?.railTab = .tutor
        }
    }

    @Test func contents() async throws { try await save("contents", fixture, dark: false) { $0.library.open("d0"); $0.library.readerTab = .contents; $0.app.reader?.railTab = .project } }
    @Test func thread() async throws {
        try await save("thread", fixture, dark: false) { f in
            f.library.open("d0")
            f.app.reader?.activeAnnotationID = f.app.annotations(for: "d0")[2].id
        }
    }
    @Test func note() async throws {
        try await save("note", fixture, dark: false) { f in
            f.library.open("d0")
            f.app.reader?.activeAnnotationID = f.app.annotations(for: "d0")[1].id
        }
    }
    @Test func link() async throws { try await save("link", fixture) { $0.library.linkDestination = .init(text: "") } }
    @Test func search() async throws { try await save("search", fixture, dark: false) { $0.library.scope = .project("p1") } }
    @Test func groupedByProject() async throws { try await save("grouped", fixture) { $0.library.groupByProject = true } }

    @Test(arguments: [SettingsEditor.Tab.general, .models, .library]) func settings(tab: SettingsEditor.Tab) async throws {
        try await picture("settings-\(tab)", CGSize(width: 600, height: 600)) { f in
            f.app.settingsEditor.tab = tab
            return AnyView(SettingsRoot().environment(f.app).environment(f.library))
        }
    }

    @Test func setup() async throws {
        try await picture("setup", CGSize(width: 380, height: 420)) { AnyView(ModelSetupView().environment($0.app).background(Color.panel).readableText().tint(.brand)) }
    }

    @Test func quickOpen() async throws {
        try await picture("quickopen", CGSize(width: 640, height: 480)) { f in
            f.app.quickOpen.recentDocuments = { f.library.recentDocuments }
            f.app.quickOpen.present()
            return AnyView(QuickOpenView(model: f.app.quickOpen).environment(f.app).environment(f.library).tint(.brand))
        }
    }

    @Test func selectionBar() async throws {
        try await picture("bar", CGSize(width: 520, height: 90)) { _ in AnyView(SelectionActionsView(state: .init(), perform: { _ in }, dismiss: {}).padding(20).background(Color.white)) }
    }

    private func picture(_ name: String, _ size: CGSize, _ content: (LibraryFixture) -> AnyView) async throws {
        _ = NSApplication.shared
        let f = try fixture()
        await f.library.start()
        NSApp.appearance = NSAppearance(named: .aqua)
        let window = FrontLookingWindow(contentRect: .init(origin: .init(x: -9000, y: -9000), size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: content(f))
        window.setContentSize(size)
        window.orderBack(nil)
        try await Task.sleep(for: .milliseconds(1200))
        try LibrarySnapshots.picture(of: window, to: output.appending(path: name + ".png"))
        window.close()
    }
}

/// Draws as the front window does, without coming to the front.
private final class FrontLookingWindow: OffscreenWindow {
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }
    @objc(_hasActiveAppearance) func hasActiveAppearance() -> Bool { true }
    @objc(_hasActiveAppearanceIgnoringKeyFocus) func hasActiveAppearanceIgnoringKeyFocus() -> Bool { true }
}
