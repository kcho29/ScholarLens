import SwiftUI

/// Something Quick Open can do. Leave a command out of the list while it makes no sense.
struct QuickOpenCommand: Identifiable {
    let id: String
    var title: String
    var symbol: String
    /// Only shown. The menu item owns the shortcut.
    var shortcut: KeyboardShortcut?
    /// Other words it can be found by.
    var keywords: [String] = []
    var run: @MainActor () -> Void
}

/// Every command Quick Open offers. Screens add theirs with `.quickOpenCommands { … }`.
@MainActor
final class CommandRegistry {
    typealias Provider = @MainActor () -> [QuickOpenCommand]
    private var providers: [(owner: UUID, provider: Provider)] = []

    /// The provider is asked each time the panel looks, so titles and availability are always current.
    func add(_ owner: UUID, _ provider: @escaping Provider) {
        if let index = providers.firstIndex(where: { $0.owner == owner }) { providers[index].provider = provider } else { providers.append((owner, provider)) }
    }

    func remove(_ owner: UUID) { providers.removeAll { $0.owner == owner } }

    /// In the order added. The first of two commands with the same id wins.
    var commands: [QuickOpenCommand] {
        var seen: Set<String> = []
        return providers.flatMap { $0.provider() }.filter { seen.insert($0.id).inserted }
    }
}

private struct QuickOpenCommands: ViewModifier {
    @Environment(AppModel.self) private var app
    @State private var owner = UUID()
    let provider: CommandRegistry.Provider

    func body(content: Content) -> some View {
        content
            .onAppear { app.quickOpen.registry.add(owner, provider) }
            .onDisappear { app.quickOpen.registry.remove(owner) }
    }
}

extension View {
    /// Offers commands in Quick Open while this view is on screen.
    func quickOpenCommands(_ provider: @escaping CommandRegistry.Provider) -> some View { modifier(QuickOpenCommands(provider: provider)) }
}

extension KeyboardShortcut {
    /// As menus write it, such as "⇧⌘N".
    var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch key {
        case .return: text += "↩"
        case .delete: text += "⌫"
        case .escape: text += "⎋"
        case .tab: text += "⇥"
        case .space: text += "Space"
        case .upArrow: text += "↑"
        case .downArrow: text += "↓"
        case .leftArrow: text += "←"
        case .rightArrow: text += "→"
        default: text += String(key.character).uppercased()
        }
        return text
    }
}
