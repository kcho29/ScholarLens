import ScholarCore
import SwiftUI

/// Index by the page a mark starts on. A passage spanning two pages has one destination.
struct ReadingMap {
    let count: Int
    let sections: [DocumentSection]
    let marks: [Int: [Annotation]]
    let markedPages: [Int]

    init(count: Int, sections: [DocumentSection], annotations: [Annotation]) {
        self.count = count
        self.sections = sections
        marks = Dictionary(grouping: annotations.filter { $0.page > 0 && $0.page <= count }, by: \.page)
        markedPages = marks.keys.sorted()
    }

    func section(at page: Int) -> String? {
        sections.heading(at: page).map { sections[$0].title }
    }

    /// The right edge belongs to the last page. Dragging past either end previews the nearest page.
    func page(at x: CGFloat, width: CGFloat) -> Int? {
        guard count > 0, width > 0, x.isFinite, width.isFinite else { return nil }
        let fraction = min(max(x / width, 0), 1)
        return min(Int(fraction * CGFloat(count)) + 1, count)
    }

    static func excerpt(_ mark: Annotation) -> String {
        let question = mark.messages.first { $0.role == .user && !$0.isHidden }?.content
        for source in [mark.note, mark.prompt ?? "", question ?? "", mark.text] {
            let text = source.prefix(160).split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if !text.isEmpty { return text.count > 72 ? String(text.prefix(71)) + "…" : text }
        }
        return mark.kind.title
    }
}

/// The same strip tells you where you are and previews where a jump will take you, without moving the paper.
struct ReadingMapBar: View {
    let reader: PDFReaderController
    let annotations: [Annotation]

    var body: some View {
        let session = reader.session
        let map = ReadingMap(count: reader.pageCount, sections: session.sections, annotations: annotations)
        VStack(spacing: 0) {
            Hairline()
            HStack(spacing: Space.m) {
                PageControls(reader: reader)
                PageTrack(map: map, current: session.currentPage, currentSection: session.currentSection, spread: reader.spread, jump: reader.jump)
                if let page = reader.returnPage {
                    ReturnToReading(reader: reader, page: page)
                } else if !map.markedPages.isEmpty {
                    MarkedPagesMenu(map: map, session: session)
                }
            }
            .buttonStyle(ToolButtonStyle())
            .padding(.horizontal, Space.m)
            .frame(height: ControlHeight.bar)
        }
        .background(Color.sheet)
    }
}

struct ReturnToReading: View {
    let reader: PDFReaderController
    let page: Int

    var body: some View {
        HStack(spacing: Space.xxs) {
            Button(action: reader.returnToReading) {
                Label(reader.session.currentPage == page ? "Back to spot" : "Back to p. \(page)", systemImage: "arrow.uturn.backward")
                    .labelStyle(.titleAndIcon)
                    .font(.smallButtonText)
            }
            .buttonStyle(PrimaryButtonStyle())
            .controlSize(.small)
            .accessibilityLabel("Return to page \(page)")
            .help("Return to your previous place on page \(page) (⌃⌘B)")
            Button("Keep reading here", systemImage: "xmark", action: reader.keepReadingHere)
                .buttonStyle(QuietIconStyle())
                .help("Keep reading here and forget the previous place")
        }
        .fixedSize()
    }
}

private struct MarkedPagesMenu: View {
    let map: ReadingMap
    let session: ReaderSession

