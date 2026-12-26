import SwiftUI

/// Shows its content once the assistant can answer, and the way to set it up until then.
/// Put it where a chat's composer goes, so what was already said stays readable:
///
///     RequiresModel { ComposerView(...) }
struct RequiresModel<Content: View>: View {
    @Environment(AppModel.self) private var app
    @ViewBuilder let content: Content

    var body: some View {
        switch app.modelManager.readiness {
        case .ready:
            content
        case .checking:
            HStack(spacing: Space.s) {
                ProgressView().controlSize(.small)
                Text("Checking the assistant…").foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .chatColumn()
            .padding(.vertical, Space.l)
        case .needsSetup:
            // As tall as its content: it is a scroll view, and would otherwise take half of the pane.
            ModelSetupView()
                .fixedSize(horizontal: false, vertical: true)
                .background(Color.raised, in: .rect(cornerRadius: Radius.container, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Radius.container, style: .continuous).strokeBorder(Color.border).allowsHitTesting(false) }
                .chatColumn()
                .padding(.vertical, Space.m)
        }
    }
}
