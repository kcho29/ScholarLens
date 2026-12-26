import SwiftUI

/// Page navigation lives with the reading map. In full screen it moves into the floating controls.
struct ReaderControls: View {
    @Bindable var reader: PDFReaderController
    @Binding var showsView: Bool
    /// Beside the document's name, which needs the room.
    var isCompact = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !isCompact { row(showsWords: true, showsSpacer: true) }
            row(showsWords: true, showsSpacer: false)
            row(showsWords: false, showsSpacer: false)
            overflow(showsCount: true)
            overflow(showsCount: false)
            ScrollView(.horizontal) { overflow(showsCount: false) }.scrollIndicators(.never)
        }
        .buttonStyle(ToolButtonStyle())
        .menuStyle(.button)
        .menuIndicator(.hidden)
    }

    private func row(showsWords: Bool, showsSpacer: Bool) -> some View {
        HStack(spacing: Space.xxs) {
            if !isCompact {
                PageControls(reader: reader)
                if let page = reader.returnPage { ReturnToReading(reader: reader, page: page) }
                if showsSpacer { Spacer(minLength: 0) } else { BarDivider() }
            }
            viewButton(showsWords: showsWords)
            if let annotations = reader.annotations {
                @Bindable var annotations = annotations
                Toggle(isOn: $annotations.isPlacingNote) { ToolLabel("Note", "square.and.pencil", showsWords) }
                    .toggleStyle(ToolToggleStyle())
                    .accessibilityLabel("Add note")
                    .help("Click the page to place a note (⌃⌘M adds one in the middle)")
            }
            Button { toggleFind() } label: { ToolLabel("Find", "magnifyingglass", showsWords) }
                .buttonStyle(ToolButtonStyle(isOn: reader.find.isPresented))
                .help("Find in document (⌘F)")
            if reader.isFullScreen {
                Button { reader.toggleFullScreen() } label: { ToolLabel("Exit", "arrow.down.right.and.arrow.up.left", showsWords) }
                    .help("Exit full screen (F or Esc)")
            }
            more { EmptyView() }
        }
    }

    /// In a narrow window everything but the page number moves into a menu.
    private func overflow(showsCount: Bool) -> some View {
        HStack(spacing: Space.xxs) {
            if !isCompact { PageControls(reader: reader, showsCount: showsCount) }
            more {
                Button("View…") { showsView = true }
                Button("Find in document") { reader.showFind() }
                if let annotations = reader.annotations { Button("Add note") { annotations.isPlacingNote = true } }
                Divider()
            }
            .popover(isPresented: $showsView) { ViewPanel(reader: reader) }
        }
    }

    private func viewButton(showsWords: Bool) -> some View {
        Button { showsView.toggle() } label: {
            HStack(spacing: Space.xs) {
                if showsWords { Text("View").font(.buttonText) }
                Text(reader.scale, format: .percent.precision(.fractionLength(0))).font(.buttonText).monospacedDigit()
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.secondaryText)
            }
            .padding(.horizontal, Space.s)
        }
        .buttonStyle(ToolButtonStyle(isOn: showsView))
        .help("One or two pages, the distance between them, margins and zoom")
        .popover(isPresented: $showsView, arrowEdge: .bottom) { ViewPanel(reader: reader) }
    }

    private func more<First: View>(@ViewBuilder _ first: () -> First) -> some View {
        Menu {
            first()
            Button("Recognize text in scans", systemImage: "doc.text.viewfinder") { reader.runOCR() }
                .disabled(reader.processing != nil)
            Button("Export dark copy…", systemImage: "moon.stars") { reader.exportDarkPDF() }
                .disabled(reader.processing != nil)
            Divider()
            if reader.annotations != nil { Button("Export annotations…") { reader.session.exportRequests += 1 } }
            Button(reader.isFullScreen ? "Exit full screen" : "Full screen") { reader.toggleFullScreen() }
        } label: { Label("More", systemImage: "ellipsis").labelStyle(.iconOnly) }
            .fixedSize()
            .help("OCR, dark-mode export, annotations and full screen")
            // It carries out the export, also for the menu bar.
            .background { if reader.annotations != nil { AnnotationExportButton(session: reader.session).hidden().accessibilityHidden(true) } }
    }

    private func toggleFind() { reader.find.isPresented ? reader.find.close() : reader.showFind() }
}

