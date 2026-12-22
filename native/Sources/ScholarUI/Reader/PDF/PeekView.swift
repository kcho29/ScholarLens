import SwiftUI

struct PeekView: View {
    let content: PeekContent
    let goToPage: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text(content.title).font(.headline)
            if let image = content.image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .border(.separator)
                    .accessibilityLabel("Preview of page \(content.page)")
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: Space.s) {
                        ForEach(content.entries) { entry in
                            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                                if content.entries.count > 1 { Text("\(entry.number)").foregroundStyle(.secondary).monospacedDigit() }
                                Text(entry.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: true)
            }
            Button("Go to page \(content.page)", action: goToPage).buttonStyle(.link)
        }
        .padding(Space.m)
        .frame(width: content.image == nil ? 380 : 520, alignment: .leading)
    }
}

final class PeekViewController: NSHostingController<PeekView> {
    init(content: PeekContent, goToPage: @escaping () -> Void) {
        super.init(rootView: PeekView(content: content, goToPage: goToPage))
        sizingOptions = .preferredContentSize
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }
}
