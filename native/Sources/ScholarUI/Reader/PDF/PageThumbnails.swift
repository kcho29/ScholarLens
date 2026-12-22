import SwiftUI

/// Pages of the open document, for the sidebar. Each is drawn when it scrolls into view and released after.
struct PageThumbnails: View {
    let session: ReaderSession

    var body: some View {
        if session.thumbnail == nil || session.pageCount == 0 {
            EmptyPane("No pages", symbol: "doc", detail: "Pages appear here once the document is open.")
        } else {
            ScrollViewReader { proxy in
                List(1...session.pageCount, id: \.self) { page in
                    Button { session.go(to: page) } label: {
                        PageThumbnail(session: session, page: page, isCurrent: session.currentPage == page)
                    }
                    .buttonStyle(.plain)
                    .listRowSeparator(.hidden)
                }
                .listStyle(.sidebar)
                .onAppear { proxy.scrollTo(session.currentPage, anchor: .center) }
                .onChange(of: session.currentPage) { proxy.scrollTo(session.currentPage) }
            }
        }
    }
}

private struct PageThumbnail: View {
    let session: ReaderSession
    let page: Int
    let isCurrent: Bool
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: Space.xs) {
            Group {
                if let image { Image(decorative: image, scale: 2) } else { Color(nsColor: .textBackgroundColor).frame(width: 93, height: 120) }
            }
            .clipShape(.rect(cornerRadius: 3, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 3, style: .continuous).strokeBorder(isCurrent ? Color.brand : .primary.opacity(0.14), lineWidth: isCurrent ? 3 : 1) }
            .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
            Text("\(page)")
                .font(.caption.weight(isCurrent ? .semibold : .regular))
                .foregroundStyle(isCurrent ? AnyShapeStyle(.white) : AnyShapeStyle(SecondaryText()))
                .monospacedDigit()
                .padding(.horizontal, 7)
                .padding(.vertical, 1)
                .background(isCurrent ? Color.brandFill : .clear, in: .capsule)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 148)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: page) {
            image = nil
            // Skip pages that fly past.
            try? await Task.sleep(for: .milliseconds(30))
            if !Task.isCancelled { image = await session.thumbnail?(page) }
        }
        .onDisappear { image = nil }
    }
}
