import ScholarCore
import SwiftUI

/// The current slide with its notes, scrolling when the window is too small for both.
struct SlideStage: View {
    let slides: SlidesController

    var body: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: Space.l) {
                    let width = cardWidth(in: area.size)
                    if let slide = slides.slide, let layout = slides.layout(width: width) {
                        let highlights = slides.highlights
                        SlideCard(slide: slide, count: slides.slideCount, showsNumber: slides.isFullScreen, layout: layout, pictures: slides.pictures[slide.number] ?? [:], highlights: highlights.text)
                        // In full screen notes stay out of the way, unless find has stopped at one.
                        if !slide.notes.isEmpty, !slides.isFullScreen || highlights.notes.current != nil {
                            SlideNotes(notes: slide.notes, highlights: highlights.notes).frame(width: width)
                        }
                    } else {
                        Text("No slide content")
                            .foregroundStyle(.secondary)
                            .frame(width: width, height: width * 9 / 16)
                            .slidePaper()
                    }
                }
                .padding(Space.l)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            // Each slide starts at its top.
            .id(slides.number)
        }
        .background(Color.desk)
    }

    /// As wide as the web app's card, but never so wide that a slide is taller than the window.
    private func cardWidth(in area: CGSize) -> CGFloat {
        let widest = slides.isFullScreen ? SlideLayout.fullScreenWidth : SlideLayout.standardWidth
        let room = max(200, area.width - Space.l * 2)
        let byHeight = (area.height - Space.l * 2) * 16 / 9
        return min(widest, room, max(byHeight, 480)).rounded(.down)
    }
}

private struct SlideCard: View {
    let slide: Presentation.Slide
    let count: Int
    /// The bar above says it otherwise.
    let showsNumber: Bool
    let layout: SlideLayout
    let pictures: [Int: SlidePicture]
    let highlights: SlidesController.Highlights

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(Array(layout.pictures.enumerated()), id: \.offset) { index, frame in
                picture(index)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
            if layout.text.height > 0 {
                SlideTextView(text: SlideText.body(of: slide, fontSize: layout.fontSize), highlights: highlights, label: "Slide \(slide.number) text")
                    .frame(width: layout.text.width, height: layout.text.height)
                    .offset(x: layout.text.minX, y: layout.text.minY)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height)
        .overlay(alignment: .bottomTrailing) {
            if showsNumber {
                Text("\(slide.number) / \(count)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 14)
                    .padding(.bottom, 10)
                    .accessibilityHidden(true)
            }
        }
        .slidePaper()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Slide \(slide.number) of \(count)")
    }

    @ViewBuilder private func picture(_ index: Int) -> some View {
        let label = "Slide \(slide.number), picture \(index + 1) of \(slide.images.count)"
        switch pictures[index] {
        case .image(let image):
            Image(image, scale: 1, label: Text(label)).resizable()
        case .unavailable:
            VStack(spacing: Space.xs) {
                Image(systemName: "photo").font(.title2)
                Text("This picture can’t be shown").font(.callout).multilineTextAlignment(.center)
            }
            .foregroundStyle(Color.secondaryText)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.quietFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
            .help(slide.images[index].name)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(label), can’t be shown")
        case nil:
            Color.clear
        }
    }
}

private struct SlideNotes: View {
    let notes: String
    let highlights: SlidesController.Highlights

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.container, style: .continuous)
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.xs) {
                Image(systemName: "text.alignleft")
                    .font(.meta)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
                Text("Speaker notes")
                    .font(.paneTitle)
                    .accessibilityAddTraits(.isHeader)
            }
            SlideTextView(text: SlideText.notes(notes), highlights: highlights, label: "Speaker notes")
        }
        .padding(Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.panel, in: shape)
        .overlay { shape.strokeBorder(Color.border).allowsHitTesting(false) }
    }
}

private extension View {
    func slidePaper() -> some View {
        let shape = RoundedRectangle(cornerRadius: Radius.container, style: .continuous)
        return clipShape(shape)
            .background(Color.sheet, in: shape)
            .overlay { shape.strokeBorder(Color.border).allowsHitTesting(false) }
            .elevation(.low)
    }
}
