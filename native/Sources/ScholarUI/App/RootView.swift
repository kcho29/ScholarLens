import ScholarCore
import SwiftUI

public struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryModel.self) private var library

    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var columnsBeforeFullScreen: NavigationSplitViewVisibility?

    public init() {}

    public var body: some View {
        @Bindable var library = library
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView().navigationSplitViewColumnWidth(min: 200, ideal: 280, max: 500)
        } detail: {
            if let reader = model.reader {
                ReaderView(session: reader)
                    .id(reader.document.id)
                    // The session keeps the document as it was when opened, so look up the current name.
                    .navigationTitle(library.document(reader.document.id)?.name ?? reader.document.name)
                    .inspector(isPresented: $library.showsRail) {
                        RailView(session: reader).inspectorColumnWidth(min: 300, ideal: 380, max: 600)
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button("Library", systemImage: "chevron.backward") { model.closeReader() }
                                .help("Back to the library (⌘[)")
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("Side panel", systemImage: "sidebar.trailing") { library.showsRail.toggle() }
                                .help(library.showsRail ? "Hide notes and chat (⌃⌘I)" : "Show notes and chat (⌃⌘I)")
                        }
                    }
            } else {
                LibraryView()
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .modifier(LibraryDialogs())
        .readableText()
        .quickOpen()
        .background(WindowObserver(onActivate: { library.isWindowActive = true }, onLeave: { library.isWindowActive = false }, onClose: {}))
        .onChange(of: model.reader?.annotationRequests) {
            // Its thread or note is in the side panel.
            if model.reader?.activeAnnotationID != nil { library.showsRail = true }
        }
        .onChange(of: model.reader?.isFullScreen ?? false) { _, isFullScreen in
            if isFullScreen {
                columnsBeforeFullScreen = columns
                columns = .detailOnly
            } else if let before = columnsBeforeFullScreen {
                columns = before
                columnsBeforeFullScreen = nil
            }
        }
        .task { await library.start() }
        .onChange(of: model.reader?.document.id, initial: true) { _, id in
            if let id { library.noteOpened(id) }
        }
        .onChange(of: model.isLoaded) { library.rememberAppearance() }
        .onChange(of: library.appearance, initial: true) { _, appearance in
            library.rememberAppearance()
            // Set on the app, not the view: every window follows, and going back to the system look works.
            NSApplication.shared.appearance = appearance.nsAppearance
        }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

public struct SettingsRoot: View {
    public init() {}
    public var body: some View { SettingsView().readableText() }
}

extension Appearance {
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }

    var label: String {
        switch self {
        case .system: "Match system"
        case .light: "Light"
        case .dark: "Dark"
        }
    }
}
