import SwiftUI

/// A problem shown next to the control that caused it.
struct InlineError: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(.meta)
            .foregroundStyle(ErrorText())
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A strip along the bottom of a pane, for status and secondary actions.
struct BottomBar<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: Space.s) { content }
                .padding(.horizontal, Space.m)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        }
    }
}