/// What a tool is called, with its symbol. Only the symbol where there is no room.
struct ToolLabel: View {
    let title: String
    let symbol: String
    let showsWords: Bool
    init(_ title: String, _ symbol: String, _ showsWords: Bool = true) { self.title = title; self.symbol = symbol; self.showsWords = showsWords }

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).accessibilityHidden(showsWords)
            if showsWords { Text(title).font(.buttonText).lineLimit(1).fixedSize() }
        }
        .padding(.horizontal, showsWords ? Space.s : 0)
        .accessibilityLabel(title)
    }
}

/// Everything about how the pages lie: how many, how far apart, how much margin, and how large.
struct ViewPanel: View {
    let reader: PDFReaderController

    var body: some View {
        VStack(alignment: .leading, spacing: Space.l) {
            HStack(spacing: Space.s) {
                ForEach(PageLayout.allCases, id: \.self) { layout in
                    let isOn = reader.layout == layout
                    Button { reader.setLayout(layout) } label: {
                        VStack(spacing: 6) {
                            LayoutDrawing(layout: layout)
                            Text(layout.shortTitle).font(.smallButtonText).lineLimit(1)
                        }
                        .foregroundStyle(isOn ? Color.linkText : .primaryText)
                        .frame(maxWidth: .infinity).frame(height: 68)
                        .background(isOn ? Color.selectionTint : .quietFill, in: .rect(cornerRadius: Radius.control, style: .continuous))
                        .overlay { if isOn { RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Color.focusRing, lineWidth: 1.5) } }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(layout.title)
                    .accessibilityLabel(layout.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            if reader.layout != .single {
                setting("Distance between pages", PageDistance.label(reader.distance), isChanged: reader.distance != 0) { reader.setDistance(0) } slider: {
                    ValueSlider(label: "Distance between pages", value: Binding(get: { reader.distance }, set: { reader.setDistance($0) }), range: PageDistance.range, origin: 0)
                    HStack {
                        Text("Overlap")
                        Spacer()
                        Text("Apart")
                    }
                    .font(.meta).foregroundStyle(Color.secondaryText)
                }
            }
            setting("Hide outer margins", reader.crop == 0 ? "None" : "\(Int(reader.crop))%", isChanged: reader.crop != 0) { reader.setCrop(0) } slider: {
                ValueSlider(label: "Hide outer margins", value: Binding(get: { reader.crop }, set: { reader.setCrop($0) }), range: 0...15, origin: 0)
            }
            VStack(alignment: .leading, spacing: Space.xs) {
                Text("Paper").font(.documentTitle)
                PaneTabs(
                    label: "Paper appearance",
                    items: PaperAppearance.allCases.map { .init($0.label, $0) },
                    selection: Binding(get: { reader.paperAppearance }, set: { reader.setPaperAppearance($0) })
                )
            }
            Hairline()
            HStack(spacing: Space.xs) {
                Button { reader.zoomOut() } label: { Label("Zoom out", systemImage: "minus").labelStyle(.iconOnly) }.help("Zoom out (⌘−)").disabled(reader.scale <= PageZoom.smallestStep)
                Text(reader.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 44)
                Button { reader.zoomIn() } label: { Label("Zoom in", systemImage: "plus").labelStyle(.iconOnly) }.help("Zoom in (⌘+)").disabled(reader.scale >= PageZoom.range.upperBound)
                Spacer(minLength: 0)
                Group {
                    Button("Fit width") { reader.setZoom(.fitWidth) }.help("Fit width (⌘9)")
                    Button("Fit page") { reader.setZoom(.fitPage) }.help("Fit page (⌥⌘9)")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
            .buttonStyle(ToolButtonStyle())
        }
        .padding(Space.l)
        .frame(width: 320)
        .background(Color.raised)
        .readableText()
    }

    private func setting(_ title: String, _ value: String, isChanged: Bool, reset: @escaping () -> Void, @ViewBuilder slider: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            HStack(spacing: Space.s) {
                Text(title).font(.documentTitle)
                Spacer(minLength: 0)
                if isChanged { Button("Reset", action: reset).linkStyle().font(.meta) }
                Text(value).font(.meta).monospacedDigit().foregroundStyle(Color.secondaryText)
            }
            slider()
        }
    }
}

/// A little picture of the pages.
private struct LayoutDrawing: View {
    let layout: PageLayout

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            switch layout {
            case .single: page
            case .paired: page; page
            case .book: page.padding(.trailing, 5); page; page
            }
        }
        .frame(height: 28)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 3) { ForEach(0..<4, id: \.self) { Capsule().frame(width: $0 == 3 ? 7 : 11, height: 1.5) } }
            .opacity(0.6)
            .frame(width: 19, height: 26)
            .overlay { RoundedRectangle(cornerRadius: Radius.inner).strokeBorder(lineWidth: 1.5) }
    }
}

// Each control watches the reader by itself, so that turning a page does not lay out the whole toolbar.

struct PageControls: View {
    let reader: PDFReaderController
    /// The total and the arrows. The keys turn pages without them.
    var showsCount = true

