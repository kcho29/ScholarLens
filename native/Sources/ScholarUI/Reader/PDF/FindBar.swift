import SwiftUI

struct FindBar: View {
    @Bindable var find: FindModel
    /// Changes each time the field should take focus.
    let focusRequest: Int

    var body: some View {
        HStack(spacing: Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            FindField(text: $find.query, focusRequest: focusRequest, onNext: find.next, onPrevious: find.previous, onCancel: find.close)
            Text(find.status)
                .font(.meta)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .fixedSize()
            HStack(spacing: 0) {
                Button("Previous match", systemImage: "chevron.up") { find.previous() }.help("Previous match (⇧⌘G)")
                Button("Next match", systemImage: "chevron.down") { find.next() }.help("Next match (⌘G)")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(ToolButtonStyle())
            .fixedSize()
            .disabled(find.matches.isEmpty)
            Button("Done") { find.close() }.buttonStyle(SecondaryButtonStyle()).help("Close find (Esc)")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 6)
        .background(Color.panel)
    }
}
