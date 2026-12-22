import ScholarCore
import SwiftUI

struct PDFReaderView: View {
    let session: ReaderSession

    // Replacing the file of an open document makes a new session under the same document id.
    var body: some View { PDFReaderHost(session: session).id(ObjectIdentifier(session)) }
}

private struct PDFReaderHost: View {
    @Environment(AppModel.self) private var model
    let session: ReaderSession
    @State private var reader: PDFReaderController?

    var body: some View {
        // Not a Group: that would run these for each branch, and closing one would undo opening the other.
        ZStack {
            if let reader {
                // SwiftUI can take the view down and put it back at once. The new reader has to be opened too.
                PDFReaderContent(reader: reader, session: session).id(ObjectIdentifier(reader))
            } else {
                Color.clear
            }
        }
        .onAppear { if reader == nil { reader = PDFReaderController(session: session, model: model) } }
        .onDisappear {
            reader?.close()
            reader = nil
        }
    }
}

struct PDFReaderContent: View {
    @Environment(AppModel.self) private var model
    let reader: PDFReaderController
    let session: ReaderSession
    @State private var showsCrop = false
    @State private var isOverControls = false
    @State private var showsTools = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SlidesWindowReader { [weak reader] in reader?.attach(to: $0) })
            .task { await reader.open() }
            .onChange(of: session.navigation?.token, initial: true) {
                if let page = session.navigation?.page { reader.go(to: page, showing: session.passage) }
            }
            .windowToolbarFullScreenVisibility(.onHover)
    }

    @ViewBuilder private var content: some View {
        switch reader.phase {
        case .loading:
            ProgressView("Opening…").controlSize(.small)
        case let .locked(wrongPassword):
            PasswordView(name: model.documents.first { $0.id == session.document.id }?.name ?? session.document.name, wrongPassword: wrongPassword, unlock: reader.unlock)
        case let .failed(error):
            EmptyPane(error.title, symbol: "exclamationmark.triangle", detail: error.advice) {
                HStack {
                    Button("Try again") { Task { await reader.open() } }.buttonStyle(PrimaryButtonStyle())
                    Button("Back to library") { model.closeReader() }.buttonStyle(SecondaryButtonStyle())
                }
            }
        case .ready:
            VStack(spacing: 0) {
                if reader.find.isPresented {
                    FindBar(find: reader.find, focusRequest: reader.findFieldFocus)
                    Hairline()
                }
                PDFCanvas(view: reader.pdfView)
                    .overlay(alignment: .bottom) { if reader.isFullScreen { floatingControls } }
            }
            .toolbar { if showsTools, !reader.isFullScreen { ReaderToolbar(reader: reader, showsCrop: $showsCrop) } }
            .onContinuousHover { _ in reader.idle.pointerMoved() }
            .task {
                // Making a toolbar takes longer than drawing a page, so the page goes first.
                try? await Task.sleep(for: .milliseconds(20))
                showsTools = true
            }
        }
    }

    private var floatingControls: some View {
        ReaderControls(reader: reader, showsCrop: $showsCrop)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: 680)
            .background(.regularMaterial, in: .rect(cornerRadius: 10))
            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.separator) }
            .padding(Space.l)
            .onHover { isOverControls = $0 }
            .onChange(of: isOverControls || showsCrop) { _, isHeld in reader.idle.isHeld = isHeld }
            .onDisappear { reader.idle.isHeld = false }
            .opacity(reader.idle.isVisible ? 1 : 0)
            .allowsHitTesting(reader.idle.isVisible)
            .animation(.easeInOut(duration: 0.3), value: reader.idle.isVisible)
    }
}

private struct PasswordView: View {
    let name: String
    let wrongPassword: Bool
    let unlock: (String) -> Void
    @State private var password = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: Space.m) {
            Image(systemName: "lock")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text("“\(name)” is protected").font(.screenTitle)
            Text("Enter its password to read it. The password is not saved.").foregroundStyle(.secondary)
            HStack {
                SecureField("Password", text: $password)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Password")
                    .frame(width: 220)
                    .focused($isFocused)
                    .onSubmit(submit)
                Button("Unlock", action: submit).buttonStyle(PrimaryButtonStyle()).keyboardShortcut(.defaultAction).disabled(password.isEmpty)
            }
            if wrongPassword { Text("That password didn’t work. Try again.").foregroundStyle(ErrorText()) }
        }
        .multilineTextAlignment(.center)
        .padding(Space.l)
        .onAppear { isFocused = true }
    }

    private func submit() {
        guard !password.isEmpty else { return }
        let entered = password
        password = ""
        unlock(entered)
    }
}
