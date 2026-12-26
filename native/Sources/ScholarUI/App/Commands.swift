import ScholarCore
import SwiftUI

/// The menu bar. Commands act on the main window, so they need no focus tracking.
public struct AppCommands: Commands {
    private let app: AppModel
    private let library: LibraryModel
    private let center: CommandCenter

    public init(app: AppModel, library: LibraryModel) {
        self.app = app
        self.library = library
        center = CommandCenter(app: app, library: library)
    }

    private func item(_ command: AppCommand) -> CommandItem { CommandItem(command: command, center: center) }

    public var body: some Commands {
        CommandGroup(replacing: .newItem) {
            item(.newProject)
            Divider()
            item(.addFiles)
            item(.addLink)
            item(.openFolder)
            Menu("Open recent") {
                ForEach(library.recentDocuments) { document in
                    Button(document.name) { library.open(document.id) }
                }
            }
            .disabled(library.recentDocuments.isEmpty)
            item(.quickOpen)
            Divider()
            item(.openSelection)
            item(.quickLook)
            item(.rename)
            MoveMenu(documents: center.actsOnSelection ? library.selectedDocuments : []).environment(library)
                .disabled(!center.actsOnSelection)
            item(.delete)
            item(.rescan)
            Divider()
            item(.exportAnnotations)
        }

        CommandGroup(after: .textEditing) {
            item(.find)
            item(.findNext)
            item(.findPrevious)
        }

        CommandGroup(replacing: .sidebar) {
            Button(library.showsSidebar ? "Hide sidebar" : "Show sidebar") { withMotion(.large) { library.showsSidebar.toggle() } }
                .keyboardShortcut("s", modifiers: [.command, .control])
                .disabled(app.reader?.isFullScreen == true)
            Menu("Sidebar") {
                item(.sidebarDocuments)
                item(.sidebarContents)
                item(.sidebarPages)
            }
            .disabled(app.reader == nil)
            item(.sidePanel)
            item(.notes)
            item(.documentChat)
            item(.projectChat)
            item(.tutor)
            Divider()
            item(.zoomIn)
            item(.zoomOut)
            item(.actualSize)
            item(.fitWidth)
            item(.fitPage)
            Divider()
            item(.singlePage)
            item(.twoPages)
            item(.bookPages)
            Divider()
            Picker("Appearance", selection: Binding(get: { app.settings.appearance }, set: { value in app.updateSettings { $0.appearance = value } })) {
                ForEach(Appearance.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .disabled(!app.isLoaded)
            Divider()
        }

        CommandMenu("Go") {
            item(.library)
            Divider()
            item(.previousPage)
            item(.nextPage)
            item(.goToPage)
            item(.returnToReading)
            Divider()
            item(.showPassage)
            item(.notesList)
        }

        CommandMenu("Annotate") {
            Menu("Highlight") {
                item(.highlightYellow)
                item(.highlightGreen)
                item(.highlightBlue)
                item(.highlightPink)
            }
            item(.comment)
            Divider()
            item(.define)
            item(.explain)
            item(.crossReference)
            Divider()
            item(.addNote)
            item(.deleteAnnotation)
            Divider()
            item(.deleteAllAnnotations)
        }

        CommandMenu("Chat") {
            item(.stopAnswering)
            item(.quoteInReply)
            Divider()
            item(.chooseSections)
            item(.clearChat)
            Divider()
            item(.endTutorSession)
        }

        CommandGroup(replacing: .help) {
            Link("ScholarLens Help", destination: Self.help)
        }
    }

    static let help = URL(string: "https://github.com/kcho29/ScholarLens/blob/main/native/README.md")!
}

/// One command, reading its own state, so that turning a page does not rebuild the whole menu bar.
private struct CommandItem: View {
    let command: AppCommand
    let center: CommandCenter

    var body: some View {
        Group {
            if let isChosen = center.isChosen(command) {
                Toggle(center.title(command), isOn: Binding(get: { isChosen }, set: { _ in center.run(command) }))
            } else {
                Button(center.title(command)) { center.run(command) }
            }
        }
        .keyboardShortcut(command.shortcut)
        .disabled(!center.isEnabled(command))
    }
}
