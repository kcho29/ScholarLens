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
        .background(Color.panel)
    }
}
