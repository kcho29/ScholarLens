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

/// Beside the name of the document, with less as there is less room.
struct ArticleHeaderControls: View {
    let article: ArticleController

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(showsWords: true)
            row(showsWords: false)
            menu
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ToolButtonStyle())
        .menuStyle(.button)
        .menuIndicator(.hidden)
    }

    private func row(showsWords: Bool) -> some View {
        HStack(spacing: 2) {
            ArticleSource(article: article, showsName: showsWords)
            ArticleContents(article: article)
            HStack(spacing: 0) { ArticleTextButtons(article: article) }
            BarDivider()
            AnnotationExportButton(session: article.session)
            Button { article.find.isPresented ? article.closeFind() : article.showFind() } label: { ToolLabel("Find", "magnifyingglass", showsWords) }
                .help("Find in document (⌘F)")
            Button("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") { article.toggleFullScreen() }
                .help("Full screen (F)")
        }
        .fixedSize()
    }

    private var menu: some View {
        Menu {
            Button("Find in document") { article.showFind() }
            if article.headings.count > 1 { Menu("Contents") { HeadingButtons(article: article) } }
            Divider()
            Button("Smaller text") { article.reduceText() }.disabled(article.textSize <= ArticleTextSize.range.lowerBound)
            Button("Larger text") { article.enlargeText() }.disabled(article.textSize >= ArticleTextSize.range.upperBound)
            Button("Reset text size") { article.setTextSize(1) }
            Divider()
            if let url = article.originalURL { Button("Open original article") { article.openLink(url) } }
            Button("Export annotations…") { article.session.exportRequests += 1 }
            Button("Full screen") { article.toggleFullScreen() }
        } label: { Label("More", systemImage: "ellipsis") }
            .fixedSize()
            .help("Find, contents, text size, export and full screen")
            // It carries out the export, also for the menu bar.
            .background { AnnotationExportButton(session: article.session).hidden().accessibilityHidden(true) }
    }
}

private struct ArticleSource: View {
    let article: ArticleController
    var showsName = true

    var body: some View {
        if let url = article.originalURL {
            HStack(spacing: Space.xs) {
                if showsName {
                    Image(systemName: "globe")
                        .font(.meta)
                        .foregroundStyle(Color.secondaryText)
                        .accessibilityHidden(true)
                    Text(article.siteName ?? "")
                        .font(.smallButtonText)
                        .foregroundStyle(Color.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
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
            HeadingButtons(article: article)
        } label: {
            Label("Contents", systemImage: "list.bullet")
        }
        .fixedSize()
        .help("Go to a heading")
    }
}

private struct HeadingButtons: View {
    let article: ArticleController

    var body: some View {
        let top = article.headings.map(\.level).min() ?? 1
        ForEach(Array(article.headings.enumerated()), id: \.offset) { _, heading in
            Button(String(repeating: "    ", count: heading.level - top) + (heading.title.count > 80 ? heading.title.prefix(79) + "…" : heading.title)) { article.go(to: heading) }
        }
    }
}
