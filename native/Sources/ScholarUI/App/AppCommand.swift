import ScholarCore
import SwiftUI

/// Everything the menu bar can do, and its shortcut. Tooltips and tests read the shortcuts from here.
enum AppCommand: CaseIterable {
    case newProject, addFiles, addLink, openFolder, quickOpen, exportAnnotations
    case openSelection, quickLook, rename, delete, rescan
    case find, findNext, findPrevious
    case zoomIn, zoomOut, actualSize, fitWidth, fitPage, singlePage, twoPages, bookPages
    case sidePanel, notes, documentChat, projectChat, tutor
    case sidebarDocuments, sidebarContents, sidebarPages
    case library, previousPage, nextPage, goToPage, returnToReading, showPassage, notesList
    case highlightYellow, highlightGreen, highlightBlue, highlightPink
    case comment, define, explain, crossReference, addNote, deleteAnnotation, deleteAllAnnotations
    case stopAnswering, clearChat, chooseSections, quoteInReply, endTutorSession

    var shortcut: KeyboardShortcut? {
        switch self {
        case .newProject: .init("n", modifiers: [.command, .shift])
        case .addFiles: .init("o")
        case .addLink: .init("l", modifiers: [.command, .shift])
        case .openFolder: .init("o", modifiers: [.command, .shift])
        case .quickOpen: .init("k")
        case .exportAnnotations: .init("e", modifiers: [.command, .shift])
        case .openSelection: .init(.downArrow)
        case .quickLook: .init("y")
        case .rename: nil
        case .delete: .init(.delete)
        case .rescan: .init("r")
        case .find: .init("f")
        case .findNext: .init("g")
        case .findPrevious: .init("g", modifiers: [.command, .shift])
        case .zoomIn: .init("+")
        case .zoomOut: .init("-")
        case .actualSize: .init("0")
        case .fitWidth: .init("9")
        case .fitPage: .init("9", modifiers: [.command, .option])
        case .singlePage: .init("1")
        case .twoPages: .init("2")
        case .bookPages: .init("3")
        case .sidePanel: .init("i", modifiers: [.command, .control])
        case .notes: .init("1", modifiers: [.command, .option])
        case .documentChat: .init("2", modifiers: [.command, .option])
        case .projectChat: .init("3", modifiers: [.command, .option])
        case .tutor: .init("4", modifiers: [.command, .option])
        case .sidebarDocuments, .sidebarContents, .sidebarPages: nil
        case .library: .init("[")
        // The plain arrows work too, but a menu would take them from text fields.
        case .previousPage: .init(.leftArrow, modifiers: [.command, .option])
        case .nextPage: .init(.rightArrow, modifiers: [.command, .option])
        case .goToPage: .init("g", modifiers: [.command, .option])
        case .returnToReading: .init("b", modifiers: [.command, .control])
        case .showPassage: .init("j")
        case .notesList: .init("[", modifiers: [.command, .option])
        case .highlightYellow: .init("1", modifiers: [.command, .control])
        case .highlightGreen: .init("2", modifiers: [.command, .control])
        case .highlightBlue: .init("3", modifiers: [.command, .control])
        case .highlightPink: .init("4", modifiers: [.command, .control])
        case .comment: .init("n", modifiers: [.command, .control])
        case .define: .init("l", modifiers: [.command, .control])
        case .explain: .init("e", modifiers: [.command, .control])
        case .crossReference: .init("r", modifiers: [.command, .control])
        case .addNote: .init("m", modifiers: [.command, .control])
        case .deleteAnnotation: .init(.delete, modifiers: [.command, .option])
        case .deleteAllAnnotations: nil
        case .stopAnswering: .init(".")
        case .clearChat: .init("k", modifiers: [.command, .shift])
        case .chooseSections: .init("l", modifiers: [.command, .option])
        case .quoteInReply: .init("'")
        case .endTutorSession: .init(".", modifiers: [.command, .option])
        }
    }