    var body: some View {
        Menu {
            ForEach(map.markedPages, id: \.self) { page in
                Section("Page \(page)") {
                    ForEach(map.marks[page] ?? []) { mark in
                        Button { session.showAnnotation(mark) } label: {
                            Label(ReadingMap.excerpt(mark), systemImage: mark.kind.symbol)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: "highlighter")
                Text("^[\(map.markedPages.count) marked page](inflect: true)")
                Image(systemName: "chevron.down").font(.meta)
            }
            .font(.smallButtonText)
            .foregroundStyle(Color.secondaryText)
            .padding(.horizontal, Space.xs)
        }
        .fixedSize()
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .help("Go directly to a highlight, note or question")
    }
}

private struct PageTrack: View {
    let map: ReadingMap
    let current: Int
    let currentSection: Int?
    let spread: ClosedRange<Int>
    let jump: (Int) -> Void
    @State private var preview: Int?

    var body: some View {
        let page = preview ?? current
        let title = preview == nil ? currentSection.map { map.sections[$0].title } : map.section(at: page)
        GeometryReader { geometry in
            let width = geometry.size.width
            VStack(alignment: .leading, spacing: Space.xxs) {
                if title != nil || preview != nil {
                    HStack(spacing: Space.xs) {
                        if preview != nil {
                            Text("p. \(page)").monospacedDigit().foregroundStyle(Color.linkText)
                        }
                        if let title { Text(title).lineLimit(1) }
                    }
                    .font(.smallButtonText)
                    .foregroundStyle(Color.secondaryText)
                }
                ReadingTrack(map: map, spread: spread, preview: preview)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(.rect)
            .pointerStyle(.link)
            .onContinuousHover { phase in
                switch phase {
                case let .active(point): preview = map.page(at: point.x, width: width)
                case .ended: preview = nil
                }
            }
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                preview = map.page(at: drag.location.x, width: width)
            }.onEnded { drag in
                preview = nil
                if geometry.frame(in: .local).contains(drag.location), let target = map.page(at: drag.location.x, width: width) {
                    jump(target)
                }
            })
            .overlay(alignment: .bottomLeading) {
                if let preview, let marks = map.marks[preview], let first = marks.first {
                    VStack(alignment: .leading, spacing: Space.xs) {
                        HStack {
                            Label(first.kind.title, systemImage: first.kind.symbol)
                            Spacer()
                            Text("Page \(preview)")
                        }
                        .foregroundStyle(Color.secondaryText).font(.meta)
                        Text(ReadingMap.excerpt(first)).font(.bodyText).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(Space.m)
                    .frame(width: min(width, 280), alignment: .leading)
                    .raisedSurface()
                    .offset(x: min(max((CGFloat(preview) - 0.5) / CGFloat(map.count) * width - 140, 0), max(0, width - 280)), y: -ControlHeight.bar)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .frame(height: 36)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reading map")
        .accessibilityValue("Page \(current) of \(map.count). \(title ?? "")")
        .accessibilityHint("Adjust to move to another page.")
        .accessibilityAdjustableAction { direction in
            if direction == .increment { jump(min(map.count, current + 1)) }
            if direction == .decrement { jump(max(1, current - 1)) }
        }
    }

}

/// The reader and the library share this representation of the paper. Long books get a continuous line.
struct ReadingTrack: View {
    let map: ReadingMap
    let spread: ClosedRange<Int>
    var preview: Int?

    var body: some View {
        Canvas { context, size in
            guard map.count > 0, size.width > 0 else { return }
            let stride = size.width / CGFloat(map.count)
            let gap: CGFloat = stride >= 6 ? 2 : 0
            func segment(_ start: Int, _ end: Int, height: CGFloat, color: Color) {
                let x = CGFloat(start - 1) * stride
                let width = max(1, CGFloat(end - start + 1) * stride - gap)
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: Radius.inner / 2), with: .color(color))
            }
            if gap > 0 {
                for number in 1...map.count {
                    segment(number, number, height: 4, color: number < spread.lowerBound ? .progressFill : .progressTrack)
                }
            } else {
                segment(1, map.count, height: 4, color: .progressTrack)
                if spread.lowerBound > 1 { segment(1, spread.lowerBound - 1, height: 4, color: .progressFill) }
            }
            segment(spread.lowerBound, spread.upperBound, height: 7, color: .actionFill)
            for page in map.markedPages {
                guard let mark = map.marks[page]?.first else { continue }
                let rect = CGRect(x: (CGFloat(page) - 0.5) * stride - gap / 2 - 3, y: 0, width: 6, height: size.height)
                let pin = Path(roundedRect: rect, cornerRadius: Radius.inner / 2)
                context.fill(pin, with: .color(mark.markColor ?? .primaryText))
                context.stroke(pin, with: .color(Color.primaryText.opacity(0.35)), lineWidth: 0.5)
            }
            if let preview {
                let x = min(max(0, (CGFloat(preview) - 0.5) * stride - 1), size.width - 2)
                context.fill(Path(CGRect(x: x, y: 0, width: 2, height: size.height)), with: .color(.primaryText))
            }
        }
        .frame(height: 10)
    }
}
