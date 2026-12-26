import AppKit
import Foundation
import ScholarCore
import SwiftUI
import Testing
@testable import ScholarUI

/// Every keyboard shortcut in the app.
@MainActor @Suite struct ShortcutTests {
    /// Read from the real menu bar of macOS 27, and from Apple's list of shortcuts that apps must leave alone.
    private static let standard: Set<String> = [
        "⌘,", "⌘H", "⌥⌘H", "⌘Q", "⌥⇧⌘Q", "⇧⌘Q", "⌃⌘Q", "⌘W", "⌥⌘W", "⇧⌘W", "⌘M", "⌥⌘M", "⌘N", "⌘S", "⇧⌘S", "⌘P", "⇧⌘P",
        "⌘Z", "⇧⌘Z", "⌘X", "⌘C", "⌘V", "⌥⇧⌘V", "⌘A", "⌥⌘C", "⌥⌘V", "⌘B", "⌘I", "⌘U", "⌘T", "⇧⌘C", "⌘;", "⌘:", "⌥⌘T", "⌥⌘F",
        "⌃⌘S", "⌥⌘S", "⌃⌘F", "⌃⌘D", "⌃⌘Space", "⌘Space", "⌥⌘Space", "⌘?", "⇧⌘/", "⌘`", "⌥⌘D", "⌥⌘⎋", "⌘⇥",
        "⇧⌘3", "⇧⌘4", "⇧⌘5", "⇧⌘6",
    ]

    /// Shortcuts that belong to a control instead of the menu bar, by the place where they work. ⌘Return is the main
    /// button of whichever form is showing.
    private static let local: [String: [String: String]] = [
        "Settings, Library": ["⌃⌘O": "Choose folder to import"],
        "Settings, Models": ["⌃⌘T": "Test connection", "⌘↩": "Connect through SSH"],
        "Setting up the assistant": ["⌘↩": "Download or start"],
        "Tutor form": ["⌘↩": "Start session"],
        "Tutor session": ["⌘↩": "Continue, or new session", "⌥⌘↩": "Next section"],
        "Note being edited": ["⌘↩": "Save"],
    ]

    private static let commands = AppCommand.allCases.compactMap { command in command.shortcut.map { (command, $0.label) } }

    @Test func noTwoCommandsShareAShortcut() {
        let shared = Dictionary(grouping: Self.commands, by: \.1).filter { $0.value.count > 1 }
        #expect(shared.isEmpty)
    }

    @Test func noneOverridesAStandardOne() {
        let taken = Set(Self.commands.map(\.1)).union(Self.local.values.flatMap(\.keys)).intersection(Self.standard)
        #expect(taken.isEmpty)
    }

