import SwiftUI

/// The reader's controls, shown as a bar above the page and floating in full screen.
struct ReaderControls: View {
    @Bindable var reader: PDFReaderController
    @Binding var showsCrop: Bool

    var body: some View {
        ViewThatFits(in: .horizontal) {
            controls(showsZoomSteps: true, showsSpacers: true)
            controls(showsZoomSteps: false, showsSpacers: true)
            ScrollView(.horizontal) { controls(showsZoomSteps: false, showsSpacers: false) }.scrollIndicators(.never)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(ToolButtonStyle())
        .menuStyle(.button)
        .menuIndicator(.hidden)
    }

    private func controls(showsZoomSteps: Bool, showsSpacers: Bool) -> some View {
        HStack(spacing: 2) {
            HStack(spacing: 2) {
                Button("Previous page", systemImage: "chevron.left") { reader.previousPage() }
                    .help("Previous page (← or ⌥⌘←)")
                    .disabled(!reader.canGoBack)
                PageField(reader: reader)
                Button("Next page", systemImage: "chevron.right") { reader.nextPage() }
                    .help("Next page (→ or ⌥⌘→)")
                    .disabled(!reader.canGoForward)
            }
            if showsSpacers { Spacer(minLength: 0) }
            HStack(spacing: 0) {
                if showsZoomSteps {
                    Button("Zoom out", systemImage: "minus.magnifyingglass") { reader.zoomOut() }
                        .help("Zoom out (⌘−)")
                        .disabled(reader.scale <= PageZoom.smallestStep)
                }
                zoomMenu
                if showsZoomSteps {
                    Button("Zoom in", systemImage: "plus.magnifyingglass") { reader.zoomIn() }
                        .help("Zoom in (⌘+)")
                        .disabled(reader.scale >= PageZoom.range.upperBound)
                }
            }
            BarDivider()
            layoutMenu
            Button("Crop margins", systemImage: "crop") { showsCrop.toggle() }
                .help("Crop margins")
                .popover(isPresented: $showsCrop) { CropSlider(reader: reader) }
            BarDivider()
            if let annotations = reader.annotations {
                @Bindable var annotations = annotations
                Toggle("Add note", systemImage: "note.text.badge.plus", isOn: $annotations.isPlacingNote)
                    .toggleStyle(ToolToggleStyle())
                    .help("Add note: click where it should go (⌃⌘M adds one in the middle)")
                AnnotationExportButton(session: reader.session)
            }
            Button("Find", systemImage: "magnifyingglass") { reader.find.isPresented ? reader.find.close() : reader.showFind() }
                .buttonStyle(ToolButtonStyle(isOn: reader.find.isPresented))
                .help("Find in document (⌘F)")
            Button(reader.isFullScreen ? "Exit full screen" : "Full screen", systemImage: reader.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right") { reader.toggleFullScreen() }
                .help(reader.isFullScreen ? "Exit full screen (F or Esc)" : "Full screen (F)")
        }
    }

    private var zoomMenu: some View {
        Menu {
            Button("Zoom in") { reader.zoomIn() }
            Button("Zoom out") { reader.zoomOut() }
            Divider()
            Button("Actual size (⌘0)") { reader.setZoom(.scale(1)) }
            Button("Fit width (⌘9)") { reader.setZoom(.fitWidth) }
            Button("Fit page (⌥⌘9)") { reader.setZoom(.fitPage) }
        } label: {
            Text(reader.scale, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(minWidth: 40)
        }
        .fixedSize()
        .help("Zoom level")
        .accessibilityLabel("Zoom")
    }

    private var layoutMenu: some View {
        Menu {
            Picker("Page layout", selection: Binding(get: { reader.layout }, set: { reader.setLayout($0) })) {
                ForEach(PageLayout.allCases, id: \.self) { Label($0.title, systemImage: $0.symbol) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            .labelStyle(.titleAndIcon)
        } label: {
            Label("Page layout", systemImage: reader.layout.symbol)
        }
        .fixedSize()
        .help("Page layout: \(reader.layout.title) (⌘1, ⌘2 or ⌘3)")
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

    var symbol: String {
        switch self {
        case .single: "rectangle.portrait"
        case .paired: "rectangle.split.2x1"
        case .book: "book"
        }
    }
}

private struct PageField: View {
    let reader: PDFReaderController
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var shown: String {
        let spread = reader.spread
        return spread.count > 1 ? "\(spread.lowerBound)–\(spread.upperBound)" : "\(spread.lowerBound)"
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            TextField("Page", text: $text)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .monospacedDigit()
                .accessibilityLabel("Page")
                .frame(width: 76)
                .focused($isFocused)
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
            Text("of \(reader.pageCount)").foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .onChange(of: shown, initial: true) { if !isFocused { text = shown } }
        .onChange(of: isFocused) { if !isFocused { text = shown } }
        .onChange(of: reader.pageFieldFocus) { isFocused = true }
    }
}

private struct CropSlider: View {
    let reader: PDFReaderController

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack {
                Text("Crop margins")
                Spacer()
                Text("\(Int(reader.crop))%").foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: Binding(get: { reader.crop }, set: { reader.setCrop($0) }), in: 0...15, step: 1) { Text("Crop margins") }
                .labelsHidden()
        }
        .padding(Space.m)
        .frame(width: 260)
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
