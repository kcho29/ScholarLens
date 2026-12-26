import AppKit
import SwiftUI

// The window: a stone frame with the dark-ink sidebar on it, and floating rounded panels above the frame.

enum Shell {
    /// Between the panels, and around them.
    static let gap = Space.s
    static let header: CGFloat = 52
    static let divider = gap
    static let grip: CGFloat = 9
    /// Close, minimise and zoom lie here when there is no sidebar.
    static let windowButtons: CGFloat = 80
}

enum SidebarWidth {
    static let standard: CGFloat = 248
    static let range: ClosedRange<CGFloat> = 216...420
    static func fitting(_ width: CGFloat) -> CGFloat { min(max(width, range.lowerBound), range.upperBound) }

    /// When the window shrinks, leave space for the paper without changing the user's saved width.
    static func fitting(_ width: CGFloat, in total: CGFloat, besideRail: Bool) -> CGFloat {
        let reserved = RailWidth.document + Shell.divider + (besideRail ? RailWidth.range.lowerBound + Shell.divider : 0) + Shell.gap
        return fitting(min(width, total - reserved))
    }
}

extension View {
    /// One of the window's floating Astryx panels. Without rounding it fills the window, for reading in full screen.
    func shellPanel(_ fill: Color = .sheet, isRounded: Bool = true) -> some View {
        let shape = RoundedRectangle(cornerRadius: isRounded ? Radius.container : 0, style: .continuous)
        return frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill)
            .clipShape(shape)
            .overlay { if isRounded { shape.strokeBorder(Color.border).allowsHitTesting(false) } }
            // The shadow belongs to the shape alone, so that scrolling does not draw it again.
            .background { if isRounded { shape.fill(fill).elevation(.low) } }
    }

    /// Drags the window by an empty part of a header, as the system's title bar would.
    func movesWindow() -> some View { contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents(true) }
}

/// The row at the top of a panel.
struct PanelHeader<Content: View>: View {
    @Environment(LibraryModel.self) private var library
    /// The first panel makes room for the window's buttons when the sidebar is away.
    var isFirst = false
    var inset = Space.l
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.s) {
            if isFirst, !library.showsSidebar { SidebarToggle() }
            content
        }
        .padding(.leading, isFirst && !library.showsSidebar ? Shell.windowButtons : inset)
        .padding(.trailing, min(inset, Space.l))
        .frame(maxWidth: .infinity, minHeight: Shell.header, maxHeight: Shell.header)
        .background { Color.clear.movesWindow() }
    }
}

struct SidebarToggle: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Button { withMotion(.large) { library.showsSidebar.toggle() } } label: { Label("Sidebar", systemImage: "sidebar.leading").labelStyle(.iconOnly) }
            .buttonStyle(ToolButtonStyle())
            .help(library.showsSidebar ? "Hide the sidebar (⌃⌘S)" : "Show the sidebar (⌃⌘S)")
    }
}

// MARK: The document's tools

/// What a reader puts in the header above it. The header belongs to the window, so that Back is there while a document
/// opens and when it fails.
struct HeaderTools: PreferenceKey, Equatable {
    let id: ObjectIdentifier
    let view: AnyView

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    static var defaultValue: HeaderTools? { nil }
    static func reduce(value: inout HeaderTools?, nextValue: () -> HeaderTools?) { value = nextValue() ?? value }
}

extension View {
    /// The tools watch `owner` by themselves. They are handed over again only when it is another one.
    func headerTools(of owner: AnyObject, isShown: Bool = true, @ViewBuilder _ tools: () -> some View) -> some View {
        preference(key: HeaderTools.self, value: isShown ? HeaderTools(id: ObjectIdentifier(owner), view: AnyView(tools())) : nil)
    }
}

// MARK: The sidebar's parts

/// A key to press, as on the keyboard.
struct KeyCap: View {
    let keys: String

    var body: some View {
        Text(keys).font(.smallButtonText).foregroundStyle(Color.secondaryText)
            .padding(.horizontal, Space.xs + 1).frame(height: 18)
            .background(Color.quietFill, in: .rect(cornerRadius: Radius.inner, style: .continuous))
            .accessibilityHidden(true)
    }
}