    /// What the viewer does for it.
    var readerAction: ReaderShortcut? {
        switch self {
        case .findNext: .findNext
        case .findPrevious: .findPrevious
        case .zoomIn: .zoomIn
        case .zoomOut: .zoomOut
        case .actualSize: .actualSize
        case .fitWidth: .fitWidth
        case .fitPage: .fitPage
        case .singlePage: .layout(.single)
        case .twoPages: .layout(.paired)
        case .bookPages: .layout(.book)
        case .previousPage: .previousPage
        case .nextPage: .nextPage
        case .goToPage: .goToPage
        default: nil
        }
    }

    fileprivate var paneAction: PaneActions.Action? {
        switch self {
        case .stopAnswering: .stopAnswering
        case .clearChat: .clearChat
        case .deleteAllAnnotations: .deleteAllAnnotations
        case .chooseSections: .chooseSections
        case .quoteInReply: .quoteInReply
        case .endTutorSession: .endTutorSession
        default: nil
        }
    }

    fileprivate var highlight: HighlightColor? {
        switch self {
        case .highlightYellow: .yellow
        case .highlightGreen: .green
        case .highlightBlue: .blue
        case .highlightPink: .pink
        default: nil
        }
    }

    fileprivate var railTab: RailTab? {
        switch self {
        case .notes: .marginalia
        case .documentChat: .document
        case .projectChat: .project
        case .tutor: .tutor
        default: nil
        }
    }

    fileprivate var sidebarTab: LibraryModel.ReaderTab? {
        switch self {
        case .sidebarDocuments: .documents
        case .sidebarContents: .contents
        case .sidebarPages: .pages
        default: nil
        }
    }
}

/// What a viewer offers the menu bar.
@MainActor
protocol ReaderCommands: AnyObject {
    func can(_ shortcut: ReaderShortcut) -> Bool
    @discardableResult func perform(_ shortcut: ReaderShortcut) -> Bool
    /// The page layout to tick, if the viewer has one.
    var shownLayout: PageLayout? { get }
    var returnPage: Int? { get }
    func returnToReading()
    var canAddNote: Bool { get }
    func addNote()
    func perform(_ action: SelectionAction)
    func showActions(input: SelectionInput?)
}

extension ReaderCommands {
    var shownLayout: PageLayout? { nil }
    var returnPage: Int? { nil }
    func returnToReading() {}
    var canAddNote: Bool { false }
    func addNote() {}
    func perform(_ action: SelectionAction) {}
    func showActions(input: SelectionInput?) {}
}

/// Titles, availability and effects of the commands.
@MainActor
struct CommandCenter {
    let app: AppModel
    let library: LibraryModel

    private var isReady: Bool { library.phase == .ready }
    /// Shortcuts must not reach the document or the table from Settings, a sheet or a file dialog.
    private var isFront: Bool { library.isWindowActive && library.dialog == nil && library.linkDestination == nil }
    /// The library table is showing, with something selected and no text being typed.
    var actsOnSelection: Bool { isFront && app.reader == nil && !library.selection.isEmpty && !library.isSearchFocused }
    private var reader: ReaderSession? { isFront ? app.reader : nil }
    private var activeAnnotation: Annotation? {
        guard let reader, library.showsRail, reader.railTab == .marginalia, let id = reader.activeAnnotationID else { return nil }
        return app.annotations(for: reader.document.id).first { $0.id == id }
    }

