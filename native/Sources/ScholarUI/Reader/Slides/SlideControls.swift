import SwiftUI

/// One row, floating over the slide in full screen.
struct SlideControls: View {
    let slides: SlidesController

    var body: some View {
        HStack(spacing: 2) {
            SlideNumberControls(slides: slides)
            Spacer(minLength: 0)
            Button { slides.find.isPresented ? slides.find.close() : slides.showFind() } label: { ToolLabel("Find", "magnifyingglass") }
                .help("Find in document (⌘F)")
            Button { slides.toggleFullScreen() } label: { ToolLabel(slides.isFullScreen ? "Exit" : "Full screen", slides.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") }
                .help(slides.isFullScreen ? "Exit full screen (F or Esc)" : "Full screen (F)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ToolButtonStyle())
    }
}

/// Beside the name of the document, with less as there is less room.
struct SlideHeaderControls: View {
    let slides: SlidesController

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showsWords: true)
            row(showsWords: false)
            HStack(spacing: 2) {
                SlideCount(slides: slides, isShort: true)
                Menu {
                    Button("Previous slide") { slides.previousSlide() }.disabled(!slides.canGoBack)
                    Button("Next slide") { slides.nextSlide() }.disabled(!slides.canGoForward)
                    Divider()
                    Button("Find in document") { slides.showFind() }
                    Button("Full screen") { slides.toggleFullScreen() }
                } label: { Label("More", systemImage: "ellipsis") }
                    .fixedSize()
                    .help("Slides, find and full screen")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ToolButtonStyle())
        .menuStyle(.button)
        .menuIndicator(.hidden)
    }

    private func row(showsWords: Bool) -> some View {
        HStack(spacing: 2) {
            SlideNumberControls(slides: slides, isShort: !showsWords)
            Button { slides.find.isPresented ? slides.find.close() : slides.showFind() } label: { ToolLabel("Find", "magnifyingglass", showsWords) }
                .help("Find in document (⌘F)")
            Button { slides.toggleFullScreen() } label: { ToolLabel("Full screen", "arrow.up.left.and.arrow.down.right", showsWords) }
                .help("Full screen (F)")
        }
    }
}

private struct SlideCount: View {
    let slides: SlidesController
    var isShort = false

    var body: some View {
        let words = slides.slide == nil ? "No slides" : "Slide \(slides.number) of \(slides.slideCount)"
        Text(isShort && slides.slide != nil ? "\(slides.number) / \(slides.slideCount)" : words)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .frame(minWidth: isShort ? 44 : 110)
            .accessibilityLabel(words)
    }
}

private struct SlideNumberControls: View {
    let slides: SlidesController
    var isShort = false

    var body: some View {
        HStack(spacing: 2) {
            Button("Previous slide", systemImage: "chevron.left") { slides.previousSlide() }
                .help("Previous slide (← or ⌥⌘←)")
                .disabled(!slides.canGoBack)
            SlideCount(slides: slides, isShort: isShort)
            Button("Next slide", systemImage: "chevron.right") { slides.nextSlide() }
                .help("Next slide (→ or ⌥⌘→)")
                .disabled(!slides.canGoForward)
        }
    }
}

/// Every slide in a row. Each is drawn when it scrolls into view and released after.
struct SlideStrip: View {
    let slides: SlidesController

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: Space.s) {
                    ForEach(1...max(1, slides.slideCount), id: \.self) { number in
                        Button { slides.go(to: number) } label: {
                            SlideThumbnail(slides: slides, number: number, isCurrent: number == slides.number)
                        }
                        .buttonStyle(.plain)
                        .help("Slide \(number)")
                    }
                }
                .padding(.horizontal, Space.m)
                .padding(.vertical, Space.s)
            }
            .onAppear { proxy.scrollTo(slides.number, anchor: .center) }
            .onChange(of: slides.number) { proxy.scrollTo(slides.number, anchor: .center) }
        }
        .frame(height: 82)
        .background(Color.panel)
    }
}

private struct SlideThumbnail: View {
    @Environment(\.colorScheme) private var colorScheme
    let slides: SlidesController
    let number: Int
    let isCurrent: Bool
    @State private var image: CGImage?

    private struct Request: Equatable {
        var number: Int
        var isDark: Bool
    }

    var body: some View {
        let request = Request(number: number, isDark: colorScheme == .dark)
        VStack(spacing: Space.xs) {
            ZStack {
                Color.raised
                if let image { Image(decorative: image, scale: 2).resizable() }
            }
            .frame(width: 80, height: 45)
            .clipShape(.rect(cornerRadius: Radius.inner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.inner, style: .continuous)
                    .strokeBorder(isCurrent ? Color.actionFill : .border, lineWidth: isCurrent ? 2 : 1)
            }
            Text("\(number)")
                .font(isCurrent ? .smallButtonText.weight(.semibold) : .meta)
                .foregroundStyle(isCurrent ? Color.onAction : .secondaryText)
                .monospacedDigit()
                .padding(.horizontal, Space.s)
                .padding(.vertical, 1)
                .background(isCurrent ? Color.actionFill : .clear, in: Capsule(style: .circular))
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Slide \(number)")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .task(id: request) {
            // Skip slides that fly past.
            try? await Task.sleep(for: .milliseconds(30))
            guard !Task.isCancelled else { return }
            let drawn = await slides.thumbnail(number, isDark: request.isDark)
            if !Task.isCancelled { image = drawn }
        }
        .onDisappear { image = nil }
    }
}
