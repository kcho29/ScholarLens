import SwiftUI

/// Pages of the open document, for the sidebar. Each is drawn when it scrolls into view and released after.
struct PageThumbnails: View {
    let session: ReaderSession

    private static let columns = [GridItem(.adaptive(minimum: 84), spacing: Space.s)]

    var body: some View {
        if session.thumbnail == nil || session.pageCount == 0 {
            EmptyPane("No pages", symbol: "doc", detail: "Pages appear here once the document is open.")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Self.columns, spacing: Space.s) {
                        ForEach(1...session.pageCount, id: \.self) { page in
                            Button { session.go(to: page) } label: {
                                PageThumbnail(session: session, page: page, isCurrent: session.currentPage == page)
                            }
                            .buttonStyle(.plain)
                            .id(page)
                        }
                    }
                    .padding(.horizontal, Space.s)
                    .padding(.vertical, Space.xs)
                }
                .scrollIndicators(.never)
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var image: CGImage?
    @State private var isHovering = false

    private struct Request: Equatable {
        var page: Int
        var isDark: Bool
    }

    var body: some View {
        let isSlides = session.document.kind == .pptx
        let cellShape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        let pageShape = RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
        VStack(spacing: Space.xs) {
            Group {
                if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .scaledToFit()
                } else {
                    Color.raised.aspectRatio(isSlides ? 16 / 9 : 0.77, contentMode: .fit)
                }
            }
            .frame(maxWidth: 120, maxHeight: 148)
            .clipShape(pageShape)
            .background { pageShape.fill(Color.raised).elevation(.low) }
            .overlay {
                pageShape.strokeBorder(
                    isCurrent ? Color.actionFill : .border,
                    lineWidth: isCurrent ? (contrast == .increased ? 3 : 2) : 1
                )
            }

            Text("\(page)")
                .font(isCurrent ? .smallButtonText.weight(.semibold) : .meta)
                .foregroundStyle(isCurrent ? AnyShapeStyle(Color.onAction) : AnyShapeStyle(SecondaryText()))
                .monospacedDigit()
                .lineLimit(1)
                .padding(.horizontal, Space.s)
                .padding(.vertical, Space.xxs)
                .background(isCurrent ? Color.actionFill : .clear, in: .capsule)
        }
        .padding(Space.xs)
        .frame(maxWidth: .infinity)
        .background(isCurrent ? Color.quietFill : isHovering ? .hoverFill : .clear, in: cellShape)
        .contentShape(cellShape)
        .contentShape(.focusEffect, cellShape)
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isSlides ? "Slide \(page)" : "Page \(page)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: Request(page: page, isDark: session.isDarkPaper ?? (colorScheme == .dark))) {
            image = nil
            // Skip pages that fly past.
            try? await Task.sleep(for: .milliseconds(30))
            if !Task.isCancelled { image = await session.thumbnail?(page) }
        }
        .onDisappear { image = nil }
    }
}
