import ScholarCore
import SwiftUI

public struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryModel.self) private var library

    public init() {}

    public var body: some View {
        // In full screen there is nothing but the document, up to the edges.
        let isImmersed = model.reader?.isFullScreen ?? false
        GeometryReader { geometry in
            let total = geometry.size.width
            let width = SidebarWidth.fitting(library.sidebarWidth, in: total, besideRail: library.showsRail)
            HStack(spacing: 0) {
                if library.showsSidebar {
                    SidebarView()
                        .frame(width: width)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    PanelDivider(side: .sidebar, width: width, reset: SidebarWidth.standard) { wanted in
                        library.sidebarWidth = SidebarWidth.fitting(wanted, in: total, besideRail: library.showsRail)
                    }
                    .resizeTarget()
                }
                Group {
                    if let reader = model.reader {
                        ReaderScreen(session: reader, isImmersed: isImmersed)
                    } else {
                        LibraryView().shellPanel()
                    }
                }
                .padding([.vertical, .trailing], isImmersed ? 0 : Shell.gap)
                .padding(.leading, isImmersed || library.showsSidebar ? 0 : Shell.gap)
            }
        }
        .background(Color.frame)
        .frame(minWidth: 900, minHeight: 560)
        .ignoresSafeArea(.container, edges: .top)
        .onGeometryChange(for: Bool.self) { $0.size.width < RailWidth.threeColumnMinimum } action: { library.isCompactReader = $0 }
        .modifier(LibraryDialogs())
        .readableText()
        .tint(.linkText)
        .quickOpen()
        .background(WindowSetup(title: windowTitle) { window in library.undoManager = { [weak window] in window?.undoManager } })
        .background(WindowObserver(onActivate: { library.isWindowActive = true }, onLeave: { library.isWindowActive = false }, onClose: {}))
        .onChange(of: model.reader?.railRequests) { _, count in
            if let count, count > 0 { library.showsRail = true }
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

    private var windowTitle: String {
        guard let reader = model.reader else { return library.title }
        return (library.document(reader.document.id) ?? reader.document).shortName
    }
}

public struct SettingsRoot: View {
    public init() {}
    public var body: some View { SettingsView().readableText().tint(.linkText) }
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

/// The document, with its tools above it and the side panel beside it.
private struct ReaderScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryModel.self) private var library
    let session: ReaderSession
    let isImmersed: Bool
    @State private var tools: HeaderTools?

    var body: some View {
        @Bindable var library = library
        ReaderSplit(showsRail: library.showsRail, railWidth: $library.railWidth) {
            VStack(spacing: 0) {
                if !isImmersed {
                    PanelHeader(isFirst: true) {
                        Button { model.closeReader() } label: { ToolLabel("Library", "chevron.backward", false) }
                            .buttonStyle(ToolButtonStyle())
                            .help("Back to the library (⌘[)")
                        // The session keeps the document as it was when opened, so look up the current name.
                        let document = library.document(session.document.id) ?? session.document
                        TitleAndProject {
                            Text(document.shortName)
                                .font(.paneTitle).lineLimit(2).truncationMode(.middle).help(document.name)
                            ReaderProjectMenu(document: document)
                        }
                        if let tools { tools.view.id(tools.id).layoutPriority(1) }
                        Button { withMotion(.large) { library.showsRail.toggle() } } label: {
                            ToolLabel("Notes and chat", "sidebar.trailing", !library.showsRail && library.showsSidebar)
                        }
                            .buttonStyle(ToolButtonStyle(isOn: library.showsRail))
                            .help(library.showsRail ? "Hide notes and chat (⌃⌘I)" : "Show notes and chat (⌃⌘I)")
                    }
                    Hairline()
                }
                ReaderView(session: session).id(session.document.id)
            }
            .overlay(alignment: .bottom) {
                // Above the page controls and the reading map.
                if !isImmersed, library.notice != nil { FloatingBar { NoticeLine() }.padding(.bottom, ControlHeight.bar) }
            }
            .onPreferenceChange(HeaderTools.self) { value in MainActor.assumeIsolated { tools = value } }
            .shellPanel(isRounded: !isImmersed)
        } rail: {
            RailView(session: session).shellPanel(.panel, isRounded: !isImmersed)
        }
    }
}

/// The name of the paper and its project, side by side. The name keeps enough room to tell which paper it is, so where
/// space is short the tools beside it lose their words and the project is only its symbol.
struct TitleAndProject: Layout {
    static let leastTitle: CGFloat = 140

