import ScholarCore
import SwiftUI

/// Contents and page thumbnails, beside the page.
struct NavigatorView: View {
    @Bindable var reader: PDFReaderController
    let session: ReaderSession

    var body: some View {
        VStack(spacing: 0) {
            Picker("Navigator", selection: Binding(get: { reader.navigator ?? .contents }, set: { reader.navigator = $0 })) {
                Text("Contents").tag(NavigatorTab.contents)
                Text("Pages").tag(NavigatorTab.pages)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(Space.s)
            Divider()
            switch reader.navigator {
            case .pages: PageList(reader: reader, session: session)
            default: ContentsList(reader: reader, session: session)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct ContentsList: View {
    let reader: PDFReaderController
    let session: ReaderSession

    var body: some View {
        // The extractor guesses sections from headings when the PDF has no outline.
        let isGuess = reader.outline?.isEmpty == true
        let entries = isGuess ? session.sections.enumerated().map {
            OutlineEntry(id: $0.offset, title: $0.element.title, level: $0.element.level, page: $0.element.startPage)
        } : reader.outline ?? []

        if reader.outline == nil || (isGuess && entries.isEmpty && session.loading == .loading) {
            ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if entries.isEmpty {
            ContentUnavailableView("No table of contents", systemImage: "list.bullet", description: Text("This document may not have structured headings."))
        } else {
            let current = entries.last { ($0.page ?? .max) <= reader.spread.upperBound }?.id
            ScrollViewReader { proxy in
                List {
                    Section {
                        ForEach(entries) { row($0, isCurrent: $0.id == current) }
                    } footer: {
                        if isGuess { Text("Sections found from headings. They may be approximate.").font(.caption).foregroundStyle(.secondary) }
                    }
                }
                .listStyle(.sidebar)
                .onAppear { if let current { proxy.scrollTo(current, anchor: .center) } }
            }
        }
    }

    private func row(_ entry: OutlineEntry, isCurrent: Bool) -> some View {
        Button { reader.go(to: entry) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Space.s) {
                Text(entry.title)
                    .fontWeight(isCurrent ? .semibold : .regular)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let page = entry.page { Text("\(page)").foregroundStyle(.secondary).monospacedDigit() }
            }
            .padding(.leading, CGFloat(min(entry.level, 6)) * Space.m)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(entry.page == nil)
        .help(entry.title)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

private struct PageList: View {
    let reader: PDFReaderController
    let session: ReaderSession

    var body: some View {
        ScrollViewReader { proxy in
            List(1...max(1, reader.pageCount), id: \.self) { page in
                Button { reader.go(to: page) } label: {
                    Thumbnail(reader: reader, page: page, isShown: reader.spread.contains(page))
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

/// Rendered when it scrolls into view and released when it leaves.
private struct Thumbnail: View {
    let reader: PDFReaderController
    let page: Int
    let isShown: Bool
    @State private var image: CGImage?

    var body: some View {
        VStack(spacing: Space.xs) {
            Group {
                if let image { Image(decorative: image, scale: 2) } else { Color(nsColor: .textBackgroundColor).frame(width: 93, height: 120) }
            }
            .border(isShown ? Color.accentColor : Color(nsColor: .separatorColor), width: isShown ? 2 : 1)
            Text("\(page)").font(.caption).foregroundStyle(isShown ? .primary : .secondary).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
        .frame(height: 140)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page)")
        .accessibilityAddTraits(isShown ? .isSelected : [])
        .task(id: page) {
            image = nil
            // Skip pages that fly past.
            try? await Task.sleep(for: .milliseconds(30))
            if !Task.isCancelled { image = await reader.worker?.image(ofPage: page, side: 240) }
        }
        .onDisappear { image = nil }
    }
}
