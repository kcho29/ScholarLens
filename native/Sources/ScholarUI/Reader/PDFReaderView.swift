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
    @State private var showsView = false
    @State private var isOverControls = false
    @State private var showsTools = false

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SlidesWindowReader { [weak reader] in reader?.attach(to: $0) })
            .task { await reader.open() }
            .onChange(of: session.navigation?.token, initial: true) {
                if let page = session.navigation?.page { reader.go(to: page, showing: session.passage, section: session.navigationSection) }
            }
            .onChange(of: session.sections) { reader.updateHeading() }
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
                if let progress = reader.processing {
                    processingBanner(progress)
                    Hairline()
                } else if let error = reader.processingError {
                    errorBanner(error)
                    Hairline()
                } else if reader.needsOCR {
                    ocrBanner
                    Hairline()
                }
                PDFCanvas(view: reader.pdfView)
                    .overlay(alignment: .bottom) { if reader.isFullScreen { floatingControls } }
                if !reader.isFullScreen, reader.pageCount > 1 {
                    ReadingMapBar(reader: reader, annotations: model.annotations(for: session.document.id))
                }
            }
            .headerTools(of: reader, isShown: showsTools && !reader.isFullScreen) { ReaderControls(reader: reader, showsView: $showsView, isCompact: true) }
            .onContinuousHover { _ in reader.idle.pointerMoved() }
            .task {
                // Making a toolbar takes longer than drawing a page, so the page goes first.
                try? await Task.sleep(for: .milliseconds(20))
                showsTools = true
            }
        }
    }

    private var ocrBanner: some View {
        HStack(spacing: Space.m) {
            Image(systemName: "doc.text.viewfinder")
                .foregroundStyle(Color.secondaryText)
                .accessibilityHidden(true)
            Text("This PDF is a scan. Recognize its text to select, search and ask about it.")
                .font(.bodyText)
                .foregroundStyle(Color.primaryText)
                .lineLimit(2)
            Spacer(minLength: Space.s)
            Button("Recognize text") { reader.runOCR() }
                .buttonStyle(PrimaryButtonStyle())
                .controlSize(.small)
                .fixedSize()
            Button { reader.dismissedOCRBanner = true } label: { Label("Dismiss", systemImage: "xmark") }
                .buttonStyle(QuietIconStyle())
                .help("Dismiss")
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Color.panel)
    }

    private func processingBanner(_ progress: PDFReaderController.ProcessingProgress) -> some View {
        HStack(spacing: Space.m) {
            ProgressBar(value: Double(progress.done) / Double(max(progress.total, 1)))
                .frame(width: 120)
                .accessibilityRepresentation {
                    ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                        .accessibilityLabel(progress.title)
                }
            Text(progress.label)
                .font(.meta)
                .monospacedDigit()
                .foregroundStyle(Color.primaryText)
                .lineLimit(1)
            Spacer(minLength: Space.s)
            Button("Cancel") { reader.cancelProcessing() }
                .buttonStyle(SecondaryButtonStyle())
                .controlSize(.small)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Color.panel)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: Space.m) {
            InlineError(message: message)
            Spacer(minLength: Space.s)
            Button { reader.dismissProcessingError() } label: { Label("Dismiss error", systemImage: "xmark") }
                .buttonStyle(QuietIconStyle())
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, Space.s)
        .background(Color.panel)
    }

    private var floatingControls: some View {
        ReaderControls(reader: reader, showsView: $showsView)
            .padding(.horizontal, Space.m)
            .padding(.vertical, Space.s)
            .frame(maxWidth: 680)
            .raisedSurface()
            .padding(Space.l)
            .onHover { isOverControls = $0 }
            .onChange(of: isOverControls || showsView) { _, isHeld in reader.idle.isHeld = isHeld }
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
                    .plainField()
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