    func title(_ command: AppCommand) -> String {
        switch command {
        case .newProject: "New project…"
        case .addFiles: "Add files…"
        case .addLink: "Add from link…"
        case .openFolder: "Open folder as project…"
        case .quickOpen: "Quick open…"
        case .exportAnnotations: "Export annotations…"
        case .openSelection: "Open"
        case .quickLook: "Quick Look"
        case .rename: "Rename…"
        case .delete: "Delete…"
        case .rescan: "Rescan folder"
        case .find: app.reader == nil ? "Filter documents" : "Find in document…"
        case .findNext: "Find next"
        case .findPrevious: "Find previous"
        case .zoomIn: "Zoom in"
        case .zoomOut: "Zoom out"
        case .actualSize: "Actual size"
        case .fitWidth: "Fit width"
        case .fitPage: "Fit page"
        case .singlePage: PageLayout.single.title
        case .twoPages: PageLayout.paired.title
        case .bookPages: PageLayout.book.title
        case .sidePanel: library.showsRail ? "Hide side panel" : "Show side panel"
        case .notes: "Notes"
        case .documentChat: "Document chat"
        case .projectChat: "Project chat"
        case .tutor: "Tutor"
        case .sidebarDocuments: "Documents"
        case .sidebarContents: "Contents"
        case .sidebarPages: "Pages"
        case .library: "Back to library"
        case .previousPage: app.reader?.document.kind == .pptx ? "Previous slide" : "Previous page"
        case .nextPage: app.reader?.document.kind == .pptx ? "Next slide" : "Next page"
        case .goToPage: "Go to page…"
        case .returnToReading: reader?.commands?.returnPage.map { "Return to page \($0)" } ?? "Return to reading"
        case .showPassage: "Show on page"
        case .notesList: "Back to list of notes"
        case .highlightYellow, .highlightGreen, .highlightBlue, .highlightPink: command.highlight?.label ?? ""
        case .comment: "Add comment…"
        case .define: "Define"
        case .explain: "Explain…"
        case .crossReference: "Cross-reference"
        case .addNote: "Add note to page"
        case .deleteAnnotation: "Delete annotation"
        case .deleteAllAnnotations: "Delete all annotations in this document…"
        case .stopAnswering: "Stop answering"
        case .clearChat: "Clear chat…"
        case .chooseSections: "Choose a page or sections…"
        case .quoteInReply: "Quote in reply"
        case .endTutorSession: "End tutor session"
        }
    }

    func isEnabled(_ command: AppCommand) -> Bool {
        if let action = command.readerAction { return reader?.commands?.can(action) == true }
        if let action = command.paneAction { return isFront && app.paneActions.offers(action) }
        if command.highlight != nil { return canActOnText }
        if let tab = command.sidebarTab { return reader?.isFullScreen == false && (tab != .pages || app.reader?.document.kind == .pdf) }
        if command.railTab != nil { return reader != nil }
        return switch command {
        case .newProject, .addFiles, .addLink, .openFolder: isReady
        case .quickOpen: app.isLoaded
        case .openSelection, .quickLook, .delete: actsOnSelection
        case .rename: actsOnSelection && library.selection.count == 1
        case .rescan: isFront && app.reader == nil && library.scopeProject.map { $0.folderPath != nil && !library.rescanning.contains($0.id) } == true
        case .find: app.reader == nil ? isReady && isFront : reader?.commands?.can(.find) == true
        case .sidePanel, .library: reader != nil
        case .returnToReading: reader?.commands?.returnPage != nil
        // Presentations have no export, and a document that did not open has no viewer.
        case .exportAnnotations: reader.map { $0.commands?.can(.find) == true && $0.document.kind != .pptx && !app.annotations(for: $0.document.id).isEmpty } == true
        case .showPassage, .notesList, .deleteAnnotation: activeAnnotation != nil
        case .comment, .define, .explain, .crossReference: canActOnText
        case .addNote: reader?.commands?.canAddNote == true
        default: false
        }
    }

    private var canActOnText: Bool { reader?.selection != nil && reader?.commands != nil }

    /// Whether to show a tick. Nil for commands that are not a choice.
    func isChosen(_ command: AppCommand) -> Bool? {
        if case .layout(let layout) = command.readerAction { return app.reader?.commands?.shownLayout == layout }
        if let tab = command.railTab { return library.showsRail && app.reader?.railTab == tab }
        if let tab = command.sidebarTab { return app.reader != nil && library.showsSidebar && library.readerTab == tab }
        return nil
    }