    var body: some View {
        HStack(spacing: 2) {
            if showsCount {
                Button("Previous page", systemImage: "chevron.left") { reader.previousPage() }.labelStyle(.iconOnly)
                    .help("Previous page (← or ⌥⌘←)")
                    .disabled(!reader.canGoBack)
            }
            PageField(reader: reader, showsCount: showsCount)
            if showsCount {
                Button("Next page", systemImage: "chevron.right") { reader.nextPage() }.labelStyle(.iconOnly)
                    .help("Next page (→ or ⌥⌘→)")
                    .disabled(!reader.canGoForward)
            }
        }
    }
}

extension PageLayout {
    var title: String {
        switch self {
        case .single: "Single page"
        case .paired: "Two pages"
        case .book: "Two pages, cover alone"
        }
    }

    var shortTitle: String {
        switch self {
        case .single: "One page"
        case .paired: "Two pages"
        case .book: "Book"
        }
    }
}

private struct PageField: View {
    let reader: PDFReaderController
    let showsCount: Bool
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var shown: String {
        let spread = reader.spread
        return spread.count > 1 ? "\(spread.lowerBound)–\(spread.upperBound)" : "\(spread.lowerBound)"
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            TextField("Page", text: $text)
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .accessibilityLabel("Page")
                .focused($isFocused)
                .frame(width: reader.pageCount > 99 ? 64 : 44, height: ControlHeight.regular)
                .fieldFrame(isFocused: isFocused)
                .onSubmit {
                    reader.go(toTyped: text)
                    text = shown
                    reader.pdfView.window?.makeFirstResponder(reader.pdfView)
                }
                .onExitCommand {
                    text = shown
                    reader.pdfView.window?.makeFirstResponder(reader.pdfView)
                }
                .help("Go to page (⌥⌘G)")
            if showsCount { Text("of \(reader.pageCount)").foregroundStyle(.secondary).monospacedDigit().fixedSize() }
        }
        .onChange(of: shown, initial: true) { if !isFocused { text = shown } }
        .onChange(of: isFocused) { if !isFocused { text = shown } }
        .onChange(of: reader.pageFieldFocus) { isFocused = true }
    }
}

/// `ToolButtonStyle` for something that stays on.
struct ToolToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: { configuration.label }
            .buttonStyle(ToolButtonStyle(isOn: configuration.isOn))
            .accessibilityAddTraits(configuration.isOn ? .isSelected : [])
    }
}
