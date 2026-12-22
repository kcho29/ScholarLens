import ScholarCore
import SwiftUI

/// The menu bar. Commands act on the main window, so they need no focus tracking.
public struct AppCommands: Commands {
    private let app: AppModel
    private let library: LibraryModel

    public init(app: AppModel, library: LibraryModel) {
        self.app = app
        self.library = library
    }

    private var isReady: Bool { library.phase == .ready }
    /// The library table is showing, with something selected and no text being typed.
    private var actsOnSelection: Bool {
        app.reader == nil && !library.selection.isEmpty && !library.isSearchFocused && library.dialog == nil && library.linkDestination == nil
    }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New project…") { library.present(.newProject(moving: [])) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
                .disabled(!isReady)
            Divider()
            Button("Add files…") { library.picker = .files(projectID: library.destinationProjectID) }
                .keyboardShortcut("o")
                .disabled(!isReady)
            Button("Add from link…") { library.linkDestination = .init(projectID: library.destinationProjectID) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!isReady)
            Button("Open folder as project…") { library.picker = .folder }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(!isReady)
            Menu("Open recent") {
                ForEach(library.recentDocuments) { document in
                    Button(document.name) { library.open(document.id) }
                }
            }
            .disabled(library.recentDocuments.isEmpty)
            QuickOpenMenuItem(app: app)
            Divider()
            Group {
                Button("Open") { if let first = library.selectedDocuments.first { library.open(first.id) } }
                    .keyboardShortcut(.downArrow)
                Button("Quick Look") { library.quickLook(library.selectedDocuments) }
                    .keyboardShortcut("y")
                Button("Rename…") { if let first = library.selectedDocuments.first { library.present(.renameDocument(first)) } }
                    .disabled(library.selection.count != 1)
                MoveMenu(documents: actsOnSelection ? library.selectedDocuments : []).environment(library)
                Button("Delete…") { library.confirmDeletingSelection() }
                    .keyboardShortcut(.delete)
            }
            .disabled(!actsOnSelection)
            Button("Rescan folder") {
                if let project = library.scopeProject { Task { await library.rescan(project) } }
            }
            .keyboardShortcut("r")
            .disabled(app.reader != nil || library.scopeProject?.folderPath == nil)
        }

        CommandGroup(after: .textEditing) {
            Button("Search library") { library.isSearchFocused = true }
                .keyboardShortcut("f")
                .disabled(app.reader != nil || !isReady)
        }

        SidebarCommands()
        CommandGroup(after: .sidebar) {
            Button(library.showsRail ? "Hide side panel" : "Show side panel") { library.showsRail.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .control])
                .disabled(app.reader == nil)
            Button("Back to library") { app.closeReader() }
                .keyboardShortcut("[")
                .disabled(app.reader == nil)
            Picker("Appearance", selection: Binding(get: { app.settings.appearance }, set: { value in app.updateSettings { $0.appearance = value } })) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            Divider()
        }
    }
}