    func run(_ command: AppCommand) {
        // A shortcut can arrive before the menu has caught up.
        guard isEnabled(command) else { return }
        if let action = command.readerAction { app.reader?.commands?.perform(action); return }
        if let action = command.paneAction { return app.paneActions.run(action) }
        if let color = command.highlight { app.reader?.commands?.perform(.highlight(color)); return }
        if let tab = command.sidebarTab {
            library.readerTab = tab
            library.showsSidebar = true
            return
        }
        if let tab = command.railTab {
            app.reader?.railTab = tab
            library.showsRail = true
            return
        }
        switch command {
        case .newProject: library.present(.newProject(moving: []))
        case .addFiles: library.picker = .files(projectID: library.destinationProjectID)
        case .addLink: library.linkDestination = .init(projectID: library.destinationProjectID)
        case .openFolder: library.picker = .folder
        case .quickOpen: app.quickOpen.toggle()
        case .exportAnnotations: app.reader?.exportRequests += 1
        case .openSelection: if let first = library.selectedDocuments.first { library.open(first.id) }
        case .quickLook: library.quickLook(library.selectedDocuments)
        case .rename: if let first = library.selectedDocuments.first { library.present(.renameDocument(first)) }
        case .delete: library.confirmDeletingSelection()
        case .rescan: if let project = library.scopeProject { Task { await library.rescan(project) } }
        case .find: if let reader = app.reader { reader.commands?.perform(.find) } else { library.isSearchFocused = true }
        case .sidePanel: library.showsRail.toggle()
        case .library: app.closeReader()
        case .returnToReading: reader?.commands?.returnToReading()
        case .showPassage: if let annotation = activeAnnotation { app.reader?.showAnnotation(annotation) }
        case .notesList: app.reader?.activeAnnotationID = nil
        case .deleteAnnotation:
            if let reader = app.reader, let annotation = activeAnnotation { app.marginalia.editor(for: reader).delete(annotation.id) }
        case .comment: app.reader?.commands?.showActions(input: .comment)
        case .explain: app.reader?.commands?.showActions(input: .explain)
        case .define: app.reader?.commands?.perform(.define)
        case .crossReference: app.reader?.commands?.perform(.crossReference)
        case .addNote: app.reader?.commands?.addNote()
        default: break
        }
    }
}

/// What the panes on screen offer the menu bar. Attach `menuAction` to the control that does the same.
@MainActor @Observable
final class PaneActions {
    enum Action { case stopAnswering, clearChat, chooseSections, quoteInReply, endTutorSession, deleteAllAnnotations }

    final class Offer { var run: () -> Void = {} }

    private var offers: [Action: Offer] = [:]

    func offers(_ action: Action) -> Bool { offers[action] != nil }
    func run(_ action: Action) { offers[action]?.run() }
    func add(_ action: Action, _ offer: Offer) { if offers[action] !== offer { offers[action] = offer } }
    /// Only its owner may take an offer back: a new pane can appear before the old one goes.
    func remove(_ action: Action, _ offer: Offer) { if offers[action] === offer { offers[action] = nil } }
}

private struct PaneMenuAction: ViewModifier {
    @Environment(AppModel.self) private var app: AppModel?
    @State private var offer = PaneActions.Offer()
    let action: PaneActions.Action
    let isEnabled: Bool
    let run: () -> Void

    func body(content: Content) -> some View {
        // Kept current, since what it captures changes with the view.
        offer.run = run
        return content
            .onAppear { update(isEnabled) }
            .onChange(of: isEnabled) { update(isEnabled) }
            .onDisappear { update(false) }
    }

    private func update(_ isOffered: Bool) {
        if isOffered { app?.paneActions.add(action, offer) } else { app?.paneActions.remove(action, offer) }
    }
}

extension View {
    /// Lets the menu bar do what this control does, while it is on screen.
    func menuAction(_ action: PaneActions.Action, isEnabled: Bool = true, run: @escaping () -> Void) -> some View {
        modifier(PaneMenuAction(action: action, isEnabled: isEnabled, run: run))
    }
}
