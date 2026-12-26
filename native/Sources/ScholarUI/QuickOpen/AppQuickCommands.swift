import ScholarCore
import SwiftUI

/// The commands of the menu bar that make sense in Quick Open, with the same titles, shortcuts and conditions.
@MainActor
enum AppQuickCommands {
    static func all(app: AppModel, library: LibraryModel, openSettings: @escaping @MainActor () -> Void) -> [QuickOpenCommand] {
        guard library.phase == .ready else { return [] }
        var commands: [QuickOpenCommand] = []
        if app.reader != nil {
            commands += [
                .init(id: "library", title: "Back to library", symbol: "chevron.backward", shortcut: .init("["), keywords: ["close document"]) { app.closeReader() },
                .init(id: "rail", title: library.showsRail ? "Hide side panel" : "Show side panel", symbol: "sidebar.trailing", shortcut: .init("i", modifiers: [.command, .control]), keywords: ["inspector", "assistant"]) { library.showsRail.toggle() },
            ]
            commands += [(RailTab.marginalia, "Show notes", "note.text"), (.document, "Show document chat", "text.bubble"), (.project, "Show project chat", "bubble.left.and.bubble.right"), (.tutor, "Show tutor", "graduationcap")].map { tab, title, symbol in
                .init(id: "tab." + tab.rawValue, title: title, symbol: symbol, keywords: ["side panel"]) {
                    app.reader?.railTab = tab
                    library.showsRail = true
                }
            }
        }
        commands += [
            .init(id: "files", title: "Add files…", symbol: "doc.badge.plus", shortcut: .init("o"), keywords: ["import", "open"]) { library.picker = .files(projectID: library.destinationProjectID) },
            .init(id: "link", title: "Add from link…", symbol: "link", shortcut: .init("l", modifiers: [.command, .shift]), keywords: ["import", "web", "url", "article"]) { library.linkDestination = .init(projectID: library.destinationProjectID) },
            .init(id: "folder", title: "Open folder as project…", symbol: "externaldrive", shortcut: .init("o", modifiers: [.command, .shift]), keywords: ["import"]) { library.picker = .folder },
            .init(id: "project", title: "New project…", symbol: "folder.badge.plus", shortcut: .init("n", modifiers: [.command, .shift])) { library.present(.newProject(moving: [])) },
            .init(id: "web-import", title: "Import web library…", symbol: "square.and.arrow.down", keywords: ["migrate", "webapp", "export", "sync"]) {
                app.settingsEditor.tab = .library
                openSettings()
            },
        ]
        if app.reader == nil {
            commands.append(.init(id: "search", title: "Filter documents", symbol: "line.3.horizontal.decrease", shortcut: .init("f"), keywords: ["find", "filter", "search library"]) { library.isSearchFocused = true })
            if let project = library.scopeProject, project.folderPath != nil {
                commands.append(.init(id: "rescan", title: "Rescan folder", symbol: "arrow.clockwise", shortcut: .init("r"), keywords: ["refresh", "sync"]) { Task { await library.rescan(project) } })
            }
        }
        commands += [(Appearance.light, "Use light appearance", "sun.max"), (.dark, "Use dark appearance", "moon"), (.system, "Match system appearance", "circle.lefthalf.filled")]
            .filter { $0.0 != app.settings.appearance }
            .map { look, title, symbol in .init(id: "look." + look.rawValue, title: title, symbol: symbol, keywords: ["theme", "mode"]) { app.updateSettings { $0.appearance = look } } }
        commands.append(.init(id: "settings", title: "Settings…", symbol: "gearshape", shortcut: .init(","), keywords: ["preferences", "model"], run: openSettings))
        if let index = app.services.index {
            commands.append(.init(id: "rebuild", title: "Rebuild search index", symbol: "arrow.triangle.2.circlepath", keywords: ["reindex", "repair"]) { index.rebuild() })
        }
        return commands
    }
}
