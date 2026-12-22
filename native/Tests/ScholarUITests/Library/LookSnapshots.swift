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
            if index < files.count { try Data(contentsOf: files[index]).write(to: url) } else { try Data("Some words to read.".utf8).write(to: url) }
        }
        var services = AppServices.stub()
        services.store = store
        services.extractor = DocumentExtractor()
        return try LibraryFixture(services: services)
    }

    private func save(_ name: String, _ make: () throws -> LibraryFixture, dark: Bool = true, size: CGSize = CGSize(width: 1360, height: 860), prepare: @escaping (LibraryFixture) async throws -> Void = { _ in }) async throws {
        _ = NSApplication.shared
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
            for (index, extra) in (window.sheets + (window.childWindows ?? [])).enumerated() where extra.isVisible {
                try LibrarySnapshots.picture(of: extra, to: output.appending(path: "\(name)-\(look == .dark ? "dark" : "light")-extra\(index).png"))
            }
            try LibrarySnapshots.picture(of: window, to: output.appending(path: "\(name)-\(look == .dark ? "dark" : "light").png"))
            f.app.closeReader()
            window.close()
        }
    }

    @Test func library() async throws { try await save("library", fixture) { $0.library.selection = ["d1"] } }
    @Test func empty() async throws { try await save("empty", { try LibraryFixture() }) }
    @Test func notes() async throws { try await save("notes", fixture) { $0.library.open("d0") } }
    @Test func narrow() async throws { try await save("narrow", fixture, dark: false, size: CGSize(width: 900, height: 600)) { $0.library.open("d0") } }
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
