import ScholarCore
import SwiftUI

/// Documents that were begun and not finished, the last one first.
struct ReadingShelf: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: Space.m) {
            Text("Continue reading").font(.screenTitle).accessibilityAddTraits(.isHeader).padding(.horizontal, Space.l)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: Space.l) {
                    ForEach(library.unfinished) { row in ShelfItem(row: row) }
                }
                .padding(.horizontal, Space.l)
                // Room for the shadows.
                .padding(.vertical, Space.xs)
            }
            .scrollIndicators(.never)
        }
        .padding(.top, Space.l)
        .padding(.bottom, Space.m)
        .frame(height: 236)
        .background(Color.panel)
    }
}

private struct ShelfItem: View {
    @Environment(LibraryModel.self) private var library
    let row: LibraryRow
    @State private var isHovering = false

    var body: some View {
        Button { library.open(row.id) } label: {
            HStack(alignment: .top, spacing: Space.m) {
                DocumentCover(document: row.document, width: 112)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(row.document.shortName).font(.documentTitle).lineLimit(4).foregroundStyle(isHovering ? AnyShapeStyle(Color.brand) : AnyShapeStyle(.primary))
                    if !row.projectName.isEmpty { Text(row.projectName).font(.meta).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 0)
                    ReadingProgress(row: row)
                }
                .multilineTextAlignment(.leading)
                .frame(width: 138, height: 146, alignment: .leading)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(row.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Continue \(row.document.shortName), \(row.progressLabel)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { library.open(row.id) }
    }
}

/// How far a document has been read. The bar only shows when its length is known.
struct ReadingProgress: View {
    let row: LibraryRow
    var isInline = false

    var body: some View {
        let layout = isInline ? AnyLayout(HStackLayout(spacing: Space.s)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        layout {
            if row.progress >= 0.001 {
                Capsule().fill(.primary.opacity(0.12))
                    .overlay(alignment: .leading) {
                        GeometryReader { Capsule().fill(Color.brand).frame(width: max(4, $0.size.width * row.progress)) }
                    }
                    .frame(width: isInline ? 44 : nil, height: 4)
                    .accessibilityHidden(true)
            }
            Text(row.progressLabel).font(.meta).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
    }
}
