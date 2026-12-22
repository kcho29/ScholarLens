import ScholarCore
import SwiftUI

struct ArticleView: View {
    let session: ReaderSession

    // Replacing the file of an open document makes a new session under the same document id.
    var body: some View { ArticleHost(session: session).id(ObjectIdentifier(session)) }
}

private struct ArticleHost: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession
    @State private var article: ArticleController?

    var body: some View {
        // Not a Group: that would run these for each branch, and closing one would undo opening the other.
        ZStack {
            if let article {
                ArticleContentView(article: article).id(ObjectIdentifier(article))
            } else {
                Color.clear
            }
        }
        .onAppear { if article == nil { article = ArticleController(session: session, model: model) } }
        .onDisappear {
            article?.close()
            article = nil
        }
    }
}

struct ArticleContentView: View {
    @Environment(AppModel.self) private var model
    let article: ArticleController

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SlidesWindowReader { [weak article] in article?.attach(to: $0) })
            .task { await article.open() }
            .onChange(of: article.find.isPresented) { _, isPresented in
                // Its Done button and Escape close the bar only.
                if !isPresented { article.closeFind() }
            }
            .windowToolbarFullScreenVisibility(.onHover)
    }

    @ViewBuilder private var content: some View {
        if case .failed(let error) = article.phase {
            ContentUnavailableView {
                Label(error.title, systemImage: error == .empty ? "doc" : "exclamationmark.triangle")
            } description: {
                Text(error.advice)
            } actions: {
                Button("Try again") { Task { await article.open() } }
                Button("Back to library") { model.closeReader() }
            }
        } else {
            let isReady = article.phase == .ready
            VStack(spacing: 0) {
                ArticleControls(article: article)
                    .padding(.horizontal, Space.m)
                    .frame(height: 36)
                    .background(.bar)
                    .disabled(!isReady)
                Divider()
                if article.find.isPresented {
                    FindBar(find: article.find, focusRequest: article.findFieldFocus)
                    Divider()
                }
                ArticleCanvasView(view: article.canvas)
                    // The page is white until it has something to show.
                    .opacity(isReady ? 1 : 0)
                    .overlay { if !isReady { ProgressView("Opening…").controlSize(.small) } }
            }
        }
    }
}
