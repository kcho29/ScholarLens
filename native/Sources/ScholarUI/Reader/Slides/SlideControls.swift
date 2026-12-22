import SwiftUI

/// One row, floating over the slide in full screen.
struct SlideControls: View {
    let slides: SlidesController

    var body: some View {
        HStack(spacing: 2) {
            SlideNumberControls(slides: slides)
            Spacer(minLength: 0)
            Button("Find", systemImage: "magnifyingglass") { slides.find.isPresented ? slides.find.close() : slides.showFind() }
                .help("Find in document (⌘F)")
            Button(slides.isFullScreen ? "Exit full screen" : "Full screen", systemImage: slides.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { slides.toggleFullScreen() }
                .help(slides.isFullScreen ? "Exit full screen (F or Esc)" : "Full screen (F)")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ToolButtonStyle())
    }
}

/// The same controls in the title bar of the window.
struct SlidesToolbar: ToolbarContent {
    let slides: SlidesController

    var body: some ToolbarContent {
        ToolbarItem(placement: .principal) { SlideNumberControls(slides: slides).labelStyle(.iconOnly).buttonStyle(ToolButtonStyle()) }
        ToolbarItemGroup(placement: .primaryAction) {
            Toggle("Find", systemImage: "magnifyingglass", isOn: Binding(get: { slides.find.isPresented }, set: { $0 ? slides.showFind() : slides.find.close() }))
                .help("Find in document (⌘F)")
            Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { slides.toggleFullScreen() }
                .help("Full screen (F)")
        }
        ToolbarGap()
    }
}

private struct SlideNumberControls: View {
    let slides: SlidesController

    var body: some View {
        HStack(spacing: 2) {
            Button("Previous slide", systemImage: "chevron.left") { slides.previousSlide() }
                .help("Previous slide (← or ⌥⌘←)")
                .disabled(!slides.canGoBack)
            Text(slides.slide == nil ? "No slides" : "Slide \(slides.number) of \(slides.slideCount)")
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 110)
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
        VStack(spacing: 2) {
            ZStack {
                Color(nsColor: .textBackgroundColor)
                if let image { Image(decorative: image, scale: 2).resizable() }
            }
            .frame(width: 80, height: 45)
            .border(isCurrent ? Color.brand : Color(nsColor: .separatorColor), width: isCurrent ? 2 : 1)
            Text("\(number)").font(.caption).foregroundStyle(isCurrent ? .primary : .secondary).monospacedDigit()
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
