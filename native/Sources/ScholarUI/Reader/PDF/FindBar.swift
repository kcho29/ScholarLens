import SwiftUI

struct FindBar: View {
    @Bindable var find: FindModel
    /// Changes each time the field should take focus.
    let focusRequest: Int
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Find in document", text: $find.query)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .onKeyPress(keys: [.return], phases: [.down, .repeat]) { press in
                    press.modifiers.contains(.shift) ? find.previous() : find.next()
                    return .handled
                }
                .onExitCommand { find.close() }
            Text(find.status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
            ControlGroup {
                Button("Previous match", systemImage: "chevron.up") { find.previous() }.help("Previous match (⇧⌘G)")
                Button("Next match", systemImage: "chevron.down") { find.next() }.help("Next match (⌘G)")
            }
            .labelStyle(.iconOnly)
            .fixedSize()
            .disabled(find.matches.isEmpty)
            Button("Done") { find.close() }.help("Close find (Esc)")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 6)
        .background(.bar)
        .onChange(of: focusRequest, initial: true) {
            isFocused = true
            // Command-F again selects what is there, once the field has focus.
            Task { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) }
        }
    }
}
