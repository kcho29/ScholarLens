import ScholarCore
import SwiftUI

/// Documents that were begun and not finished, the last one first.
struct ReadingShelf: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            Text("Continue reading").font(.paneTitle).accessibilityAddTraits(.isHeader).padding(.horizontal, Space.l)
            ScrollView(.horizontal) {
                LazyHStack(spacing: Space.m) {
                    ForEach(library.unfinished) { row in ShelfItem(row: row) }
                }
                .padding(.horizontal, Space.l)
            }
            .scrollIndicators(.never)
            .frame(height: ShelfItem.height)
        }
        .padding(.top, Space.m)
        .padding(.bottom, Space.l)
        .background(Color.sheet)
    }
}

private struct ShelfItem: View {
    static let height: CGFloat = 78 + 2 * Space.m
    @Environment(LibraryModel.self) private var library
    let row: LibraryRow

    var body: some View {
        Button { library.open(row.id) } label: {
            HStack(spacing: Space.m) {
                DocumentCover(document: row.document, width: 60)
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(row.document.shortName).font(.documentTitle).lineLimit(2)
                    if !row.projectName.isEmpty { Text(row.projectName).font(.meta).foregroundStyle(.secondary).lineLimit(1) }
                    Spacer(minLength: 0)
                    ReadingProgress(row: row)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            .padding(Space.m)
            .frame(width: 256, height: Self.height)
        }
        .buttonStyle(CardStyle())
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
        let layout = isInline ? AnyLayout(HStackLayout(spacing: Space.s)) : AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
        layout {
            if row.progress >= 0.001 { ProgressBar(value: row.progress).frame(minWidth: 16, maxWidth: isInline ? 48 : nil) }
            Text(row.progressLabel).font(.meta).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                // In a narrow column the bar gives way, not the words.
                .layoutPriority(1)
        }
    }
}