    static func widths(title: CGFloat, project: CGFloat, symbol: CGFloat, in width: CGFloat) -> (title: CGFloat, project: CGFloat) {
        let project = min(title, leastTitle) + Space.s + project <= width ? project : symbol
        return (min(title, max(width - Space.s - project, 0)), project)
    }

    private func widths(_ subviews: Subviews, in width: CGFloat) -> (title: CGFloat, project: CGFloat) {
        Self.widths(
            title: subviews[0].sizeThatFits(.unspecified).width, project: subviews[1].sizeThatFits(.unspecified).width,
            symbol: subviews[1].sizeThatFits(.zero).width, in: width
        )
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let title = subviews[0].sizeThatFits(.unspecified).width
        let least = min(title, Self.leastTitle) + Space.s + subviews[1].sizeThatFits(.zero).width
        let width = max(proposal.width ?? title + Space.s + subviews[1].sizeThatFits(.unspecified).width, least)
        let parts = widths(subviews, in: width)
        let heights = zip(subviews, [parts.title, parts.project]).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: proposal.height)).height }
        return CGSize(width: width, height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let parts = widths(subviews, in: bounds.width)
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: parts.title, height: bounds.height))
        subviews[1].place(at: CGPoint(x: bounds.minX + parts.title + Space.s, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: parts.project, height: bounds.height))
    }
}

/// Compact project pill in the reader header so a paper can be filed or moved without leaving it.
private struct ReaderProjectMenu: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryModel.self) private var library
    let document: Document

    var body: some View {
        let current = library.project(document.projectID)
        Menu {
            if let current {
                Button("Open “\(current.name)”", systemImage: "arrow.left") {
                    library.scope = .project(current.id)
                    model.closeReader()
                }
                Divider()
            }
            MoveMenuItems(documents: [document])
        } label: {
            let symbol = Image(systemName: current == nil ? "tray" : current?.folderPath == nil ? "folder" : "externaldrive")
                .font(.system(size: 10, weight: .medium))
                .accessibilityHidden(true)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Space.xs) {
                    symbol
                    Text(current?.name ?? "Unfiled")
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 120)
                        .fixedSize()
                }
                symbol
            }
            .font(.meta)
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, Space.s)
            .padding(.vertical, Space.xs)
            .background(Color.quietFill, in: Capsule(style: .circular))
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("Project, \(current?.name ?? "Unfiled")")
        .help(current.map { "In “\($0.name)” — click to move or open project" } ?? "Unfiled — click to add to a project")
    }
}

/// The app draws its own title bar.
private struct WindowSetup: NSViewRepresentable {
    let title: String
    let found: @MainActor (NSWindow) -> Void

    final class Probe: NSView {
        var found: @MainActor (NSWindow) -> Void = { _ in }
        var title = "" {
            didSet {
                guard let window, window.title != title else { return }
                window.title = title
                // A new title makes AppKit lay out the title bar at once.
                placeButtons()
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.backgroundColor = .frame
            window?.titlebarAppearsTransparent = true
            window?.titleVisibility = .hidden
            window?.styleMask.insert(.fullSizeContentView)
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            found(window)
            window.title = title
            // The title bar is laid out again at many moments, and this one follows all of them.
            for name in [NSWindow.didUpdateNotification, NSWindow.didResizeNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(placeButtons), name: name, object: window)
            }
            placeButtons()
        }

        /// Brings close, minimise and zoom in line with the headers. AppKit puts them back whenever it lays out the title
        /// bar, and has no setting for this.
        @objc private func placeButtons() {
            guard let window, !window.styleMask.contains(.fullScreen), let bar = window.standardWindowButton(.closeButton)?.superview, let container = bar.superview else { return }
            let height = 2 * (Shell.gap + Shell.header / 2)
            if container.frame.size == CGSize(width: 88, height: height), let close = window.standardWindowButton(.closeButton), close.frame.minX == 24, close.frame.midY == height / 2 { return }
            // Only as wide as the buttons, so that it takes no clicks from the headers.
            container.frame = CGRect(x: 0, y: window.frame.height - height, width: 88, height: height)
            bar.frame = container.bounds
            for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind) else { continue }
                button.setFrameOrigin(CGPoint(x: 24 + CGFloat(index) * 20, y: (height - button.frame.height) / 2))
            }
        }
    }
    func makeNSView(context: Context) -> Probe {
        let probe = Probe()
        probe.found = found
        return probe
    }
    func updateNSView(_ view: Probe, context: Context) { view.title = title }
}
