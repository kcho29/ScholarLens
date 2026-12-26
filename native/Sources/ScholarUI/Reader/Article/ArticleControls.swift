import SwiftUI

/// The bar above an article in full screen, where it stays, as in the web app.
struct ArticleControls: View {
    let article: ArticleController

    var body: some View {
        HStack(spacing: Space.m) {
            ArticleSource(article: article)
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                ArticleContents(article: article)
                HStack(spacing: 0) { ArticleTextButtons(article: article) }
                BarDivider()
                AnnotationExportButton(session: article.session)
                Button { article.find.isPresented ? article.closeFind() : article.showFind() } label: { ToolLabel("Find", "magnifyingglass") }
                    .help("Find in document (⌘F)")
                Button(article.isFullScreen ? "Exit full screen" : "Full screen", systemImage: article.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { article.toggleFullScreen() }
                    .help(article.isFullScreen ? "Exit full screen (F or Esc)" : "Full screen (F)")
            }
            .fixedSize()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ToolButtonStyle())
        .menuStyle(.button)
        .menuIndicator(.hidden)
    }
}

private struct ArticleSource: View {
    let article: ArticleController

    var body: some View {
        if let url = article.originalURL {
            HStack(spacing: Space.xs) {
                Image(systemName: "globe")
                    .font(.meta)
                    .foregroundStyle(Color.secondaryText)
                    .accessibilityHidden(true)
                Text(article.siteName ?? "")
                    .font(.smallButtonText)
                    .foregroundStyle(Color.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Button("Open original article", systemImage: "arrow.up.right.square") { article.openLink(url) }
                    .help("Open original article")
            }
            .frame(maxWidth: 300, alignment: .leading)
        }
    }
}

private struct ArticleTextButtons: View {
    let article: ArticleController

    var body: some View {
            Button("Smaller text", systemImage: "textformat.size.smaller") { article.reduceText() }
                .help("Smaller text (⌘−)")
                .disabled(article.textSize <= ArticleTextSize.range.lowerBound)
            Button(ArticleTextSize.label(article.textSize)) { article.setTextSize(1) }
                .labelStyle(.titleOnly)
                .monospacedDigit()
                .frame(minWidth: 40)
                .help("Reset text size (⌘0)")
                .accessibilityLabel("Text size \(ArticleTextSize.label(article.textSize)), reset")
            Button("Larger text", systemImage: "textformat.size.larger") { article.enlargeText() }
                .help("Larger text (⌘+)")
                .disabled(article.textSize >= ArticleTextSize.range.upperBound)
    }
}

private struct ArticleContents: View {
    let article: ArticleController

    var body: some View {
        if article.headings.count > 1 { menu }
    }

    private var menu: some View {
        Menu {
            let top = article.headings.map(\.level).min() ?? 1
            ForEach(Array(article.headings.enumerated()), id: \.offset) { _, heading in
                Button(String(repeating: "    ", count: heading.level - top) + (heading.title.count > 80 ? heading.title.prefix(79) + "…" : heading.title)) { article.go(to: heading) }
            }
        } label: {
            Label("Contents", systemImage: "list.bullet")
        }
        .fixedSize()
        .help("Go to a heading")
    }
}
