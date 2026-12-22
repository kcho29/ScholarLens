import ScholarCore
import SwiftUI

public struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var showsRail = true

    public init() {}

    public var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            SidebarView().navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 360)
        } detail: {
            if let reader = model.reader {
                ReaderView(session: reader)
                    .id(reader.document.id)
                    .navigationTitle(reader.document.name)
                    .inspector(isPresented: $showsRail) {
                        RailView(session: reader).inspectorColumnWidth(min: 300, ideal: 380, max: 600)
                    }
                    .toolbar {
                        ToolbarItem(placement: .navigation) {
                            Button("Library", systemImage: "chevron.backward") { model.closeReader() }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("Assistant", systemImage: "sidebar.trailing") { showsRail.toggle() }
                        }
                    }
            } else {
                LibraryView()
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .preferredColorScheme(model.settings.appearance.colorScheme)
        .task { if !model.isLoaded { await model.load() } }
        .alert("Something went wrong", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

public struct SettingsRoot: View {
    public init() {}
    public var body: some View { SettingsView() }
}

extension Appearance {
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
