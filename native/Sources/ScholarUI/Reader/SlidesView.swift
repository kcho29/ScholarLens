import ScholarCore
import SwiftUI

struct SlidesView: View {
    let session: ReaderSession

    // Replacing the file of an open document makes a new session under the same document id.
    var body: some View { SlidesHost(session: session).id(ObjectIdentifier(session)) }
}

private struct SlidesHost: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession
    @State private var slides: SlidesController?

    var body: some View {
        // Not a Group: that would run these for each branch, and closing one would undo opening the other.
        ZStack {
            if let slides {
                SlidesContent(slides: slides, session: session).id(ObjectIdentifier(slides))
            } else {
                Color.clear
            }
        }
        .onAppear { if slides == nil { slides = SlidesController(session: session, model: model) } }
        .onDisappear {
            slides?.close()
            slides = nil
        }
    }
}

struct SlidesContent: View {
    @Environment(AppModel.self) private var model
    let slides: SlidesController
    let session: ReaderSession
    @State private var isOverControls = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SlidesWindowReader { [weak slides] in slides?.attach(to: $0) })
            .task { await slides.open() }
            .onChange(of: session.navigation?.token, initial: true) {
                if let page = session.navigation?.page { slides.go(to: page, showing: session.passage) }
            }
            .windowToolbarFullScreenVisibility(.onHover)
    }

    @ViewBuilder private var content: some View {
        switch slides.phase {
        case .loading:
            ProgressView("Opening…").controlSize(.small)
        case let .failed(failure):
            ContentUnavailableView {
                Label(failure.title, systemImage: "exclamationmark.triangle")
            } description: {
                Text(failure.advice)
            } actions: {
                Button("Try again") { Task { await slides.open() } }
                Button("Back to library") { model.closeReader() }
            }
        case .ready:
            VStack(spacing: 0) {
                if !slides.isFullScreen {
                    SlideControls(slides: slides)
                        .padding(.horizontal, Space.m)
                        .frame(height: 36)
                        .background(.bar)
                    Divider()
                }
                if slides.find.isPresented {
                    FindBar(find: slides.find, focusRequest: slides.findFieldFocus)
                    Divider()
                }
                SlideStage(slides: slides)
                    .overlay(alignment: .bottom) { if slides.isFullScreen { floatingControls } }
                if !slides.isFullScreen, slides.slideCount > 0 {
                    Divider()
                    SlideStrip(slides: slides)
                }
            }
            .onContinuousHover { _ in slides.idle.pointerMoved() }
        }
    }

    private var floatingControls: some View {
        SlideControls(slides: slides)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: 360)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .padding(Space.l)
            .onHover { isOverControls = $0 }
            .onChange(of: isOverControls) { _, isHeld in slides.idle.isHeld = isHeld }
            .onDisappear { slides.idle.isHeld = false }
            .opacity(slides.idle.isVisible ? 1 : 0)
            .allowsHitTesting(slides.idle.isVisible)
            .animation(.easeInOut(duration: 0.3), value: slides.idle.isVisible)
    }
}