    @Test func controlsDoNotTakeAMenuShortcut() {
        let menu = Set(Self.commands.map(\.1))
        for (place, shortcuts) in Self.local { #expect(menu.isDisjoint(with: shortcuts.keys), "\(place)") }
    }

    /// A new shortcut in a view must be the menu's own or be listed above, so that this file stays the whole list.
    @Test func everyShortcutInTheSourceIsListed() throws {
        let known = Set(Self.commands.map(\.1)).union(Self.local.values.flatMap(\.keys))
        var found = 0
        let call = /\.keyboardShortcut\(((?:[^()]|\([^()]*\))*)\)/
        for (file, text) in try Self.sources() {
            for match in text.matches(of: call) {
                let arguments = String(match.1)
                // Return and Escape in dialogs, and shortcuts passed in from a list that is checked elsewhere.
                if [".defaultAction", ".cancelAction", "command.shortcut"].contains(arguments) || arguments.hasPrefix("key,") || arguments.hasPrefix("KeyEquivalent(") { continue }
                let shortcut = try #require(Self.parse(arguments), "\(file): \(arguments)")
                // The custom window implements the standard sidebar command in the normal View menu.
                let isSystemSidebar = file == "Commands.swift" && shortcut == "⌃⌘S"
                #expect(known.contains(shortcut) || isSystemSidebar, "\(file): \(shortcut) is not listed")
                found += 1
            }
        }
        #expect(found > 10)
    }

    @Test func tooltipsNameShortcutsThatExist() throws {
        let known = Set(Self.commands.map(\.1)).union(Self.local.values.flatMap(\.keys)).union(["⌘C", "⌘,", "⌃⌘S"])
        let hint = /[⌃⌥⇧⌘]+(?:Return|\\\(index \+ 1\)|[^\s⌃⌥⇧⌘])/
        var found = 0
        for (file, text) in try Self.sources() {
            for line in text.split(separator: "\n") where line.contains("help") {
                for match in line.matches(of: hint) {
                    let shortcut = String(match.output).replacing("Return", with: "↩").replacing("−", with: "-").replacing("\\(index + 1)", with: "1")
                    #expect(known.contains(shortcut), "\(file): \(line)")
                    found += 1
                }
            }
        }
        #expect(found > 20)
    }

    /// The viewers also listen for these themselves, for the keyboards on which the menu does not match.
    @Test func viewersAgreeWithTheMenu() {
        for command in AppCommand.allCases {
            guard let action = command.readerAction, let shortcut = command.shortcut, command != .previousPage, command != .nextPage else { continue }
            var modifiers: NSEvent.ModifierFlags = []
            if shortcut.modifiers.contains(.command) { modifiers.insert(.command) }
            if shortcut.modifiers.contains(.shift) { modifiers.insert(.shift) }
            if shortcut.modifiers.contains(.option) { modifiers.insert(.option) }
            if shortcut.modifiers.contains(.control) { modifiers.insert(.control) }
            #expect(ReaderShortcut.resolve(characters: String(shortcut.key.character), modifiers: modifiers, isTyping: false) == action, "\(command)")
        }
    }

    @Test func quickOpenShowsTheMenuShortcuts() async throws {
        let f = try LibraryFixture()
        await f.library.start()
        await f.app.addDocument(Document(id: "d", name: "d.txt", kind: .text), data: Data("d".utf8))
        let pairs: [String: AppCommand] = ["library": .library, "rail": .sidePanel, "files": .addFiles, "link": .addLink, "folder": .openFolder, "project": .newProject, "search": .find, "rescan": .rescan]
        for isReading in [false, true] {
            if isReading { f.library.open("d") }
            for command in AppQuickCommands.all(app: f.app, library: f.library, openSettings: {}) {
                guard let same = pairs[command.id] else {
                    #expect(command.shortcut == nil || command.id == "settings", "\(command.id)")
                    continue
                }
                #expect(command.shortcut?.label == same.shortcut?.label, "\(command.id)")
            }
        }
    }

    // MARK: Reading the source

    private static func sources() throws -> [(String, String)] {
        let root = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/ScholarUI").standardizedFileURL
        let files = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }.map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    private static func parse(_ arguments: String) -> String? {
        let key: KeyEquivalent
        if let quoted = arguments.firstMatch(of: /^"(.)"/) {
            key = KeyEquivalent(Character(String(quoted.1)))
        } else if arguments.hasPrefix(".return") || arguments.contains(".init(.return)") {
            key = .return
        } else if arguments.hasPrefix(".delete") {
            key = .delete
        } else {
            return nil
        }
        var modifiers: EventModifiers = []
        if arguments.contains(".command") || !arguments.contains("modifiers") { modifiers.insert(.command) }
        if arguments.contains(".shift") { modifiers.insert(.shift) }
        if arguments.contains(".option") { modifiers.insert(.option) }
        if arguments.contains(".control") { modifiers.insert(.control) }
        return KeyboardShortcut(key, modifiers: modifiers).label
    }
}

/// When the commands of the menu bar are available, and that they work.
@MainActor @Suite struct MenuCommandTests {
    private func open(_ kind: DocumentKind, in f: LibraryFixture) async throws -> CommandCenter {
        await f.library.start()
        await f.app.addDocument(Document(id: "d", name: "d", kind: kind), data: Data("d".utf8))
        f.library.isWindowActive = true
        return CommandCenter(app: f.app, library: f.library)
    }

    private func enabled(_ menu: CommandCenter) -> Set<AppCommand> { Set(AppCommand.allCases.filter(menu.isEnabled)) }

    private static let always: Set<AppCommand> = [.newProject, .addFiles, .addLink, .openFolder, .quickOpen]

    @Test func inTheLibrary() async throws {
        let f = try LibraryFixture()
        let menu = try await open(.text, in: f)
        #expect(enabled(menu) == Self.always.union([.find]))
        f.library.refreshRows()
        f.library.selection = ["d"]
        let selected: Set<AppCommand> = [.openSelection, .quickLook, .rename, .delete]
        #expect(enabled(menu) == Self.always.union([.find]).union(selected))
        // ⌘⌫ and ⌘↓ mean something else while typing.
        f.library.isSearchFocused = true
        #expect(enabled(menu).isDisjoint(with: selected))
        f.library.isSearchFocused = false
        // Settings, a sheet or a file dialog has the keyboard.
        f.library.isWindowActive = false
        #expect(enabled(menu) == Self.always)
        f.library.isWindowActive = true
        menu.run(.delete)
        #expect(f.library.dialog != nil)
        #expect(enabled(menu) == Self.always)
    }

    @Test func aDocumentThatIsNotOpenYetOffersNoPages() async throws {
        let f = try LibraryFixture()
        let menu = try await open(.pdf, in: f)
        f.library.open("d")
        #expect(enabled(menu) == Self.always.union([.library, .sidePanel, .notes, .documentChat, .projectChat, .tutor, .sidebarDocuments, .sidebarContents, .sidebarPages]))
        #expect(menu.title(.find) == "Find in document…")
        menu.run(.projectChat)
        #expect(f.app.reader?.railTab == .project && menu.isChosen(.projectChat) == true)
        menu.run(.sidePanel)
        #expect(!f.library.showsRail && menu.isChosen(.projectChat) == false)
        menu.run(.tutor)
        #expect(f.library.showsRail && f.app.reader?.railTab == .tutor)
        menu.run(.library)
        #expect(f.app.reader == nil)
    }

    private final class FakeViewer: ReaderCommands {
        var allowed: Set<String> = []
        var log: [String] = []
        var canAddNote = true
        func can(_ shortcut: ReaderShortcut) -> Bool { allowed.contains("\(shortcut)") }
        func perform(_ shortcut: ReaderShortcut) -> Bool { log.append("\(shortcut)"); return true }
        func addNote() { log.append("note") }
        func perform(_ action: SelectionAction) { log.append("\(action)") }
        func showActions(input: SelectionInput?) { log.append("ask \(input.map { "\($0)" } ?? "")") }
    }

    @Test func theViewerDecidesAndActs() async throws {
        let f = try LibraryFixture()
        let menu = try await open(.pdf, in: f)
        f.library.open("d")
        let session = try #require(f.app.reader), viewer = FakeViewer()
        session.commands = viewer
        for command in AppCommand.allCases {
            guard let action = command.readerAction else { continue }
            #expect(!menu.isEnabled(command))
            viewer.log = []
            menu.run(command)
            #expect(viewer.log.isEmpty, "a disabled command does nothing")
            viewer.allowed = ["\(action)"]
            #expect(menu.isEnabled(command))
            menu.run(command)
            #expect(viewer.log == ["\(action)"])
            viewer.allowed = []
        }

        let onText: [AppCommand] = [.highlightYellow, .highlightGreen, .highlightBlue, .highlightPink, .comment, .define, .explain, .crossReference]
        #expect(onText.allSatisfy { !menu.isEnabled($0) })
        session.selection = TextSelection(text: "words", page: 1)
        viewer.log = []
        for command in onText + [.addNote] {
            #expect(menu.isEnabled(command))
            menu.run(command)
        }
        let highlights = HighlightColor.allCases.map { "\(SelectionAction.highlight($0))" }
        #expect(viewer.log == highlights + ["ask comment", "define", "ask explain", "crossReference", "note"])
    }

    @Test func anOpenNoteCanBeShownClosedAndDeleted() async throws {
        let f = try LibraryFixture()
        let menu = try await open(.pdf, in: f)
        f.library.open("d")
        let session = try #require(f.app.reader), viewer = FakeViewer()
        session.commands = viewer
        #expect(!menu.isEnabled(.exportAnnotations) && !menu.isEnabled(.deleteAnnotation))
        f.app.addAnnotation(Annotation(id: "n", kind: .comment, page: 3), to: "d")
        #expect(!menu.isEnabled(.exportAnnotations), "not while the document asks for a password")
        viewer.allowed = ["find"]
        #expect(menu.isEnabled(.exportAnnotations) && !menu.isEnabled(.deleteAnnotation))
        session.activeAnnotationID = "n"
        menu.run(.showPassage)
        #expect(session.navigation?.page == 3)
        menu.run(.notesList)
        #expect(session.activeAnnotationID == nil)
        session.activeAnnotationID = "n"
        menu.run(.deleteAnnotation)
        #expect(f.app.annotations(for: "d").isEmpty)
    }

    /// Clearing a chat, stopping an answer and the like belong to the pane that shows them.
    @Test func panesOfferWhatTheyShow() async throws {
        let f = try LibraryFixture()
        let menu = try await open(.text, in: f)
        #expect(!menu.isEnabled(.stopAnswering))
        var stops: [String] = []
        func composer(_ name: String, isAnswering: Bool) -> some View {
            ComposerView(text: .constant(""), placeholder: "Ask", isAnswering: isAnswering, onSend: { _ in }, onStop: { stops.append(name) }).environment(f.app)
        }
        let hosted = Hosted(composer("first", isAnswering: true), width: 320, height: 80)
        #expect(await eventually { menu.isEnabled(.stopAnswering) })
        hosted.host.rootView = AnyView(composer("second", isAnswering: true))
        await hosted.settle()
        menu.run(.stopAnswering)
        #expect(stops == ["second"])
        hosted.host.rootView = AnyView(composer("second", isAnswering: false))
        #expect(await eventually { !menu.isEnabled(.stopAnswering) })
    }
}
